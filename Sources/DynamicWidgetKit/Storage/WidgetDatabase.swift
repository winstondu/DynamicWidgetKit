import Foundation
import SQLite3

/// The recursive lock covers the entire transaction, including synchronous calls
/// back into the same store. SQLite's writer lock serializes separate connections.
final class WidgetDatabase: @unchecked Sendable {
    private let handle: OpaquePointer
    private let lock = NSRecursiveLock()

    init(url: URL) throws {
        guard url.isFileURL else { throw WidgetStoreError.database(SQLITE_CANTOPEN) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var connection: OpaquePointer?
        let result = sqlite3_open(url.path, &connection)
        guard result == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            throw WidgetStoreError.database(result)
        }
        handle = connection
        sqlite3_busy_timeout(handle, 5_000)
        try execute("PRAGMA foreign_keys = ON")
        try enableWriteAheadLogging()
        try migrate()
    }

    deinit {
        sqlite3_close(handle)
    }

    private func enableWriteAheadLogging() throws {
        // Concurrent first opens can both hold read locks while switching to WAL.
        // SQLite bypasses its busy handler in that case to avoid a lock upgrade deadlock.
        let deadline = ContinuousClock.now + .seconds(5)
        while true {
            do {
                try execute("PRAGMA journal_mode = WAL")
                return
            } catch WidgetStoreError.database(SQLITE_BUSY) where ContinuousClock.now < deadline {
                sqlite3_sleep(10)
            }
        }
    }

    private func migrate() throws {
        func needsMigration() throws -> Bool {
            switch try query("PRAGMA user_version", map: { $0.integer(0) }).first {
            case 0: return true
            case 2: return false
            default: throw WidgetStoreError.newerDatabase
            }
        }

        guard try needsMigration() else { return }
        try transaction {
            // A second process may have initialized the file while we waited.
            guard try needsMigration() else { return }
            try execute("""
                CREATE TABLE revisions (
                    account TEXT NOT NULL, program_key TEXT NOT NULL, revision INTEGER NOT NULL,
                    digest TEXT NOT NULL, program BLOB NOT NULL, defaults BLOB NOT NULL,
                    PRIMARY KEY (account, program_key, revision)
                )
                """)
            try execute("""
                CREATE TABLE documents (
                    account TEXT NOT NULL, id TEXT NOT NULL, program_key TEXT NOT NULL, revision INTEGER NOT NULL,
                    pinned INTEGER NOT NULL, title TEXT, state BLOB NOT NULL, state_version INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
                    PRIMARY KEY (account, id),
                    FOREIGN KEY (account, program_key, revision) REFERENCES revisions (account, program_key, revision)
                )
                """)
            try execute("CREATE UNIQUE INDEX installation ON documents (account, program_key) WHERE pinned = 0")
            try execute("""
                CREATE TABLE records (
                    account TEXT NOT NULL, key TEXT NOT NULL, value BLOB NOT NULL,
                    PRIMARY KEY (account, key)
                )
                """)
            try execute("PRAGMA user_version = 2")
        }
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try lock.withLock {
            let nested = sqlite3_get_autocommit(handle) == 0
            try execute(nested ? "SAVEPOINT nested_write" : "BEGIN IMMEDIATE")
            do {
                let result = try body()
                try execute(nested ? "RELEASE nested_write" : "COMMIT")
                return result
            } catch {
                if nested {
                    _ = try? execute("ROLLBACK TO nested_write")
                    _ = try? execute("RELEASE nested_write")
                } else {
                    _ = try? execute("ROLLBACK")
                }
                throw error
            }
        }
    }

    @discardableResult
    func execute(_ sql: String, _ values: [Value] = []) throws -> Int {
        try lock.withLock {
            _ = try query(sql, values) { _ in () }
            return Int(sqlite3_changes(handle))
        }
    }

    func query<T>(_ sql: String, _ values: [Value] = [], map: (Row) throws -> T) throws -> [T] {
        try lock.withLock {
            var statement: OpaquePointer?
            let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
            guard result == SQLITE_OK, let statement else { throw WidgetStoreError.database(result) }
            defer { sqlite3_finalize(statement) }

            for (offset, value) in values.enumerated() {
                try value.bind(to: statement, index: Int32(offset + 1))
            }
            var rows: [T] = []
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW: rows.append(try map(Row(statement: statement)))
                case SQLITE_DONE: return rows
                default: throw WidgetStoreError.database(sqlite3_errcode(handle))
                }
            }
        }
    }

    enum Value: Sendable {
        case text(String)
        case integer(Int)
        case data(Data)

        static func json<T: Encodable>(_ value: T) throws -> Value {
            .data(try JSONEncoder().encode(value))
        }

        fileprivate func bind(to statement: OpaquePointer, index: Int32) throws {
            // Swift only guarantees the input pointers through the call.
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let result: Int32
            switch self {
            case .text(let text):
                result = sqlite3_bind_text64(statement, index, text, UInt64(text.utf8.count), transient, UInt8(SQLITE_UTF8))
            case .integer(let number):
                result = sqlite3_bind_int64(statement, index, Int64(number))
            case .data(let data):
                result = data.withUnsafeBytes {
                    sqlite3_bind_blob64(statement, index, $0.baseAddress, UInt64($0.count), transient)
                }
            }
            guard result == SQLITE_OK else { throw WidgetStoreError.database(result) }
        }
    }

    struct Row {
        fileprivate let statement: OpaquePointer

        func integer(_ column: Int32) -> Int {
            Int(sqlite3_column_int64(statement, column))
        }

        func text(_ column: Int32) -> String? {
            guard let pointer = sqlite3_column_text(statement, column) else { return nil }
            let count = Int(sqlite3_column_bytes(statement, column))
            return String(decoding: UnsafeBufferPointer(start: pointer, count: count), as: UTF8.self)
        }

        func decode<T: Decodable>(_ column: Int32, as type: T.Type) throws -> T {
            guard let bytes = sqlite3_column_blob(statement, column) else { throw WidgetStoreError.database(SQLITE_CORRUPT) }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
            return try JSONDecoder().decode(type, from: data)
        }
    }
}
