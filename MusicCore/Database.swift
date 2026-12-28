//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import SQLite3

/// A connection to an SQLite database.
///
/// It is not `Sendable`: whatever owns it, such as an actor, keeps it to itself.
final class Database {
    enum Value {
        case null
        case int(Int64)
        case double(Double)
        case text(String)
        case blob(Data)
    }

    /// One row of a result. It is good only until the next one is read.
    struct Row {
        fileprivate let statement: OpaquePointer

        func int(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }

        /// Nil if there is nothing there, where `int` is 0.
        func optionalInt(_ column: Int32) -> Int? { isNull(column) ? nil : Int(int(column)) }

        func double(_ column: Int32) -> Double? {
            isNull(column) ? nil : sqlite3_column_double(statement, column)
        }

        private func isNull(_ column: Int32) -> Bool { sqlite3_column_type(statement, column) == SQLITE_NULL }

        func text(_ column: Int32) -> String? {
            sqlite3_column_text(statement, column).map { String(cString: $0) }
        }

        func data(_ column: Int32) -> Data? {
            guard !isNull(column) else { return nil }
            // There is no pointer to an empty blob.
            guard let bytes = sqlite3_column_blob(statement, column) else { return Data() }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
        }
    }

    private let handle: OpaquePointer

    /// Opens the database at a path, and makes it if there is none. The path
    /// `:memory:` is a new one that is never on disk.
    init(path: String) throws {
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        guard result == SQLITE_OK, let handle else {
            let reason = String(cString: handle.map { sqlite3_errmsg($0) } ?? sqlite3_errstr(result))
            sqlite3_close_v2(handle)
            throw DatabaseError(reason: reason)
        }
        self.handle = handle
        sqlite3_busy_timeout(handle, 5_000)
        try execute("PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;")
    }

    deinit { sqlite3_close_v2(handle) }

    var lastInsertedID: Int64 { sqlite3_last_insert_rowid(handle) }

    /// Runs any number of statements, which take no values.
    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    }

    /// Runs one statement. Each `?` in it stands for the next of the values.
    func run(_ sql: String, _ values: [Value] = []) throws {
        _ = try rows(sql, values) { _ in }
    }

    /// Runs one statement, and makes something of each row that it gives.
    func rows<T>(_ sql: String, _ values: [Value] = [], _ transform: (Row) throws -> T) throws -> [T] {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared else {
            throw error()
        }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            guard bind(value, to: statement, at: Int32(index + 1)) == SQLITE_OK else { throw error() }
        }
        var results: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: results.append(try transform(Row(statement: statement)))
            case SQLITE_DONE: return results
            default: throw error()
            }
        }
    }

    /// Makes every change in `body`, or none of them if it throws.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            // SQLite may already have done this itself, on a full disk for one.
            try? execute("ROLLBACK")
            throw error
        }
    }

    // MARK: Migrations

    /// How many migrations have been applied.
    var version: Int {
        get throws { Int(try rows("PRAGMA user_version") { $0.int(0) }.first ?? 0) }
    }

    /// Applies the migrations that this database has not had yet, in order. One
    /// that fails changes nothing, and leaves those before it in place.
    ///
    /// Migrations are only ever added to the end of the list. One that has been
    /// released is never edited, since it is not applied twice.
    func migrate(_ migrations: [String]) throws {
        let version = try version
        guard version <= migrations.count else {
            throw DatabaseError(reason: "It was made by a later version of the app.")
        }
        for (index, sql) in migrations.enumerated().dropFirst(version) {
            try transaction {
                try execute(sql)
                try execute("PRAGMA user_version = \(index + 1)")
            }
        }
    }

    private func bind(_ value: Value, to statement: OpaquePointer, at index: Int32) -> Int32 {
        // SQLite makes its own copy of what it is given.
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        switch value {
        case .null:
            return sqlite3_bind_null(statement, index)
        case .int(let int):
            return sqlite3_bind_int64(statement, index, int)
        case .double(let double):
            return sqlite3_bind_double(statement, index, double)
        case .text(let text):
            return sqlite3_bind_text(statement, index, text, -1, copy)
        case .blob(let data):
            guard !data.isEmpty else { return sqlite3_bind_zeroblob(statement, index, 0) }
            return data.withUnsafeBytes {
                sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), copy)
            }
        }
    }

    private func error() -> DatabaseError {
        DatabaseError(reason: String(cString: sqlite3_errmsg(handle)))
    }
}

struct DatabaseError: LocalizedError, Equatable {
    let reason: String
    var errorDescription: String? { reason }
}
