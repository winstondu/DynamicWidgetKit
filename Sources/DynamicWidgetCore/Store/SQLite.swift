import Foundation
import SQLite3

/// One SQLite connection. Not thread-safe: `WidgetStore` keeps it behind a `Mutex`.
/// Every failure is thrown as `WidgetError.storage` with SQLite's result code.
final class SQLiteConnection {
    enum Value {
        case integer(Int)
        case text(String)
        case blob(Data)
    }

    struct Row {
        fileprivate let statement: OpaquePointer

        func integer(_ column: Int32) -> Int { Int(sqlite3_column_int64(statement, column)) }

        func text(_ column: Int32) -> String? {
            guard let pointer = sqlite3_column_text(statement, column) else { return nil }
            return String(decoding: UnsafeBufferPointer(start: pointer, count: Int(sqlite3_column_bytes(statement, column))), as: UTF8.self)
        }

        func data(_ column: Int32) -> Data? {
            sqlite3_column_blob(statement, column).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(statement, column))) }
        }

        func decode<T: Decodable>(_ column: Int32, as type: T.Type) throws -> T {
            try SQLiteConnection.decode(type, from: data(column))
        }
    }

    /// Decodes a stored JSON column. Bytes that do not decode are reported as a corrupt database.
    static func decode<T: Decodable>(_ type: T.Type, from data: Data?) throws -> T {
        guard let data, let value = try? JSONDecoder().decode(type, from: data) else {
            throw WidgetError.storage(SQLITE_CORRUPT)
        }
        return value
    }

    private let handle: OpaquePointer

    init(url: URL) throws {
        guard url.isFileURL else { throw WidgetError.storage(SQLITE_CANTOPEN) }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            throw WidgetError.storage(SQLITE_CANTOPEN)
        }
        var connection: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &connection, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil)
        guard result == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            throw WidgetError.storage(result)
        }
        handle = connection
        sqlite3_busy_timeout(handle, 5_000)
        try execute("PRAGMA foreign_keys = ON")
        // Concurrent first opens can both hold read locks while switching to WAL. SQLite skips the busy
        // handler there to avoid a lock-upgrade deadlock, so retry by hand.
        let deadline = ContinuousClock.now + .seconds(5)
        while true {
            do {
                try execute("PRAGMA journal_mode = WAL")
                break
            } catch WidgetError.storage(SQLITE_BUSY) where ContinuousClock.now < deadline {
                sqlite3_sleep(10)
            }
        }
    }

    deinit { sqlite3_close(handle) }

    /// Returns the number of rows the statement changed.
    @discardableResult
    func execute(_ sql: String, _ values: [Value] = []) throws -> Int {
        _ = try query(sql, values) { _ in () }
        return Int(sqlite3_changes(handle))
    }

    func query<T>(_ sql: String, _ values: [Value] = [], map: (Row) throws -> T) throws -> [T] {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else { throw WidgetError.storage(result) }
        defer { sqlite3_finalize(statement) }
        // SQLITE_TRANSIENT: Swift only guarantees the bound pointers during the call.
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let bound = switch value {
            case .integer(let number): sqlite3_bind_int64(statement, index, Int64(number))
            case .text(let text): sqlite3_bind_text64(statement, index, text, UInt64(text.utf8.count), transient, UInt8(SQLITE_UTF8))
            case .blob(let data): data.withUnsafeBytes { sqlite3_bind_blob64(statement, index, $0.baseAddress, UInt64($0.count), transient) }
            }
            guard bound == SQLITE_OK else { throw WidgetError.storage(bound) }
        }
        var rows: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: rows.append(try map(Row(statement: statement)))
            case SQLITE_DONE: return rows
            case let code: throw WidgetError.storage(code)
            }
        }
    }

    /// Runs `body` in a write transaction (`BEGIN IMMEDIATE`) and rolls back if it throws. Not reentrant.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try begin()
        do {
            let result = try body()
            try commit()
            return result
        } catch {
            rollback()
            throw error
        }
    }

    // The explicit form is for bodies that call caller-supplied closures: passing such a closure to
    // `transaction` would merge this connection into the caller's isolation region.
    func begin() throws { try execute("BEGIN IMMEDIATE") }
    func commit() throws { try execute("COMMIT") }
    func rollback() { _ = try? execute("ROLLBACK") }
}
