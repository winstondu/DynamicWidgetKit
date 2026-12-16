import Foundation
import Synchronization

/// An account-scoped connection to the shared App Group database. Pure persistence: callers validate
/// programs and state before handing them over. SQLite's writer lock serializes separate connections.
public final class WidgetStore: Sendable {
    private typealias Value = SQLiteConnection.Value

    private let database: Mutex<SQLiteConnection>
    private let account: String

    public init(url: URL, account: String) throws {
        let connection = try SQLiteConnection(url: url)
        try Self.migrate(connection)
        database = Mutex(connection)
        self.account = account
    }

    public func documents() throws -> [WidgetDocument] {
        try database.withLock { try documents($0, " ORDER BY pinned, documents.rowid") }
    }

    public func document(id: String) throws -> WidgetDocument? {
        try database.withLock { try document($0, id: id) }
    }

    /// The catalog installation, excluding pinned copies.
    public func installedDocument(programKey: String) throws -> WidgetDocument? {
        try database.withLock { try installed($0, programKey: programKey) }
    }

    /// New program: inserts a document holding `defaults`. Same revision already installed: returns it.
    /// Older revision installed: stores `migrate(currentState)` under the new revision. Newer installed,
    /// or a different bundle already stored for this revision: `conflict`.
    @discardableResult
    public func install(_ program: WidgetProgram, digest: String, defaults: WidgetState,
                        migrate: (WidgetState) throws -> WidgetState) throws -> WidgetDocument {
        try database.withLock { db in
            try db.begin()
            do {
                let current = try installed(db, programKey: program.programKey)
                if let current, current.program.revision > program.revision { throw WidgetError.conflict }
                try storeRevision(db, program, digest: digest, defaults: defaults)
                let id: String
                if let current {
                    if current.program.revision < program.revision {
                        let state = try json(migrate(current.state))
                        try db.execute("""
                            UPDATE documents SET revision = ?, state = ?, updated_at = ? WHERE account = ? AND id = ?
                            """, [.integer(program.revision), .blob(state), now(), .text(account), .text(current.id)])
                    }
                    id = current.id
                } else {
                    id = try insert(db, program: program, state: defaults, copyTitle: nil)
                }
                let document = try required(db, id: id)
                try db.commit()
                return document
            } catch {
                db.rollback()
                throw error
            }
        }
    }

    /// Compare-and-swap on `document.program.revision` and `document.stateVersion`; `conflict` otherwise.
    @discardableResult
    public func save(_ state: WidgetState, for document: WidgetDocument) throws -> WidgetDocument {
        let data = try json(state)
        return try database.withLock { db in
            try db.transaction {
                let changed = try db.execute("""
                    UPDATE documents SET state = ?, state_version = state_version + 1, updated_at = ?
                    WHERE account = ? AND id = ? AND revision = ? AND state_version = ?
                    """, [.blob(data), now(), .text(account), .text(document.id),
                          .integer(document.program.revision), .integer(document.stateVersion)])
                guard changed == 1 else {
                    _ = try required(db, id: document.id)
                    throw WidgetError.conflict
                }
                return try required(db, id: document.id)
            }
        }
    }

    /// A blank title (after trimming) clears the override, so the document shows the program's title again.
    public func rename(id: String, title: String) throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let changed = try database.withLock {
            try $0.execute("UPDATE documents SET title = NULLIF(?, ''), updated_at = ? WHERE account = ? AND id = ?",
                           [.text(title), now(), .text(account), .text(id)])
        }
        guard changed == 1 else { throw WidgetError.missingDocument }
    }

    /// Creates a pinned copy that keeps its revision when the catalog installation updates.
    public func duplicate(id: String) throws -> WidgetDocument {
        try database.withLock { db in
            try db.transaction {
                let original = try required(db, id: id)
                return try required(db, id: insert(db, program: original.program, state: original.state,
                                                   copyTitle: original.title + " Copy"))
            }
        }
    }

    public func remove(id: String) throws {
        let changed = try database.withLock {
            try $0.execute("DELETE FROM documents WHERE account = ? AND id = ?", [.text(account), .text(id)])
        }
        guard changed == 1 else { throw WidgetError.missingDocument }
    }

    public func record<T: Codable>(_ key: String, as type: T.Type) throws -> T? {
        let data = try database.withLock { try record($0, key) }
        return try data.map { try SQLiteConnection.decode(type, from: $0) }
    }

    /// Runs `body` inside a write transaction, so the read-modify-write is atomic across processes.
    /// `body` must not call back into this store.
    public func updateRecord<T: Codable, R>(_ key: String, default defaultValue: T,
                                           _ body: (inout T) throws -> R) throws -> R {
        var result: R?
        try database.withLock { db in
            try db.begin()
            do {
                var value = try record(db, key).map { try SQLiteConnection.decode(T.self, from: $0) } ?? defaultValue
                result = try body(&value)
                try db.execute("""
                    INSERT INTO records (account, key, value) VALUES (?, ?, ?)
                    ON CONFLICT (account, key) DO UPDATE SET value = excluded.value
                    """, [.text(account), .text(key), .blob(try JSONEncoder().encode(value))])
                try db.commit()
            } catch {
                db.rollback()
                throw error
            }
        }
        return result!
    }

    public func clearAccount() throws {
        try database.withLock { db in
            try db.transaction {
                for table in ["documents", "revisions", "records"] {
                    try db.execute("DELETE FROM \(table) WHERE account = ?", [.text(account)])
                }
            }
        }
    }

    // MARK: - Statements, called with the lock held

    // A null title follows the program's title; a rename stores an override.
    private static let documentQuery = """
        SELECT id, title, program, state, state_version, updated_at
        FROM documents JOIN revisions USING (account, program_key, revision)
        WHERE account = ?
        """

    private func documents(_ db: SQLiteConnection, _ clause: String, _ values: [Value] = []) throws -> [WidgetDocument] {
        try db.query(Self.documentQuery + clause, [.text(account)] + values) { row in
            let program = try row.decode(2, as: WidgetProgram.self)
            return WidgetDocument(id: row.text(0) ?? "", title: row.text(1) ?? program.title, program: program,
                                  state: try row.decode(3, as: WidgetState.self), stateVersion: row.integer(4),
                                  updatedAt: Date(timeIntervalSince1970: Double(row.integer(5))))
        }
    }

    private func document(_ db: SQLiteConnection, id: String) throws -> WidgetDocument? {
        try documents(db, " AND id = ?", [.text(id)]).first
    }

    private func required(_ db: SQLiteConnection, id: String) throws -> WidgetDocument {
        guard let document = try document(db, id: id) else { throw WidgetError.missingDocument }
        return document
    }

    private func installed(_ db: SQLiteConnection, programKey: String) throws -> WidgetDocument? {
        try documents(db, " AND program_key = ? AND pinned = 0", [.text(programKey)]).first
    }

    /// Revisions are immutable: a second install of a revision must carry the same bundle.
    private func storeRevision(_ db: SQLiteConnection, _ program: WidgetProgram, digest: String,
                               defaults: WidgetState) throws {
        let key: [Value] = [.text(account), .text(program.programKey), .integer(program.revision)]
        let existing = try db.query("""
            SELECT digest, program, defaults FROM revisions WHERE account = ? AND program_key = ? AND revision = ?
            """, key) { row in
            (row.text(0), try row.decode(1, as: WidgetProgram.self), try row.decode(2, as: WidgetState.self))
        }.first
        if let existing {
            guard existing == (digest, program, defaults) else { throw WidgetError.conflict }
            return
        }
        try db.execute("""
            INSERT INTO revisions (account, program_key, revision, digest, program, defaults) VALUES (?, ?, ?, ?, ?, ?)
            """, key + [.text(digest), .blob(try json(program)), .blob(try json(defaults))])
    }

    private func insert(_ db: SQLiteConnection, program: WidgetProgram, state: WidgetState,
                        copyTitle: String?) throws -> String {
        let id = UUID().uuidString
        try db.execute("""
            INSERT INTO documents (account, id, program_key, revision, pinned, title, state, state_version, updated_at)
            VALUES (?, ?, ?, ?, ?, NULLIF(?, ''), ?, 0, ?)
            """, [.text(account), .text(id), .text(program.programKey), .integer(program.revision),
                  .integer(copyTitle == nil ? 0 : 1), .text(copyTitle ?? ""), .blob(try json(state)), now()])
        return id
    }

    private func record(_ db: SQLiteConnection, _ key: String) throws -> Data? {
        try db.query("SELECT value FROM records WHERE account = ? AND key = ?", [.text(account), .text(key)]) {
            $0.data(0)
        }.first ?? nil
    }

    private func now() -> Value { .integer(Int(Date().timeIntervalSince1970)) }

    private func json(_ value: some Encodable) throws -> Data {
        do { return try JSONEncoder().encode(value) } catch { throw WidgetError.invalidState }
    }

    private static func migrate(_ db: SQLiteConnection) throws {
        func needsMigration() throws -> Bool {
            switch try db.query("PRAGMA user_version", map: { $0.integer(0) }).first {
            case 0: true
            case 2: false
            default: throw WidgetError.newerStorage
            }
        }
        guard try needsMigration() else { return }
        try db.transaction {
            // Another connection may have created the schema while this one waited for the lock.
            guard try needsMigration() else { return }
            try db.execute("""
                CREATE TABLE revisions (
                    account TEXT NOT NULL, program_key TEXT NOT NULL, revision INTEGER NOT NULL,
                    digest TEXT NOT NULL, program BLOB NOT NULL, defaults BLOB NOT NULL,
                    PRIMARY KEY (account, program_key, revision)
                )
                """)
            try db.execute("""
                CREATE TABLE documents (
                    account TEXT NOT NULL, id TEXT NOT NULL, program_key TEXT NOT NULL, revision INTEGER NOT NULL,
                    pinned INTEGER NOT NULL, title TEXT, state BLOB NOT NULL, state_version INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
                    PRIMARY KEY (account, id),
                    FOREIGN KEY (account, program_key, revision) REFERENCES revisions (account, program_key, revision)
                )
                """)
            try db.execute("CREATE UNIQUE INDEX installation ON documents (account, program_key) WHERE pinned = 0")
            try db.execute("""
                CREATE TABLE records (
                    account TEXT NOT NULL, key TEXT NOT NULL, value BLOB NOT NULL,
                    PRIMARY KEY (account, key)
                )
                """)
            try db.execute("PRAGMA user_version = 2")
        }
    }
}
