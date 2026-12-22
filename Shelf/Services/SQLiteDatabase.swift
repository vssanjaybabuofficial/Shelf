import Foundation
import SQLite3

struct SQLiteError: LocalizedError, Equatable {
    let code: Int32
    let message: String

    var errorDescription: String? { message }

    /// The file is damaged or is not a database at all.
    var isCorruption: Bool { [SQLITE_CORRUPT, SQLITE_NOTADB].contains(code & 0xFF) }
}

enum SQLiteValue {
    case int(Int)
    case text(String)
}

/// A minimal wrapper over the system SQLite. Not thread-safe: keep each one inside an actor.
final class SQLiteDatabase {
    struct Row {
        fileprivate let statement: OpaquePointer

        func int(_ column: Int32) -> Int { Int(sqlite3_column_int64(statement, column)) }
        func double(_ column: Int32) -> Double { sqlite3_column_double(statement, column) }
        func text(_ column: Int32) -> String {
            sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
        }
    }

    private var handle: OpaquePointer?
    /// Tells SQLite to copy bound strings, because Swift frees them after the call.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL) throws {
        let code = sqlite3_open_v2(url.path(percentEncoded: false), &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        guard code == SQLITE_OK else {
            let error = currentError(code)
            sqlite3_close_v2(handle)
            handle = nil
            throw error
        }
        sqlite3_busy_timeout(handle, 2000)
    }

    deinit { sqlite3_close_v2(handle) }

    /// Writes a consistent copy of an open database, including changes still in its write-ahead log.
    static func copy(_ source: URL, to destination: URL) throws {
        guard FileManager.default.fileExists(atPath: source.path(percentEncoded: false)) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: source.path(percentEncoded: false)])
        }
        try SQLiteDatabase(url: source).run("VACUUM INTO ?", [.text(destination.path(percentEncoded: false))])
    }

    /// Throws when an existing database file is damaged.
    static func checkIntegrity(of url: URL) throws {
        let db = try SQLiteDatabase(url: url)
        var report = ""
        try db.query("PRAGMA quick_check(1)") { report = $0.text(0) }
        guard report == "ok" else { throw SQLiteError(code: SQLITE_CORRUPT, message: report) }
    }

    func run(_ sql: String, _ values: [SQLiteValue] = []) throws {
        try query(sql, values) { _ in }
    }

    /// Runs one statement and calls `body` for every row.
    func query(_ sql: String, _ values: [SQLiteValue] = [], _ body: (Row) throws -> Void) throws {
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(handle, sql, -1, &statement, nil))
        guard let statement else { return }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let position = Int32(offset + 1)
            switch value {
            case .int(let number): try check(sqlite3_bind_int64(statement, position, Int64(number)))
            case .text(let string): try check(sqlite3_bind_text(statement, position, string, -1, Self.transient))
            }
        }
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return }
            guard code == SQLITE_ROW else { throw currentError(code) }
            try body(Row(statement: statement))
        }
    }

    func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try body()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    private func check(_ code: Int32) throws {
        guard code == SQLITE_OK else { throw currentError(code) }
    }

    private func currentError(_ code: Int32) -> SQLiteError {
        SQLiteError(code: code, message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Out of memory")
    }
}
