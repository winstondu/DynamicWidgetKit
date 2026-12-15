import Foundation
import XCTest
@testable import OpenUIExecute
@testable import DynamicWidgetKit

private final class ContextReleaseProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var reference: WeakJavaScriptContext?

    func record(_ reference: WeakJavaScriptContext) {
        lock.withLock { self.reference = reference }
    }

    var isReleased: Bool {
        lock.withLock { reference?.isReleased ?? false }
    }
}

private actor MockExecuteHost: ExecuteHost {
    private let data: Data
    private var requests = [URLRequest]()

    init(data: Data = Data(#"{"count":9}"#.utf8)) {
        self.data = data
    }

    func fetch(_ request: URLRequest) async throws -> ExecuteResponse {
        requests.append(request)
        return ExecuteResponse(status: 200, headers: ["content-type": "application/json"], body: data)
    }

    func location() async throws -> ExecuteCoordinate {
        ExecuteCoordinate(latitude: 40.6782, longitude: -73.9442, accuracy: 5)
    }

    func recordedRequests() -> [URLRequest] { requests }
}

final class ExecuteTests: XCTestCase {
    func testEachRunGetsAFreshContext() async throws {
        let script = """
            function count(ctx) {
              globalThis.invocations = (globalThis.invocations || 0) + 1;
              ctx.state.count = globalThis.invocations;
            }
            """
        let first = try await JavaScriptActions.run(
            script: script, function: "count", state: .object([:]), host: MockExecuteHost()
        )
        let second = try await JavaScriptActions.run(
            script: script, function: "count", state: .object([:]), host: MockExecuteHost()
        )
        XCTAssertEqual(first, .object(["count": .number(1)]))
        XCTAssertEqual(second, first)
    }

    func testFunctionNamesIncludesOnlyAddedGlobalFunctions() throws {
        let names = try JavaScriptActions.functionNames(
            script: "function refresh(ctx) {} async function clear(ctx) {}"
        )
        XCTAssertEqual(names, ["refresh", "clear"])
        XCTAssertTrue(try JavaScriptActions.functionNames(script: "// no functions").isEmpty)
    }

    func testRunReleasesItsJavaScriptContext() async throws {
        let probe = ContextReleaseProbe()
        _ = try await JavaScriptActions.run(
            script: "function count(ctx) { ctx.state.count = 1; }",
            function: "count",
            args: .object([:]),
            state: .object([:]),
            host: MockExecuteHost(),
            timeout: .seconds(2),
            contextObserver: { probe.record($0) }
        )
        for _ in 0..<50 where !probe.isReleased {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(probe.isReleased)
    }

    func testAsyncFetchCanBeAwaitedAndResponseSupportsTextAndJSON() async throws {
        let host = MockExecuteHost()
        let script = """
            async function fetchCount(ctx) {
              const response = await fetch("https://allowed.example/data");
              const data = await response.json();
              const body = await response.text();
              ctx.state.count = JSON.parse(body).count === data.count ? data.count : 0;
            }
            """
        let fetched = try await JavaScriptActions.run(
            script: script, function: "fetchCount", state: .object([:]), host: host
        )
        XCTAssertEqual(fetched, .object(["count": .number(9)]))
        let requests = await host.recordedRequests()
        XCTAssertEqual(requests.compactMap { $0.url?.host }, ["allowed.example"])
    }

    func testProgramHostDeniesHTTPUnknownHostsAndNonGETRequests() async throws {
        let program = testProgram(
            "root = Widget([])", network: ["allowed.example"]
        )
        let host = ProgramExecuteHost(program: program, location: {
            WidgetCoordinate(latitude: 0, longitude: 0, accuracy: 1)
        })
        let denied = [
            URLRequest(url: URL(string: "http://allowed.example/data")!),
            URLRequest(url: URL(string: "https://other.example/data")!),
            URLRequest(url: URL(string: "https://allowed.example:8443/data")!),
            URLRequest(url: URL(string: "https://user:password@allowed.example/data")!)
        ]
        for request in denied {
            do {
                _ = try await host.fetch(request)
                XCTFail("Accepted a request outside the HTTPS host allowlist")
            } catch is ExecuteError {}
        }
        var post = URLRequest(url: URL(string: "https://allowed.example/data")!)
        post.httpMethod = "POST"
        do {
            _ = try await host.fetch(post)
            XCTFail("Accepted a non-GET request")
        } catch is ExecuteError {}
        var forgedHost = URLRequest(url: URL(string: "https://allowed.example/data")!)
        forgedHost.setValue("other.example", forHTTPHeaderField: "Host")
        do {
            _ = try await host.fetch(forgedHost)
            XCTFail("Accepted a mismatched Host header")
        } catch is ExecuteError {}
    }

    func testLocationRequiresManifestPermissionAndTimeoutIsBounded() async throws {
        let program = testProgram("root = Widget([])")
        let host = ProgramExecuteHost(program: program, location: {
            XCTFail("Called the location provider without permission")
            return WidgetCoordinate(latitude: 0, longitude: 0, accuracy: 0)
        })
        do {
            _ = try await host.location()
            XCTFail("Location permission was not enforced")
        } catch is ExecuteError {}

        do {
            _ = try await JavaScriptActions.run(
                script: "function hang(ctx) { while (true) {} }",
                function: "hang", state: .object([:]), host: MockExecuteHost(),
                timeout: .milliseconds(100)
            )
            XCTFail("JavaScript timeout was ignored")
        } catch let error as ExecuteError {
            XCTAssertEqual(error, .timeout)
        }
    }
}
