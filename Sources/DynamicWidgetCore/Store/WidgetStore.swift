import Foundation
import Synchronization

/// An account-scoped connection to the shared App Group database. Pure persistence: callers validate
/// programs and state before handing them over. SQLite's writer lock serializes separate connections.
public final class WidgetStore: Sendable {
    private typealias Value = SQLiteConnection.Value

    private let database: Mutex<SQLiteConnection>
    private let account: String
    /// When `true`, each address `"<document>#<instance>"` keeps its own state. When `false`, the
    /// instance part is ignored and every address of a document reads and writes the document's
    /// latest-created instance.
    public let perWidgetState: Bool

    public init(url: URL, account: String, perWidgetState: Bool = false) throws {
        let connection = try SQLiteConnection(url: url)
        try Self.migrate(connection)
        database = Mutex(connection)
        self.account = account
        self.perWidgetState = perWidgetState
    }

    // MARK: - Addresses

    /// `"<document>#<instance>"`, or the bare document id for the document's default state.
    public static func address(document: String, instance: String?) -> String {
        guard let instance, !instance.isEmpty else { return document }
        return document + "#" + instance
    }

    /// Splits an address made by `address(document:instance:)`. Document ids never contain `#`.
    public static func components(of address: String) -> (document: String, instance: String?) {
        guard let mark = address.firstIndex(of: "#") else { return (address, nil) }
        let instance = String(address[address.index(after: mark)...])
        return (String(address[..<mark]), instance.isEmpty ? nil : instance)
    }

    // MARK: - Documents

    /// Every document with its default state: instance `""` with `perWidgetState`, else the latest.
    public func documents() throws -> [WidgetDocument] {
        try database.withLock { try documents($0, instance: defaultInstance, " ORDER BY d.pinned, d.rowid") }
    }

    /// Resolves an address. With `perWidgetState`, an instance seen for the first time is created
    /// from the document's defaults, with no `updatedAt`, so a refresh program refreshes it at once.
    public func document(id address: String) throws -> WidgetDocument? {
        try database.withLock { try resolve($0, address: address) }
    }

    /// The catalog installation, excluding pinned copies.
    public func installedDocument(programKey: String) throws -> WidgetDocument? {
        try database.withLock { try installed($0, programKey: programKey) }
    }

    /// The instances of a document other than its default `""`, oldest first.
    public func instances(of documentID: String) throws -> [WidgetInstance] {
        let document = Self.components(of: documentID).document
        return try database.withLock { db in
            try db.query("""
                SELECT instance_id, created_at, updated_at FROM instances
                WHERE account = ? AND document_id = ? AND instance_id <> '' ORDER BY created_at, rowid
                """, [.text(account), .text(document)]) { row in
                (row.text(0) ?? "", row.integer(1), row.integer(2))
            }.enumerated().map { offset, row in
                WidgetInstance(document: document, id: row.0, number: offset + 1,
                               createdAt: Date(timeIntervalSince1970: Double(row.1)),
                               updatedAt: Date(timeIntervalSince1970: Double(row.2)))
            }
        }
    }

    /// The instance with this id, of whichever document holds it. Instance ids are UUIDs, so at most one.
    public func instance(id: String) throws -> WidgetInstance? {
        guard !id.isEmpty else { return nil }
        let document = try database.withLock {
            try $0.query("SELECT document_id FROM instances WHERE account = ? AND instance_id = ? LIMIT 1",
                         [.text(account), .text(id)]) { $0.text(0) ?? "" }.first
        }
        return try document.flatMap { try instances(of: $0).first { $0.id == id } }
    }

    /// New program: inserts a document holding `defaults`. Same revision already installed: returns it.
    /// Older revision installed: stores `migrate(state)` of every instance under the new revision.
    /// Newer installed, or a different bundle already stored for this revision: `conflict`.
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
                        var migrated: [(String, Data)] = []
                        for (instance, state) in try instanceStates(db, document: current.id) {
                            migrated.append((instance, try json(migrate(state))))
                        }
                        try upgrade(db, document: current.id, to: program.revision, states: migrated)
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

    /// Compare-and-swap on `document.program.revision` and `document.stateVersion` of the instance
    /// `document.id` addresses; `conflict` otherwise.
    @discardableResult
    public func save(_ state: WidgetState, for document: WidgetDocument) throws -> WidgetDocument {
        let data = try json(state)
        let (documentID, instance) = Self.components(of: document.id)
        return try database.withLock { db in
            try db.transaction {
                if perWidgetState, let instance {
                    // The first save of an instance stores it, at state version 0, so the update below applies.
                    try db.execute("""
                        INSERT OR IGNORE INTO instances
                            (account, document_id, instance_id, state, state_version, created_at, updated_at)
                        SELECT d.account, d.id, ?, r.defaults, 0, ?, 0
                        FROM documents d
                        JOIN revisions r ON r.account = d.account AND r.program_key = d.program_key AND r.revision = d.revision
                        WHERE d.account = ? AND d.id = ?
                        """, [.text(instance), now(), .text(account), .text(documentID)])
                }
                let (selector, values) = instanceSelector(instance)
                let changed = try db.execute("""
                    UPDATE instances SET state = ?, state_version = state_version + 1, updated_at = ?
                    WHERE account = ? AND document_id = ? AND state_version = ? AND instance_id = \(selector)
                    AND EXISTS (SELECT 1 FROM documents WHERE account = ? AND id = ? AND revision = ?)
                    """, [.blob(data), now(), .text(account), .text(documentID), .integer(document.stateVersion)]
                        + values(documentID)
                        + [.text(account), .text(documentID), .integer(document.program.revision)])
                guard changed == 1 else {
                    _ = try required(db, id: documentID)
                    throw WidgetError.conflict
                }
                return try required(db, id: document.id)
            }
        }
    }

    /// A blank title (after trimming) clears the override, so the document shows the program's title again.
    public func rename(id: String, title: String) throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = Self.components(of: id).document
        let changed = try database.withLock {
            try $0.execute("UPDATE documents SET title = NULLIF(?, '') WHERE account = ? AND id = ?",
                           [.text(title), .text(account), .text(id)])
        }
        guard changed == 1 else { throw WidgetError.missingDocument }
    }

    /// Creates a pinned copy that keeps its revision when the catalog installation updates. It starts
    /// with the state of the instance `id` addresses.
    public func duplicate(id: String) throws -> WidgetDocument {
        try database.withLock { db in
            try db.transaction {
                let original = try required(db, id: id)
                return try required(db, id: insert(db, program: original.program, state: original.state,
                                                   copyTitle: original.title + " Copy"))
            }
        }
    }

    /// Removes a document and all of its instances.
    public func remove(id: String) throws {
        let id = Self.components(of: id).document
        let changed = try database.withLock {
            try $0.execute("DELETE FROM documents WHERE account = ? AND id = ?", [.text(account), .text(id)])
        }
        guard changed == 1 else { throw WidgetError.missingDocument }
    }

    /// Removes one instance by its address. A document's default instance cannot be removed.
    public func removeInstance(_ address: String) throws {
        let (document, instance) = Self.components(of: address)
        guard let instance else { throw WidgetError.missingDocument }
        let changed = try database.withLock {
            try $0.execute("DELETE FROM instances WHERE account = ? AND document_id = ? AND instance_id = ?",
                           [.text(account), .text(document), .text(instance)])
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
                for table in ["instances", "documents", "revisions", "records"] {
                    try db.execute("DELETE FROM \(table) WHERE account = ?", [.text(account)])
                }
            }
        }
    }

    // MARK: - Statements, called with the lock held

    private enum InstanceChoice {
        case named(String)
        case latest
    }

    private var defaultInstance: InstanceChoice { perWidgetState ? .named("") : .latest }

    /// The SQL that picks one instance of document `d`, with the values it binds.
    private func instanceSelector(_ instance: String?) -> (String, (String) -> [Value]) {
        switch perWidgetState ? .named(instance ?? "") : InstanceChoice.latest {
        case .named(let name): ("?", { _ in [.text(name)] })
        case .latest: ("""
            (SELECT instance_id FROM instances WHERE account = ? AND document_id = ?
             ORDER BY created_at DESC, rowid DESC LIMIT 1)
            """, { [.text(self.account), .text($0)] })
        }
    }

    // A null title follows the program's title; a rename stores an override.
    private func documents(_ db: SQLiteConnection, instance: InstanceChoice, address: String? = nil,
                           _ clause: String, _ values: [Value] = []) throws -> [WidgetDocument] {
        let selector = switch instance {
        case .named: "?"
        case .latest: """
            (SELECT instance_id FROM instances l WHERE l.account = d.account AND l.document_id = d.id
             ORDER BY l.created_at DESC, l.rowid DESC LIMIT 1)
            """
        }
        let instanceValues: [Value] = if case .named(let name) = instance { [.text(name)] } else { [] }
        return try db.query("""
            SELECT d.id, d.title, r.program, i.state, i.state_version, i.updated_at
            FROM documents d
            JOIN revisions r ON r.account = d.account AND r.program_key = d.program_key AND r.revision = d.revision
            JOIN instances i ON i.account = d.account AND i.document_id = d.id
            WHERE d.account = ? AND i.instance_id = \(selector)
            """ + clause, [.text(account)] + instanceValues + values) { row in
            let program = try row.decode(2, as: WidgetProgram.self)
            return WidgetDocument(id: address ?? row.text(0) ?? "", title: row.text(1) ?? program.title, program: program,
                                  state: try row.decode(3, as: WidgetState.self), stateVersion: row.integer(4),
                                  updatedAt: Date(timeIntervalSince1970: Double(row.integer(5))))
        }
    }

    /// Reads the instance an address names. With `perWidgetState`, an instance not saved yet reads as
    /// the program's defaults, never refreshed, without being stored: configuration screens and
    /// previews resolve addresses that may never be placed.
    private func resolve(_ db: SQLiteConnection, address: String) throws -> WidgetDocument? {
        let (document, instance) = Self.components(of: address)
        guard perWidgetState, let instance else {
            return try documents(db, instance: defaultInstance, " AND d.id = ?", [.text(document)]).first
        }
        let address = Self.address(document: document, instance: instance)
        if let saved = try documents(db, instance: .named(instance), address: address,
                                     " AND d.id = ?", [.text(document)]).first {
            return saved
        }
        return try db.query("""
            SELECT d.title, r.program, r.defaults FROM documents d
            JOIN revisions r ON r.account = d.account AND r.program_key = d.program_key AND r.revision = d.revision
            WHERE d.account = ? AND d.id = ?
            """, [.text(account), .text(document)]) { row in
            let program = try row.decode(1, as: WidgetProgram.self)
            return WidgetDocument(id: address, title: row.text(0) ?? program.title, program: program,
                                  state: try row.decode(2, as: WidgetState.self), stateVersion: 0,
                                  updatedAt: Date(timeIntervalSince1970: 0))
        }.first
    }

    private func required(_ db: SQLiteConnection, id: String) throws -> WidgetDocument {
        guard let document = try resolve(db, address: id) else { throw WidgetError.missingDocument }
        return document
    }

    private func installed(_ db: SQLiteConnection, programKey: String) throws -> WidgetDocument? {
        try documents(db, instance: defaultInstance, " AND d.program_key = ? AND d.pinned = 0", [.text(programKey)]).first
    }

    private func instanceStates(_ db: SQLiteConnection, document: String) throws -> [(String, WidgetState)] {
        try db.query("SELECT instance_id, state FROM instances WHERE account = ? AND document_id = ?",
                     [.text(account), .text(document)]) { row in
            (row.text(0) ?? "", try row.decode(1, as: WidgetState.self))
        }
    }

    /// Moves a document to `revision` with the already-migrated state of each of its instances.
    private func upgrade(_ db: SQLiteConnection, document: String, to revision: Int, states: [(String, Data)]) throws {
        try db.execute("UPDATE documents SET revision = ? WHERE account = ? AND id = ?",
                       [.integer(revision), .text(account), .text(document)])
        for (instance, state) in states {
            try db.execute("""
                UPDATE instances SET state = ?, updated_at = ? WHERE account = ? AND document_id = ? AND instance_id = ?
                """, [.blob(state), now(), .text(account), .text(document), .text(instance)])
        }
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
            INSERT INTO documents (account, id, program_key, revision, pinned, title)
            VALUES (?, ?, ?, ?, ?, NULLIF(?, ''))
            """, [.text(account), .text(id), .text(program.programKey), .integer(program.revision),
                  .integer(copyTitle == nil ? 0 : 1), .text(copyTitle ?? "")])
        try db.execute("""
            INSERT INTO instances (account, document_id, instance_id, state, state_version, created_at, updated_at)
            VALUES (?, ?, '', ?, 0, ?, ?)
            """, [.text(account), .text(id), .blob(try json(state)), now(), now()])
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
        func version() throws -> Int {
            let version = try db.query("PRAGMA user_version", map: { $0.integer(0) }).first ?? 0
            guard [0, 2, 3].contains(version) else { throw WidgetError.newerStorage }
            return version
        }
        guard try version() != 3 else { return }
        try db.transaction {
            // Another connection may have migrated the schema while this one waited for the lock.
            switch try version() {
            case 0: try createSchema(db)
            case 2: try upgradeFromVersion2(db)
            default: return
            }
            try db.execute("PRAGMA user_version = 3")
        }
    }

    private static func createSchema(_ db: SQLiteConnection) throws {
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
                pinned INTEGER NOT NULL, title TEXT,
                PRIMARY KEY (account, id),
                FOREIGN KEY (account, program_key, revision) REFERENCES revisions (account, program_key, revision)
            )
            """)
        try db.execute("CREATE UNIQUE INDEX installation ON documents (account, program_key) WHERE pinned = 0")
        try createInstances(db)
        try db.execute("""
            CREATE TABLE records (
                account TEXT NOT NULL, key TEXT NOT NULL, value BLOB NOT NULL,
                PRIMARY KEY (account, key)
            )
            """)
    }

    private static func createInstances(_ db: SQLiteConnection) throws {
        try db.execute("""
            CREATE TABLE instances (
                account TEXT NOT NULL, document_id TEXT NOT NULL, instance_id TEXT NOT NULL,
                state BLOB NOT NULL, state_version INTEGER NOT NULL,
                created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
                PRIMARY KEY (account, document_id, instance_id),
                FOREIGN KEY (account, document_id) REFERENCES documents (account, id) ON DELETE CASCADE
            )
            """)
    }

    /// Version 2 kept one state on each document. It becomes the document's default instance `""`.
    private static func upgradeFromVersion2(_ db: SQLiteConnection) throws {
        try createInstances(db)
        try db.execute("""
            INSERT INTO instances (account, document_id, instance_id, state, state_version, created_at, updated_at)
            SELECT account, id, '', state, state_version, updated_at, updated_at FROM documents
            """)
        for column in ["state", "state_version", "updated_at"] {
            try db.execute("ALTER TABLE documents DROP COLUMN \(column)")
        }
    }
}
