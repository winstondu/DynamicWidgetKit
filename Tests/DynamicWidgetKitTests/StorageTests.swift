import Foundation
import XCTest
@testable import DynamicWidgetKit

final class StorageTests: XCTestCase {
    private enum Failure: Error { case interrupted }

    private let defaults: WidgetState = ["count": .number(41)]
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var databaseURL: URL { directory.appendingPathComponent("Widgets-v2.sqlite") }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func store(_ account: String = "local") throws -> WidgetStore {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try WidgetStore(url: databaseURL, account: account)
    }

    private func program(
        _ revision: Int = 1,
        title: String = "Counter",
        layout: String = "$count = 41\nroot = Widget([Metric(\"Count\", $count)])",
        state: WidgetState = [:]
    ) -> WidgetProgram {
        testProgram(layout, state: state, families: ["small", "medium", "large"])
            .withRevision(revision).withTitle(title)
    }

    private func install(_ store: WidgetStore, program: WidgetProgram, digest: String) throws -> WidgetDocument {
        let runtime = try WidgetRuntime(program: program)
        return try store.install(program: program, digest: digest, defaults: runtime.defaults)
    }

    func testUpdateMustRenderWithSavedValues() throws {
        let writer = try store()
        let originalProgram = program(
            layout: "$color = \"#AABBCC\"\nroot = Widget([Text(\"Saved color\")])"
        )
        let original = try install(writer, program: originalProgram, digest: "one")
        let saved = try writer.mutate(id: original.id, revision: 1) { _ in
            ["color": .string("#BAD")]
        }
        let next = program(
            2,
            layout: "$color = \"#FFFFFF\"\nroot = Widget([Text(\"Saved color\", \"body\", $color)])"
        )
        let runtime = try WidgetRuntime(program: next)
        XCTAssertThrowsError(try writer.install(program: next, digest: "two", defaults: runtime.defaults)) {
            guard case WidgetStoreError.incompatibleState = $0 else { return XCTFail("Unexpected error \($0)") }
        }
        XCTAssertEqual(try store().document(id: original.id), saved)
    }

    func testCompatibleRevisionKeepsSavedValuesAndStaleActionsFail() throws {
        let store = try store()
        let first = program(1, layout: "$count = 41\nroot = Widget([Metric(\"Count\", $count)])")
        let original = try install(store, program: first, digest: "one")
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

    func testStateSurvivesRelaunchAndDuplicateStaysPinned() throws {
        let writer = try store()
        let document = try install(writer, program: program(), digest: "one")
        let changed = try writer.mutate(id: document.id, revision: 1) { _ in
            ["count": .number(42)]
        }
        XCTAssertEqual(changed.stateVersion, 1)
        XCTAssertEqual(try store().document(id: document.id), changed)
        XCTAssertEqual(try install(writer, program: program(), digest: "one"), changed)

        let copy = try writer.duplicate(id: document.id)
        XCTAssertNotEqual(copy.id, document.id)
        XCTAssertEqual(copy.state, changed.state)
        let next = program(
            2,
            title: "New counter",
            layout: """
                $count = 0
                $visible = true
                content = $visible ? Metric("Count", $count) : Text("Hidden")
                root = Widget([content])
                """
        )
        let updated = try install(writer, program: next, digest: "two")
        XCTAssertEqual(updated.id, document.id)
        XCTAssertEqual(updated.title, next.title)
        XCTAssertEqual(updated.stateVersion, changed.stateVersion)
        XCTAssertEqual(updated.state, ["count": .number(42), "visible": .bool(true)])
        XCTAssertThrowsError(try writer.mutate(id: document.id, revision: 1) { _ in
            XCTFail("Stale action reached its body")
            return self.defaults
        })
        XCTAssertThrowsError(try install(writer, program: program(), digest: "one"))
        XCTAssertEqual(try writer.documents(), [updated, copy])

        _ = try writer.mutate(id: copy.id, revision: 1) { _ in self.defaults }
        XCTAssertEqual(try writer.document(id: document.id), updated)
        try writer.remove(id: document.id)
        XCTAssertNil(try writer.installedDocument(programKey: "test"))
        XCTAssertEqual(try writer.document(id: copy.id)?.state, defaults)
        let fresh = try install(writer, program: next, digest: "two")
        XCTAssertNotEqual(fresh.id, document.id)
        XCTAssertNotEqual(fresh.id, copy.id)
        XCTAssertNil(try writer.document(id: document.id))
    }

    func testRenameAndImmutableRevisionSurviveUpdates() throws {
        let writer = try store()
        let originalProgram = program()
        let document = try install(writer, program: originalProgram, digest: "one")
        try writer.rename(id: document.id, title: "Personal")
        XCTAssertThrowsError(try writer.rename(id: document.id, title: " \n"))
        XCTAssertThrowsError(try install(writer, program: originalProgram, digest: "different"))
        XCTAssertThrowsError(try install(
            writer, program: program(title: "Changed"), digest: "one"
        ))
        XCTAssertThrowsError(try writer.install(
            program: originalProgram, digest: "one", defaults: ["count": .number(5)]
        ))

        let incompatible = program(2, layout: "root = Widget([Text(\"Latest\")])")
        let incompatibleRuntime = try WidgetRuntime(program: incompatible)
        XCTAssertThrowsError(try writer.install(
            program: incompatible, digest: "two", defaults: incompatibleRuntime.defaults
        ))
        XCTAssertThrowsError(try install(
            writer, program: program(2), digest: "changed"
        ))
        XCTAssertEqual(try writer.document(id: document.id)?.program, originalProgram)

        let latest = program(4, title: "Latest")
        let newDocument = try install(writer, program: latest, digest: "four")
        XCTAssertEqual(newDocument.title, "Personal")
        XCTAssertEqual(newDocument.program, latest)
    }

    func testInvalidStateAndThrownMutationRollBack() throws {
        let writer = try store()
        let currentProgram = program(
            layout: "$color = \"#FFFFFF\"\nroot = Widget([Text(\"Saved\", \"body\", $color)])"
        )
        let runtime = try WidgetRuntime(program: currentProgram)
        XCTAssertThrowsError(try writer.install(program: currentProgram, digest: "one", defaults: [:]))
        let document = try writer.install(program: currentProgram, digest: "one", defaults: runtime.defaults)
        XCTAssertThrowsError(try writer.mutate(id: document.id, revision: 1) { _ in
            ["color": .string("#BAD")]
        })
        XCTAssertThrowsError(try writer.mutate(id: document.id, revision: 1) { _ in
            throw Failure.interrupted
        })
        XCTAssertThrowsError(try writer.mutate(id: document.id, revision: 1) { current in
            let next = self.program(
                2,
                layout: "$color = \"#000000\"\nroot = Widget([Text(\"Updated\")])"
            )
            _ = try self.install(writer, program: next, digest: "two")
            return current.state
        })
        XCTAssertEqual(try store().documents(), [document])
    }

    func testRecursiveJSONStateRoundTrips() throws {
        let state: WidgetState = [
            "metadata": .object([
                "labels": .array([.string("one"), .null, .bool(true)]),
                "details": .object(["rank": .number(3)])
            ])
        ]
        let decoded = try JSONDecoder().decode(WidgetState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded, state)
        let nestedProgram = program(
            layout: "$metadata = null\nroot = Widget([Text(\"State\")])",
            state: state
        )
        let writer = try store()
        let document = try install(writer, program: nestedProgram, digest: "nested")
        _ = try writer.mutate(id: document.id, revision: 1) { _ in state }
        XCTAssertEqual(try store().document(id: document.id)?.state, state)
    }

    func testAccountBoundariesAndClear() throws {
        let first = try store("one")
        let second = try store("one\0two")
        let document = try install(first, program: program(), digest: "one")
        let other = try install(second, program: program(), digest: "two")
        XCTAssertNil(try second.document(id: document.id))
        XCTAssertThrowsError(try second.rename(id: document.id, title: "Other"))
        XCTAssertThrowsError(try second.duplicate(id: document.id))
        XCTAssertThrowsError(try second.remove(id: document.id))
        XCTAssertThrowsError(try second.mutate(id: document.id, revision: 1) { _ in self.defaults })

        try first.updateRecord(key: "cursor", defaultValue: "") { $0 = "first" }
        XCTAssertNil(try second.record(key: "cursor", as: String.self))
        try second.updateRecord(key: "cursor", defaultValue: "") { $0 = "second" }
        try first.clearAccount()
        XCTAssertEqual(try first.documents(), [])
        XCTAssertNil(try first.record(key: "cursor", as: String.self))
        XCTAssertEqual(try second.documents(), [other])
        XCTAssertEqual(try second.record(key: "cursor", as: String.self), "second")
        _ = try install(first, program: program(), digest: "replacement")
    }

    func testRecordAndNestedInstallCommitTogether() throws {
        let writer = try store()
        let reader = try store()
        try writer.updateRecord(key: "transfer", defaultValue: "") { $0 = "active" }
        XCTAssertThrowsError(try writer.updateRecord(key: "transfer", defaultValue: "") { status in
            status = "done"
            _ = try self.install(writer, program: self.program(), digest: "one")
            XCTAssertTrue(try reader.documents().isEmpty)
            throw Failure.interrupted
        })
        XCTAssertEqual(try reader.record(key: "transfer", as: String.self), "active")
        XCTAssertTrue(try reader.documents().isEmpty)
        let installed = try writer.updateRecord(key: "transfer", defaultValue: "") { status in
            status = "done"
            return try self.install(writer, program: self.program(), digest: "two")
        }
        XCTAssertEqual(try reader.documents(), [installed])
        XCTAssertEqual(try reader.record(key: "transfer", as: String.self), "done")
    }

    func testConcurrentFirstOpenCreatesOneSchema() async throws {
        let url = databaseURL
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    let connection = try WidgetStore(url: url, account: "local")
                    try connection.updateRecord(key: "opens", defaultValue: 0) { $0 += 1 }
                }
            }
            try await group.waitForAll()
        }
        XCTAssertEqual(try store().record(key: "opens", as: Int.self), 8)
    }

    func testConcurrentInstallsAndMutationsOnSharedAndSeparateConnections() async throws {
        let url = databaseURL
        let currentProgram = program()
        let currentDefaults = defaults
        let shared = try store()
        let workers = 8
        let iterations = 10
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<workers {
                group.addTask {
                    let connection = try index.isMultiple(of: 2)
                        ? shared : WidgetStore(url: url, account: "local")
                    let document = try connection.install(
                        program: currentProgram, digest: "one", defaults: currentDefaults
                    )
                    for _ in 0..<iterations {
                        _ = try connection.mutate(id: document.id, revision: 1) { current in
                            guard case .number(let count) = current.state["count"] else {
                                throw Failure.interrupted
                            }
                            return ["count": .number(count + 1)]
                        }
                        try connection.updateRecord(key: "total", defaultValue: 0) { $0 += 1 }
                    }
                }
            }
            try await group.waitForAll()
        }
        let documents = try store().documents()
        XCTAssertEqual(documents.count, 1)
        XCTAssertEqual(documents.first?.state, ["count": .number(Double(41 + workers * iterations))])
        XCTAssertEqual(documents.first?.stateVersion, workers * iterations)
        XCTAssertEqual(try shared.record(key: "total", as: Int.self), workers * iterations)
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

    func withTitle(_ title: String) -> WidgetProgram {
        WidgetProgram(
            programKey: programKey, revision: revision, title: title, summary: summary,
            permissions: permissions, network: network, families: families, refresh: refresh,
            libraryVersion: libraryVersion, languageVersion: languageVersion,
            layout: layout, actions: actions, initialState: initialState
        )
    }
}
