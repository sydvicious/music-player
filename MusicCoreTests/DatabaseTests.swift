//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Testing

@testable import MusicCore

struct DatabaseTests {
    private let database: Database

    init() throws {
        database = try Database(path: ":memory:")
        try database.execute("CREATE TABLE thing (id INTEGER PRIMARY KEY, name TEXT, data BLOB)")
    }

    private func names() throws -> [String?] {
        try database.rows("SELECT name FROM thing ORDER BY id") { $0.text(0) }
    }

    @Test func givesBackWhatItWasGiven() throws {
        let name = "Dvořák’s “9th”; DROP TABLE thing --"
        let data = Data([0, 1, 255])
        try database.run("INSERT INTO thing (id, name, data) VALUES (?, ?, ?)", [.int(1 << 40), .text(name), .blob(data)])
        let rows = try database.rows("SELECT id, name, data FROM thing WHERE name = ?", [.text(name)]) {
            ($0.int(0), $0.text(1), $0.data(2))
        }
        #expect(rows.count == 1)
        #expect(rows.first?.0 == 1 << 40)
        #expect(rows.first?.1 == name)
        #expect(rows.first?.2 == data)
        #expect(database.lastInsertedID == 1 << 40)
    }

    @Test func tellsNothingFromEmpty() throws {
        try database.run("INSERT INTO thing (name, data) VALUES (?, ?)", [.null, .null])
        try database.run("INSERT INTO thing (name, data) VALUES (?, ?)", [.text(""), .blob(Data())])
        #expect(try names() == [nil, ""])
        #expect(try database.rows("SELECT data FROM thing ORDER BY id") { $0.data(0) } == [nil, Data()])
    }

    @Test func undoesATransactionThatFails() throws {
        struct Stop: Error {}
        #expect(throws: Stop.self) {
            try database.transaction {
                try database.run("INSERT INTO thing (name) VALUES (?)", [.text("A")])
                throw Stop()
            }
        }
        #expect(try names().isEmpty)
        try database.transaction { try database.run("INSERT INTO thing (name) VALUES (?)", [.text("B")]) }
        #expect(try names() == ["B"])
    }

    @Test func saysWhatIsWrongWithAStatement() {
        #expect(throws: DatabaseError.self) { try database.execute("SELECT * FROM nothing") }
        #expect(throws: DatabaseError.self) { try database.run("INSERT INTO nothing VALUES (1)") }
    }

    // MARK: Migrations

    private let first = "CREATE TABLE one (id INTEGER PRIMARY KEY); INSERT INTO one VALUES (7);"
    private let second = "ALTER TABLE one ADD COLUMN name TEXT NOT NULL DEFAULT 'new';"

    @Test func appliesOnlyTheMigrationsThatAreMissing() throws {
        try database.migrate([first])
        #expect(try database.version == 1)
        // The first would fail if it were applied again.
        try database.migrate([first, second])
        try database.migrate([first, second])
        #expect(try database.version == 2)
        #expect(try database.rows("SELECT id, name FROM one") { "\($0.int(0)) \($0.text(1) ?? "")" } == ["7 new"])
    }

    @Test func staysAtTheLastMigrationThatWorked() throws {
        let broken = "CREATE TABLE two (id INTEGER); SELECT * FROM nothing;"
        #expect(throws: DatabaseError.self) { try database.migrate([first, broken]) }
        #expect(try database.version == 1)
        #expect(throws: DatabaseError.self) { try database.execute("SELECT * FROM two") }
    }

    /// Made by a later version of the app, which this one could damage.
    @Test func refusesADatabaseFromALaterVersion() throws {
        try database.migrate([first, second])
        #expect(throws: DatabaseError.self) { try database.migrate([first]) }
        #expect(try database.version == 2)
    }
}
