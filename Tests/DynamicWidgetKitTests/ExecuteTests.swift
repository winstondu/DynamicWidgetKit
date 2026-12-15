import Foundation
import XCTest
@testable import OpenUIExecute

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
}
