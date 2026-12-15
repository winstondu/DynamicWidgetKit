import Foundation
import XCTest
@testable import DynamicWidgetKit

final class StorageTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var databaseURL: URL { directory.appendingPathComponent("Widgets-v2.sqlite") }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func store() throws -> WidgetStore {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try WidgetStore(url: databaseURL, account: "local")
    }

    private func program(_ revision: Int, layout: String) -> WidgetProgram {
        testProgram(layout, families: ["small", "medium", "large"]).withRevision(revision)
    }

    func testCompatibleRevisionKeepsSavedValuesAndStaleActionsFail() throws {
        let store = try store()
        let first = program(1, layout: "$count = 41\nroot = Widget([Metric(\"Count\", $count)])")
        let runtime = try WidgetRuntime(program: first)
        let original = try store.install(program: first, digest: "one", defaults: runtime.defaults)
        let saved = try store.mutate(id: original.id, revision: 1) { _ in ["count": .number(42)] }

        let second = program(2, layout: """
            $count = 0
            $extra = false
            root = Widget([Metric("Count", $count), Text($extra ? "Ready" : "New")])
            """)
        let nextRuntime = try WidgetRuntime(program: second)
        let updated = try store.install(program: second, digest: "two", defaults: nextRuntime.defaults)
        XCTAssertEqual(updated.id, original.id)
        XCTAssertEqual(updated.state["count"], .number(42))
        XCTAssertEqual(updated.state["extra"], .bool(false))
        XCTAssertEqual(updated.stateVersion, saved.stateVersion)
        XCTAssertThrowsError(try store.mutate(id: original.id, revision: 1) { _ in [:] })

        let incompatible = program(3, layout: "$extra = false\nroot = Widget([Text(\"No count\")])")
        let incompatibleRuntime = try WidgetRuntime(program: incompatible)
        XCTAssertThrowsError(try store.install(
            program: incompatible, digest: "three", defaults: incompatibleRuntime.defaults
        ))
        XCTAssertEqual(try store.document(id: original.id), updated)
    }

    func testRecursiveJSONStateRoundTrips() throws {
        let state: WidgetState = [
            "count": .number(41),
            "metadata": .object(["labels": .array([.string("one"), .null, .bool(true)])])
        ]
        let decoded = try JSONDecoder().decode(WidgetState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded, state)
    }
}

private extension WidgetProgram {
    func withRevision(_ revision: Int) -> WidgetProgram {
        WidgetProgram(
            programKey: programKey, revision: revision, title: title, summary: summary,
            permissions: permissions, network: network, families: families, refresh: refresh,
            libraryVersion: libraryVersion, languageVersion: languageVersion,
            layout: layout, actions: actions, initialState: initialState
        )
    }
}
