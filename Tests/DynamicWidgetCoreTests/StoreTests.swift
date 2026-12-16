import Foundation
import Testing
@testable import DynamicWidgetCore

private struct Interrupted: Error {}

private func program(_ revision: Int = 1, title: String = "Counter") -> WidgetProgram {
    WidgetProgram(programKey: "test", revision: revision, title: title, files: .init(layout: "root = Widget([])"))
}

private let defaults: WidgetState = ["count": 41]

private func unexpectedMigration(_ state: WidgetState) -> WidgetState {
    Issue.record("migrate ran for an install that should not migrate")
    return state
}

@discardableResult
private func install(_ store: WidgetStore, _ program: WidgetProgram = program(), digest: String = "one",
                     defaults: WidgetState = defaults) throws -> WidgetDocument {
    try store.install(program, digest: digest, defaults: defaults, migrate: unexpectedMigration)
}

@Suite final class StoreTests {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var url: URL { directory.appendingPathComponent("Widgets-v2.sqlite") }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func store(_ account: String = "local") throws -> WidgetStore {
        try WidgetStore(url: url, account: account)
    }

    @Test func stateSurvivesReopenAndDuplicateStaysPinned() throws {
        let writer = try store()
        let document = try install(writer)
        #expect(document.state == defaults && document.stateVersion == 0 && document.title == "Counter")
        let changed = try writer.save(["count": 42], for: document)
        #expect(changed.stateVersion == 1)
        #expect(try store().document(id: document.id) == changed)
        #expect(try install(writer) == changed)

        let copy = try writer.duplicate(id: document.id)
        #expect(copy.id != document.id && copy.title == "Counter Copy" && copy.state == changed.state)

        let next = program(2, title: "New counter")
        let updated = try writer.install(next, digest: "two", defaults: ["count": 0, "visible": true]) { saved in
            #expect(saved == ["count": 42])
            return saved.merging(["visible": true]) { current, _ in current }
        }
        #expect(updated.id == document.id && updated.title == "New counter")
        #expect(updated.stateVersion == changed.stateVersion)
        #expect(updated.state == ["count": 42, "visible": true])
        #expect(throws: WidgetError.conflict) { try writer.save(defaults, for: changed) }
        #expect(throws: WidgetError.conflict) { try install(writer) }
        #expect(try writer.documents() == [updated, copy])

        let savedCopy = try writer.save(defaults, for: copy)
        #expect(savedCopy.program.revision == 1)
        #expect(try writer.document(id: document.id) == updated)
        try writer.remove(id: document.id)
        #expect(throws: WidgetError.missingDocument) { try writer.remove(id: document.id) }
        #expect(throws: WidgetError.missingDocument) { try writer.save(defaults, for: updated) }
        #expect(try writer.installedDocument(programKey: "test") == nil)
        #expect(try writer.document(id: copy.id)?.state == defaults)
        let fresh = try install(writer, next, digest: "two", defaults: ["count": 0, "visible": true])
        #expect(fresh.id != document.id && fresh.id != copy.id)
        #expect(try writer.installedDocument(programKey: "test") == fresh)
    }

    @Test func renameAndImmutableRevisions() throws {
        let writer = try store()
        let document = try install(writer)
        try writer.rename(id: document.id, title: "  Personal \n")
        #expect(try writer.document(id: document.id)?.title == "Personal")
        #expect(throws: WidgetError.missingDocument) { try writer.rename(id: "missing", title: "Other") }

        // A revision's bundle never changes, even after its documents are gone.
        #expect(throws: WidgetError.conflict) { try install(writer, digest: "different") }
        #expect(throws: WidgetError.conflict) { try install(writer, program(title: "Changed")) }
        #expect(throws: WidgetError.conflict) { try install(writer, defaults: ["count": 5]) }
        try writer.remove(id: document.id)
        #expect(throws: WidgetError.conflict) { try install(writer, digest: "different") }

        let renamed = try install(writer)
        try writer.rename(id: renamed.id, title: "Personal")
        let latest = try writer.install(program(4, title: "Latest"), digest: "four", defaults: defaults) { $0 }
        #expect(latest.title == "Personal" && latest.program == program(4, title: "Latest"))
        try writer.rename(id: renamed.id, title: " \n")
        #expect(try writer.document(id: renamed.id)?.title == "Latest")
    }

    @Test func throwingMigrationRollsBack() throws {
        let writer = try store()
        let saved = try writer.save(["count": 42], for: install(writer))
        #expect(throws: Interrupted.self) {
            try writer.install(program(2), digest: "two", defaults: defaults) { _ in throw Interrupted() }
        }
        #expect(try store().documents() == [saved])
        // The revision row was rolled back too, so the same revision may arrive with other bytes.
        let updated = try writer.install(program(2), digest: "other", defaults: defaults) { $0 }
        #expect(updated.program.revision == 2 && updated.state == ["count": 42])
    }

    @Test func staleSavesConflict() throws {
        let writer = try store()
        let document = try install(writer)
        let first = try writer.save(["count": 1], for: document)
        #expect(throws: WidgetError.conflict) { try writer.save(["count": 2], for: document) }
        _ = try writer.install(program(2), digest: "two", defaults: defaults) { $0 }
        #expect(throws: WidgetError.conflict) { try writer.save(["count": 3], for: first) }
        #expect(try writer.document(id: document.id)?.state == ["count": 1])
    }

    @Test func recursiveJSONRoundTrips() throws {
        let state: WidgetState = [
            "metadata": ["labels": ["one", nil, true], "details": ["rank": 3.5]],
            "text": "line\u{0}break ü"
        ]
        let writer = try store()
        let document = try install(writer, defaults: state)
        #expect(try store().document(id: document.id)?.state == state)
        _ = try writer.save(["metadata": [[[]]]], for: document)
        #expect(try store().document(id: document.id)?.state == ["metadata": [[[]]]])
    }

    @Test func accountBoundariesAndClear() throws {
        let first = try store("one")
        let second = try store("one\0two")
        let document = try install(first)
        let other = try install(second, digest: "two")
        #expect(try second.document(id: document.id) == nil)
        #expect(throws: WidgetError.missingDocument) { try second.rename(id: document.id, title: "Other") }
        #expect(throws: WidgetError.missingDocument) { try second.duplicate(id: document.id) }
        #expect(throws: WidgetError.missingDocument) { try second.remove(id: document.id) }
        #expect(throws: WidgetError.missingDocument) { try second.save(defaults, for: document) }

        try first.updateRecord("cursor", default: "") { $0 = "first" }
        #expect(try second.record("cursor", as: String.self) == nil)
        try second.updateRecord("cursor", default: "") { $0 = "second" }
        try first.clearAccount()
        #expect(try first.documents().isEmpty)
        #expect(try first.record("cursor", as: String.self) == nil)
        #expect(try second.documents() == [other])
        #expect(try second.record("cursor", as: String.self) == "second")
        try install(first, digest: "replacement")
    }

    @Test func recordsUpdateAtomically() throws {
        struct Transfer: Codable, Equatable { var status: String; var attempts: Int }
        let writer = try store()
        let reader = try store()
        #expect(try reader.record("transfer", as: Transfer.self) == nil)
        let attempts = try writer.updateRecord("transfer", default: Transfer(status: "", attempts: 0)) {
            $0.status = "active"
            $0.attempts += 1
            return $0.attempts
        }
        #expect(attempts == 1)
        #expect(throws: Interrupted.self) {
            try writer.updateRecord("transfer", default: Transfer(status: "", attempts: 0)) {
                $0.status = "done"
                throw Interrupted()
            }
        }
        #expect(try reader.record("transfer", as: Transfer.self) == Transfer(status: "active", attempts: 1))
        // The rolled-back transaction released the write lock.
        try reader.updateRecord("transfer", default: Transfer(status: "", attempts: 0)) { $0.status = "done" }
        #expect(try writer.record("transfer", as: Transfer.self) == Transfer(status: "done", attempts: 1))
    }

    @Test func concurrentFirstOpenCreatesOneSchema() async throws {
        let url = url
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    try WidgetStore(url: url, account: "local").updateRecord("opens", default: 0) { $0 += 1 }
                }
            }
            try await group.waitForAll()
        }
        #expect(try store().record("opens", as: Int.self) == 8)
    }

    @Test func concurrentSavesSucceedOnlyForCompareAndSwapWinners() async throws {
        let url = url
        let shared = try store()
        let document = try install(shared)
        let workers = 8, iterations = 10
        func connection(_ index: Int) throws -> WidgetStore {
            index.isMultiple(of: 2) ? shared : try WidgetStore(url: url, account: "local")
        }

        // Every worker saves against the same snapshot: exactly one wins.
        let winners = try await withThrowingTaskGroup(of: Int.self) { group in
            for index in 0..<workers {
                group.addTask {
                    do {
                        _ = try connection(index).save(["count": .number(Double(index))], for: document)
                        return 1
                    } catch WidgetError.conflict {
                        return 0
                    }
                }
            }
            return try await group.reduce(0, +)
        }
        #expect(winners == 1)
        let start = try #require(try shared.document(id: document.id)?.state["count"]?.numberValue)

        // Read-modify-write with retry: every increment lands exactly once.
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<workers {
                group.addTask {
                    let store = try connection(index)
                    var saved = 0
                    while saved < iterations {
                        let current = try #require(try store.document(id: document.id))
                        let count = current.state["count"]?.numberValue ?? .nan
                        do {
                            _ = try store.save(["count": .number(count + 1)], for: current)
                            saved += 1
                        } catch WidgetError.conflict {}
                    }
                }
            }
            try await group.waitForAll()
        }
        let final = try #require(try store().document(id: document.id))
        #expect(final.state == ["count": .number(start + Double(workers * iterations))])
        #expect(final.stateVersion == 1 + workers * iterations)
    }

    @Test func schemaVersionIsChecked() throws {
        _ = try store()
        let connection = try SQLiteConnection(url: url)
        let tables = try connection.query("SELECT name FROM sqlite_master ORDER BY name") { $0.text(0) }
        #expect(tables.contains("installation") && tables.contains("revisions") && tables.contains("documents")
                && tables.contains("records"))
        #expect(try connection.query("PRAGMA user_version") { $0.integer(0) } == [2])
        try connection.execute("PRAGMA user_version = 3")
        #expect(throws: WidgetError.newerStorage) { try self.store() }
    }

    /// A document installed by a build before the kit version stores its program with `libraryVersion`.
    /// It still lists, and a newer revision for this build's kit version updates it in place.
    @Test func legacyDocumentListsAndUpdates() throws {
        let document = try install(try store())
        let legacy = Data("""
            {"programKey": "test", "revision": 1, "title": "Counter", "summary": "", "permissions": [],
             "network": [], "families": ["small", "medium", "large"], "libraryVersion": 2,
             "languageVersion": "1.2", "files": {"layout.openui": "root = Widget([])", "actions.js": "",
             "state.json": {}}}
            """.utf8)
        let connection = try SQLiteConnection(url: url)
        _ = try connection.execute("UPDATE revisions SET program = ? WHERE program_key = 'test'", [.blob(legacy)])

        let listed = try #require(try store().documents().first)
        #expect(listed.id == document.id && listed.program.kitVersion == 2 && listed.state == defaults)
        #expect(try store().installedDocument(programKey: "test")?.program.revision == 1)

        let updated = try store().install(program(2), digest: "two", defaults: defaults) { $0 }
        #expect(updated.id == document.id && updated.program.kitVersion == WidgetProgram.kitVersion)
        #expect(updated.state == defaults)
    }
}
