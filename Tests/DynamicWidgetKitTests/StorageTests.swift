import Foundation
import XCTest
@testable import DynamicWidgetKit

final class StorageTests: XCTestCase {
    private enum Failure: Error { case interrupted }

    private let defaults: WidgetState = ["count": .integer(41)]
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var url: URL { directory.appendingPathComponent("widgets.sqlite") }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func store(_ account: String = "local") throws -> WidgetStore {
        try WidgetStore(url: url, account: account)
    }

    private func program(
        revision: Int = 1, title: String = "Counter", schema: [String: String] = ["count": "integer"],
        source: String = "$count = 41\nroot = Metric(\"Count\", $count)"
    ) -> WidgetProgram {
        WidgetProgram(programKey: "counter", revision: revision, title: title, summary: "",
                      permissions: [], families: ["small"], libraryVersion: 1, languageVersion: "1.3",
                      stateSchema: schema, source: source)
    }

    func testUpdateMustRenderWithSavedValues() throws {
        let writer = try store()
        let original = try writer.install(program: program(), digest: "one", defaults: defaults)
        let saved = try writer.mutate(id: original.id, revision: 1) { _ in ["count": .integer(42)] }
        let next = program(revision: 2, source: "$count = 0\nroot = Progress($count)")
        let runtime = try WidgetRuntime(program: next)
        XCTAssertThrowsError(try writer.install(program: next, digest: "two", defaults: runtime.defaults)) {
            guard case WidgetStoreError.incompatibleState = $0 else { return XCTFail("Unexpected error \($0)") }
        }
        XCTAssertEqual(try store().document(id: original.id), saved)
    }

    func testStateSurvivesRelaunchAndDuplicateStaysPinned() throws {
        let writer = try store()
        let document = try writer.install(program: program(), digest: "one", defaults: defaults)
        let changed = try writer.mutate(id: document.id, revision: 1) { _ in ["count": .integer(42)] }
        XCTAssertEqual(changed.stateVersion, 1)
        XCTAssertEqual(try store().document(id: document.id), changed)
        XCTAssertEqual(try writer.install(program: program(), digest: "one", defaults: defaults), changed)

        let copy = try writer.duplicate(id: document.id)
        XCTAssertNotEqual(copy.id, document.id)
        XCTAssertEqual(copy.state, changed.state)
        let next = program(revision: 2, title: "New counter", schema: ["count": "integer", "visible": "boolean"],
                           source: "$count = 0\n$visible = true\nroot = If($visible, Metric(\"Count\", $count), Text(\"Hidden\"))")
        let updated = try writer.install(program: next, digest: "two", defaults: ["count": .integer(0), "visible": .boolean(true)])
        XCTAssertEqual(updated.id, document.id)
        XCTAssertEqual(updated.title, next.title)
        XCTAssertEqual(updated.stateVersion, changed.stateVersion)
        XCTAssertEqual(updated.state, ["count": .integer(42), "visible": .boolean(true)])
        XCTAssertThrowsError(try writer.mutate(id: document.id, revision: 1) { _ in
            XCTFail("Stale action reached its body")
            return self.defaults
        })
        XCTAssertThrowsError(try writer.install(program: program(), digest: "one", defaults: defaults))
        XCTAssertEqual(try writer.documents(), [updated, copy])

        _ = try writer.mutate(id: copy.id, revision: 1) { _ in self.defaults }
        XCTAssertEqual(try writer.document(id: document.id), updated)
        try writer.remove(id: document.id)
        XCTAssertNil(try writer.installedDocument(programKey: "counter"))
        XCTAssertEqual(try writer.document(id: copy.id)?.state, defaults)
        let fresh = try writer.install(program: next, digest: "two", defaults: ["count": .integer(0), "visible": .boolean(true)])
        XCTAssertNotEqual(fresh.id, document.id)
        XCTAssertNotEqual(fresh.id, copy.id)
        XCTAssertNil(try writer.document(id: document.id))
    }

    func testRenameAndImmutableRevisionSurviveUpdates() throws {
        let writer = try store()
        let document = try writer.install(program: program(), digest: "one", defaults: defaults)
        try writer.rename(id: document.id, title: "Personal")
        XCTAssertThrowsError(try writer.rename(id: document.id, title: " \n"))
        XCTAssertThrowsError(try writer.install(program: program(), digest: "different", defaults: defaults))
        XCTAssertThrowsError(try writer.install(program: program(title: "Changed"), digest: "one", defaults: defaults))
        XCTAssertThrowsError(try writer.install(program: program(), digest: "one", defaults: ["count": .integer(5)]))

        let incompatible = program(revision: 2, schema: ["count": "string"], source: "$count = \"text\"\nroot = Text($count)")
        XCTAssertThrowsError(try writer.install(program: incompatible, digest: "two", defaults: ["count": .string("text")]))
        XCTAssertThrowsError(try writer.install(program: program(revision: 2), digest: "changed", defaults: defaults))
        let removed = program(revision: 3, schema: [:], source: "root = Text(\"Test\")")
        XCTAssertThrowsError(try writer.install(program: removed, digest: "three", defaults: [:]))
        XCTAssertEqual(try writer.document(id: document.id)?.program, document.program)
        let newDocument = try writer.install(program: program(revision: 4, title: "Latest"), digest: "four", defaults: defaults)
        XCTAssertEqual(newDocument.title, "Personal")
    }

    func testInvalidStateAndThrownMutationRollBack() throws {
        let writer = try store()
        XCTAssertThrowsError(try writer.install(program: program(), digest: "one", defaults: [:]))
        let document = try writer.install(program: program(), digest: "one", defaults: defaults)
        XCTAssertThrowsError(try writer.mutate(id: document.id, revision: 1) { _ in ["count": .boolean(false)] })
        XCTAssertThrowsError(try writer.mutate(id: document.id, revision: 1) { _ in throw Failure.interrupted })
        XCTAssertThrowsError(try writer.mutate(id: document.id, revision: 1) { current in
            _ = try writer.install(program: self.program(revision: 2), digest: "two", defaults: self.defaults)
            return current.state
        })
        XCTAssertEqual(try store().documents(), [document])
    }

    func testStationAndNullRoundTrip() throws {
        let station = "{\"name\":\"" + String(repeating: "x", count: 4085) + "\"}"
        XCTAssertEqual(station.utf8.count, 4096)
        let state: WidgetState = ["station": .string(station), "other": .null]
        let document = try store().install(
            program: program(schema: ["station": "string", "other": "null"],
                             source: "$station = \"\"\n$other = null\nroot = Text($station)"),
            digest: "one", defaults: ["station": .string(""), "other": .null]
        )
        _ = try store().mutate(id: document.id, revision: 1) { _ in state }
        XCTAssertEqual(try store().document(id: document.id)?.state, state)
    }

    func testAccountBoundariesAndClear() throws {
        let first = try store("one")
        let second = try store("one\0two")
        let document = try first.install(program: program(), digest: "one", defaults: defaults)
        let other = try second.install(program: program(), digest: "two", defaults: defaults)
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
        _ = try first.install(program: program(), digest: "replacement", defaults: defaults)
    }

    func testRecordAndNestedInstallCommitTogether() throws {
        let writer = try store()
        let reader = try store()
        try writer.updateRecord(key: "transfer", defaultValue: "") { $0 = "active" }
        XCTAssertThrowsError(try writer.updateRecord(key: "transfer", defaultValue: "") { status in
            status = "done"
            _ = try writer.install(program: self.program(), digest: "one", defaults: self.defaults)
            XCTAssertTrue(try reader.documents().isEmpty)
            throw Failure.interrupted
        })
        XCTAssertEqual(try reader.record(key: "transfer", as: String.self), "active")
        XCTAssertTrue(try reader.documents().isEmpty)
        let installed = try writer.updateRecord(key: "transfer", defaultValue: "") { status in
            status = "done"
            return try writer.install(program: self.program(), digest: "two", defaults: self.defaults)
        }
        XCTAssertEqual(try reader.documents(), [installed])
        XCTAssertEqual(try reader.record(key: "transfer", as: String.self), "done")
    }

    func testConcurrentFirstOpenCreatesOneSchema() async throws {
        let url = url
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
        let url = url
        let program = program()
        let defaults = defaults
        let shared = try store()
        let workers = 8
        let iterations = 10
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<workers {
                group.addTask {
                    let connection = try index.isMultiple(of: 2) ? shared : WidgetStore(url: url, account: "local")
                    let document = try connection.install(program: program, digest: "one", defaults: defaults)
                    for _ in 0..<iterations {
                        _ = try connection.mutate(id: document.id, revision: 1) { current in
                            guard case .integer(let count) = current.state["count"] else { throw Failure.interrupted }
                            return ["count": .integer(count + 1)]
                        }
                        try connection.updateRecord(key: "total", defaultValue: 0) { $0 += 1 }
                    }
                }
            }
            try await group.waitForAll()
        }
        let documents = try store().documents()
        XCTAssertEqual(documents.count, 1)
        XCTAssertEqual(documents.first?.state, ["count": .integer(41 + workers * iterations)])
        XCTAssertEqual(documents.first?.stateVersion, workers * iterations)
        XCTAssertEqual(try shared.record(key: "total", as: Int.self), workers * iterations)
    }
}