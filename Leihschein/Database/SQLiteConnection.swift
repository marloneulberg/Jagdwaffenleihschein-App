import Foundation
import SQLite3

/// A value that can be bound to or read from an SQLite statement.
nonisolated enum SQLValue: Equatable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}

/// One result row, addressed by column name.
nonisolated struct SQLRow: Sendable {
    let values: [String: SQLValue]

    func integer(_ column: String) -> Int64? {
        if case .integer(let value) = values[column] { return value }
        return nil
    }

    func real(_ column: String) -> Double? {
        switch values[column] {
        case .real(let value): value
        case .integer(let value): Double(value)
        default: nil
        }
    }

    func text(_ column: String) -> String? {
        if case .text(let value) = values[column] { return value }
        return nil
    }

    func blob(_ column: String) -> Data? {
        if case .blob(let value) = values[column] { return value }
        return nil
    }
}

nonisolated struct SQLiteError: LocalizedError, Sendable {
    let code: Int32
    let message: String

    var errorDescription: String? { "SQLite-Fehler \(code): \(message)" }
}

/// Minimal wrapper around the SQLite C API that ships with the OS.
///
/// Not thread-safe by design: the app only touches the database from the main actor.
nonisolated final class SQLiteConnection {
    private var handle: OpaquePointer?

    /// SQLite copies bound text and blobs when given this destructor.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Opens (and creates if needed) the database at `path`.
    /// Pass `":memory:"` for a throwaway in-memory database.
    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(path, &handle, flags, nil)
        guard result == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            sqlite3_close_v2(handle)
            handle = nil
            throw SQLiteError(code: result, message: message)
        }
        try execute("PRAGMA foreign_keys = ON")
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    /// Executes one or more statements without parameters or results.
    func execute(_ sql: String) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(handle, sql, nil, nil, &errorMessage)
        if result != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) } ?? lastErrorMessage
            sqlite3_free(errorMessage)
            throw SQLiteError(code: result, message: message)
        }
    }

    /// Runs a single statement that does not return rows.
    func run(_ sql: String, _ parameters: [SQLValue] = []) throws {
        let statement = try prepare(sql, parameters)
        defer { sqlite3_finalize(statement) }
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else {
            throw SQLiteError(code: result, message: lastErrorMessage)
        }
    }

    /// Runs a query and returns all rows.
    func query(_ sql: String, _ parameters: [SQLValue] = []) throws -> [SQLRow] {
        let statement = try prepare(sql, parameters)
        defer { sqlite3_finalize(statement) }

        var rows: [SQLRow] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else {
                throw SQLiteError(code: result, message: lastErrorMessage)
            }
            rows.append(readRow(statement))
        }
        return rows
    }

    var lastInsertRowID: Int64 { sqlite3_last_insert_rowid(handle) }

    /// Number of rows modified by the most recent statement.
    var changes: Int { Int(sqlite3_changes(handle)) }

    /// Schema version stored in the database header.
    var userVersion: Int {
        let rows = try? query("PRAGMA user_version")
        return Int(rows?.first?.integer("user_version") ?? 0)
    }

    func setUserVersion(_ version: Int) throws {
        try execute("PRAGMA user_version = \(version)")
    }

    /// Returns the complete database as the bytes of an SQLite file.
    func serialize() throws -> Data {
        var size: sqlite3_int64 = 0
        guard let bytes = sqlite3_serialize(handle, "main", &size, 0) else {
            throw SQLiteError(code: SQLITE_NOMEM, message: "could not serialize the database")
        }
        defer { sqlite3_free(bytes) }
        return Data(bytes: bytes, count: Int(size))
    }

    /// Replaces the database's contents with `data`, the bytes of an SQLite file.
    /// The connection must be an in-memory database.
    func deserialize(_ data: Data) throws {
        guard !data.isEmpty, let buffer = sqlite3_malloc64(sqlite3_uint64(data.count)) else {
            throw SQLiteError(code: SQLITE_NOMEM, message: "could not allocate the database")
        }
        data.withUnsafeBytes { source in
            buffer.copyMemory(from: source.baseAddress!, byteCount: data.count)
        }
        // SQLite takes ownership of the buffer, also when the call fails.
        let result = sqlite3_deserialize(
            handle,
            "main",
            buffer.assumingMemoryBound(to: UInt8.self),
            sqlite3_int64(data.count),
            sqlite3_int64(data.count),
            UInt32(SQLITE_DESERIALIZE_FREEONCLOSE | SQLITE_DESERIALIZE_RESIZEABLE)
        )
        guard result == SQLITE_OK else {
            throw SQLiteError(code: result, message: lastErrorMessage)
        }
        // A deserialized database is not checked until it is read.
        let check = try query("PRAGMA quick_check")
        guard check.first?.text("quick_check") == "ok" else {
            throw SQLiteError(code: SQLITE_CORRUPT, message: "database is corrupt")
        }
        try execute("PRAGMA foreign_keys = ON")
    }

    /// Runs `body` inside a transaction, rolling back if it throws.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE TRANSACTION")
        do {
            let value = try body()
            try execute("COMMIT TRANSACTION")
            return value
        } catch {
            try? execute("ROLLBACK TRANSACTION")
            throw error
        }
    }

    // MARK: - Private

    private var lastErrorMessage: String {
        handle.map { String(cString: sqlite3_errmsg($0)) } ?? "database is closed"
    }

    private func prepare(_ sql: String, _ parameters: [SQLValue]) throws -> OpaquePointer? {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK else {
            throw SQLiteError(code: result, message: lastErrorMessage)
        }
        for (offset, value) in parameters.enumerated() {
            let index = Int32(offset + 1)
            let bindResult: Int32
            switch value {
            case .null:
                bindResult = sqlite3_bind_null(statement, index)
            case .integer(let number):
                bindResult = sqlite3_bind_int64(statement, index, number)
            case .real(let number):
                bindResult = sqlite3_bind_double(statement, index, number)
            case .text(let string):
                bindResult = sqlite3_bind_text(statement, index, string, -1, Self.transient)
            case .blob(let data):
                bindResult = data.withUnsafeBytes { buffer in
                    sqlite3_bind_blob(statement, index, buffer.baseAddress, Int32(buffer.count), Self.transient)
                }
            }
            guard bindResult == SQLITE_OK else {
                sqlite3_finalize(statement)
                throw SQLiteError(code: bindResult, message: lastErrorMessage)
            }
        }
        return statement
    }

    private func readRow(_ statement: OpaquePointer?) -> SQLRow {
        var values: [String: SQLValue] = [:]
        for column in 0..<sqlite3_column_count(statement) {
            let name = String(cString: sqlite3_column_name(statement, column))
            switch sqlite3_column_type(statement, column) {
            case SQLITE_INTEGER:
                values[name] = .integer(sqlite3_column_int64(statement, column))
            case SQLITE_FLOAT:
                values[name] = .real(sqlite3_column_double(statement, column))
            case SQLITE_TEXT:
                values[name] = .text(String(cString: sqlite3_column_text(statement, column)))
            case SQLITE_BLOB:
                let count = Int(sqlite3_column_bytes(statement, column))
                if let bytes = sqlite3_column_blob(statement, column), count > 0 {
                    values[name] = .blob(Data(bytes: bytes, count: count))
                } else {
                    values[name] = .blob(Data())
                }
            default:
                values[name] = .null
            }
        }
        return SQLRow(values: values)
    }
}
