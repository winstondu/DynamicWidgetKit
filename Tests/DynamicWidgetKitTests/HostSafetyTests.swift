import Foundation
import XCTest
@testable import DynamicWidgetKit

private actor AsyncGate {
    private var entered = false
    private var arrival: CheckedContinuation<Void, Never>?
    private var releaseSignal: CheckedContinuation<Void, Never>?

    func block() async {
        entered = true
        arrival?.resume()
        arrival = nil
        await withCheckedContinuation { releaseSignal = $0 }
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { arrival = $0 }
    }

    func release() {
        releaseSignal?.resume()
        releaseSignal = nil
    }
}

final class HostSafetyTests: XCTestCase {
    func testExecuteRejectsStateChangedWhileJavaScriptWasAwaitingLocation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try WidgetStore(url: directory.appendingPathComponent("Widgets-v2.sqlite"), account: "local")
        let program = testProgram(
            "$count = 0\nrun = Button(\"Run\", @Execute(\"wait\"))\nroot = Widget([run])",
            actions: "async function wait(ctx) { await location(); ctx.state.count += 1; }",
            permissions: ["location"]
        )
        let runtime = try WidgetRuntime(program: program)
        let document = try store.install(program: program, digest: "fixture", defaults: runtime.defaults)
        let gate = AsyncGate()
        let host = WidgetHost(store: store, displayKind: "WidgetDisplay", location: {
            await gate.block()
            return WidgetCoordinate(latitude: 40.6782, longitude: -73.9442, accuracy: 5)
        })

        let action = Task {
            try await host.execute(documentKey: document.id, revision: 1, actionKey: "run")
        }
        await gate.waitUntilEntered()
        _ = try store.mutate(id: document.id, revision: 1) { _ in ["count": .number(1)] }
        await gate.release()

        do {
            _ = try await action.value
            XCTFail("Execute overwrote a newer state version")
        } catch let error as WidgetFailure {
            guard case .changed = error else {
                return XCTFail("Unexpected widget failure: \(error)")
            }
        }
        XCTAssertEqual(try store.document(id: document.id)?.state["count"], .number(1))
    }
}
