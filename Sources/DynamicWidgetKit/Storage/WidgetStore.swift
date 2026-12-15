import Foundation

public enum WidgetStoreError: LocalizedError {
    case database(Int32)
    case newerDatabase
    case missingDocument
    case staleRevision
    case revisionConflict
    case incompatibleState
    case emptyTitle

    public var errorDescription: String? {
        switch self {
        case .database: return "Widget storage is unavailable. Unlock your device and try again."
        case .newerDatabase: return "Update the app to access this widget library."
        case .missingDocument: return "This widget is no longer available. Choose another widget."
        case .staleRevision: return "This widget has been updated. Refresh and try again."
        case .revisionConflict: return "This download conflicts with an existing revision. Refresh the catalog."
        case .incompatibleState: return "The widget is incompatible with the saved values."
        case .emptyTitle: return "Enter a title for this widget."
        }
    }
}

/// An account-scoped connection to the shared App Group database.
public struct WidgetStore: Sendable {
    private let database: WidgetDatabase
    private let account: WidgetDatabase.Value

    public init(url: URL, account: String) throws {
        self.account = .text(account)
        database = try WidgetDatabase(url: url)
    }

    // A null title follows catalog updates. A rename sets an explicit override.
    private static let documentQuery = """
        SELECT id, title, program, state, state_version
        FROM documents JOIN revisions USING (account, program_key, revision)
        WHERE account = ?
        """

    private static func readDocument(_ row: WidgetDatabase.Row) throws -> WidgetDocument {
        guard let id = row.text(0) else { throw WidgetStoreError.missingDocument }
        let program = try row.decode(2, as: WidgetProgram.self)
        let state = try row.decode(3, as: WidgetState.self)
        try validate(state, for: program)
        return WidgetDocument(id: id, title: row.text(1) ?? program.title, program: program,
                              state: state, stateVersion: row.integer(4))
    }

    public func documents() throws -> [WidgetDocument] {
        try database.query(Self.documentQuery + " ORDER BY pinned, documents.rowid", [account], map: Self.readDocument)
    }

    public func document(id: String) throws -> WidgetDocument? {
        try database.query(Self.documentQuery + " AND id = ?", [account, .text(id)], map: Self.readDocument).first
    }

    /// The catalog installation, excluding independent pinned copies.
    public func installedDocument(programKey: String) throws -> WidgetDocument? {
        try database.query(
            Self.documentQuery + " AND program_key = ? AND pinned = 0",
            [account, .text(programKey)], map: Self.readDocument
        ).first
    }

    private func requiredDocument(id: String) throws -> WidgetDocument {
        guard let document = try document(id: id) else { throw WidgetStoreError.missingDocument }
        return document
    }

    private static func validate(_ state: WidgetState, for program: WidgetProgram) throws {
        guard state.count == program.stateSchema.count else { throw WidgetStoreError.incompatibleState }
        for (name, value) in state {
            switch (program.stateSchema[name], value) {
            case ("integer", .integer), ("boolean", .boolean), ("string", .string), ("null", .null):
                continue
            default:
                throw WidgetStoreError.incompatibleState
            }
        }
    }

    /// The caller verifies the download digest before installation.
    public func install(program: WidgetProgram, digest: String, defaults: WidgetState) throws -> WidgetDocument {
        let runtime = try WidgetRuntime(program: program)
        guard defaults == runtime.defaults else { throw WidgetStoreError.incompatibleState }
        return try install(program: program, digest: digest, runtime: runtime)
    }

    func install(program: WidgetProgram, digest: String, runtime: WidgetRuntime) throws -> WidgetDocument {
        let defaults = runtime.defaults
        let installed: WidgetDocument? = try database.transaction {
            let current = try installedDocument(programKey: program.programKey)
            if let current, current.program.revision > program.revision {
                throw WidgetStoreError.staleRevision
            }
            try saveRevision(program: program, digest: digest, defaults: defaults)
            guard let current else {
                return try insertDocument(program: program, state: defaults, copyTitle: nil)
            }
            if current.program.revision == program.revision { return current }

            // Keep incompatible revisions inactive. Never silently drop or retype saved values.
            for (key, type) in current.program.stateSchema where program.stateSchema[key] != type {
                return nil
            }
            let state = defaults.merging(current.state) { _, saved in saved }
            // A matching type can still violate a new component's range or size limit.
            guard (try? runtime.render(state: state)) != nil else { return nil }
            try database.execute("""
                UPDATE documents SET revision = ?, state = ?, updated_at = unixepoch()
                WHERE account = ? AND id = ?
                """, [.integer(program.revision), .json(state), account, .text(current.id)])
            return try requiredDocument(id: current.id)
        }
        guard let installed else { throw WidgetStoreError.incompatibleState }
        return installed
    }

    private func saveRevision(program: WidgetProgram, digest: String, defaults: WidgetState) throws {
        let key: [WidgetDatabase.Value] = [account, .text(program.programKey), .integer(program.revision)]
        let existing = try database.query("""
            SELECT digest, program, defaults FROM revisions
            WHERE account = ? AND program_key = ? AND revision = ?
            """, key) { row in
                (row.text(0), try row.decode(1, as: WidgetProgram.self), try row.decode(2, as: WidgetState.self))
            }.first
        if let existing {
            guard existing == (digest, program, defaults) else { throw WidgetStoreError.revisionConflict }
            return
        }
        try database.execute("""
            INSERT INTO revisions (account, program_key, revision, digest, program, defaults)
            VALUES (?, ?, ?, ?, ?, ?)
            """, key + [.text(digest), .json(program), .json(defaults)])
    }

    private func insertDocument(program: WidgetProgram, state: WidgetState, copyTitle: String?) throws -> WidgetDocument {
        let id = UUID().uuidString
        try database.execute("""
            INSERT INTO documents (account, id, program_key, revision, pinned, title, state, state_version)
            VALUES (?, ?, ?, ?, ?, NULLIF(?, ''), ?, 0)
            """, [account, .text(id), .text(program.programKey), .integer(program.revision),
                  .integer(copyTitle == nil ? 0 : 1), .text(copyTitle ?? ""), .json(state)])
        return try requiredDocument(id: id)
    }

    public func mutate(
        id: String, revision: Int, _ body: (WidgetDocument) throws -> WidgetState
    ) throws -> WidgetDocument {
        try database.transaction {
            let current = try requiredDocument(id: id)
            guard current.program.revision == revision else { throw WidgetStoreError.staleRevision }
            let state = try body(current)
            try Self.validate(state, for: current.program)
            let count = try database.execute("""
                UPDATE documents SET state = ?, state_version = state_version + 1, updated_at = unixepoch()
                WHERE account = ? AND id = ? AND revision = ? AND state_version = ?
                """, [.json(state), account, .text(id), .integer(revision), .integer(current.stateVersion)])
            guard count == 1 else { throw WidgetStoreError.staleRevision }
            return try requiredDocument(id: id)
        }
    }

    public func rename(id: String, title: String) throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw WidgetStoreError.emptyTitle }
        let count = try database.execute("""
            UPDATE documents SET title = ?, updated_at = unixepoch() WHERE account = ? AND id = ?
            """, [.text(title), account, .text(id)])
        guard count == 1 else { throw WidgetStoreError.missingDocument }
    }

    public func duplicate(id: String) throws -> WidgetDocument {
        try database.transaction {
            let original = try requiredDocument(id: id)
            return try insertDocument(program: original.program, state: original.state, copyTitle: original.title + " Copy")
        }
    }

    public func remove(id: String) throws {
        let count = try database.execute("DELETE FROM documents WHERE account = ? AND id = ?", [account, .text(id)])
        guard count == 1 else { throw WidgetStoreError.missingDocument }
    }

    public func record<T: Codable>(key: String, as type: T.Type) throws -> T? {
        try database.query("SELECT value FROM records WHERE account = ? AND key = ?", [account, .text(key)]) {
            try $0.decode(0, as: type)
        }.first
    }

    /// The synchronous body may install a program through this store in the
    /// same transaction. Perform network requests before entering the body.
    public func updateRecord<T: Codable, R>(
        key: String, defaultValue: T, _ body: (inout T) throws -> R
    ) throws -> R {
        try database.transaction {
            var value = try record(key: key, as: T.self) ?? defaultValue
            let result = try body(&value)
            try database.execute("""
                INSERT INTO records (account, key, value) VALUES (?, ?, ?)
                ON CONFLICT (account, key) DO UPDATE SET value = excluded.value
                """, [account, .text(key), .json(value)])
            return result
        }
    }

    public func clearAccount() throws {
        try database.transaction {
            try database.execute("DELETE FROM documents WHERE account = ?", [account])
            try database.execute("DELETE FROM revisions WHERE account = ?", [account])
            try database.execute("DELETE FROM records WHERE account = ?", [account])
        }
    }
}
