//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation

/// Keeping the play queue from one launch to the next.
extension Library {
    private enum Section: String, CaseIterable {
        case played, current, queued
    }

    /// Saves the queue in place of the last one.
    /// - Parameter position: Where the current track is, in seconds from its start.
    func save(_ queue: PlayQueue, position: TimeInterval) throws {
        let database = try database()
        let sections: [(Section, [PlayQueue.Entry])] = [
            (.played, queue.played), (.current, queue.current.map { [$0] } ?? []), (.queued, queue.queued),
        ]
        try database.transaction {
            try database.run("DELETE FROM queue_entry")
            for (section, entries) in sections {
                for (place, entry) in entries.enumerated() {
                    // A track that has just left the library is not in the queue either.
                    try database.run("""
                        INSERT INTO queue_entry (id, track_id, section, position)
                          SELECT ?, id, ?, ? FROM track WHERE id = ?
                        """, [.int(entry.id), .text(section.rawValue), .int(Int64(place)), .int(entry.track)])
                }
            }
            try database.run("DELETE FROM queue_left_out")
            for track in queue.leftOut {
                try database.run(
                    "INSERT INTO queue_left_out (track_id) SELECT id FROM track WHERE id = ?", [.int(track)])
            }
            try database.run("""
                INSERT OR REPLACE INTO queue_state (id, after_track_id, last_entry, position, is_cleared)
                  VALUES (1, (SELECT id FROM track WHERE id = ?), ?, ?, ?)
                """, [
                    queue.after.map { .int($0) } ?? .null, .int(queue.lastEntry), .double(position),
                    .int(queue.isCleared ? 1 : 0),
                ])
        }
    }

    /// The queue as it was last saved, without the tracks that have left the
    /// library since. It is empty if none was saved.
    func savedQueue() throws -> (queue: PlayQueue, position: TimeInterval) {
        let database = try database()
        var queue = PlayQueue()
        var position: TimeInterval = 0
        let state = try database.rows("SELECT after_track_id, last_entry, position, is_cleared FROM queue_state") {
            (
                after: $0.optionalInt(0).map(Int64.init), lastEntry: $0.int(1), position: $0.double(2) ?? 0,
                isCleared: $0.int(3) != 0
            )
        }
        if let state = state.first {
            queue.after = state.after
            queue.isCleared = state.isCleared
            queue.lastEntry = state.lastEntry
            position = state.position
        }
        func entries(_ section: Section) throws -> [PlayQueue.Entry] {
            try database.rows(
                "SELECT id, track_id FROM queue_entry WHERE section = ? ORDER BY position", [.text(section.rawValue)]
            ) { PlayQueue.Entry(id: $0.int(0), track: $0.int(1)) }
        }
        queue.played = try entries(.played)
        queue.current = try entries(.current).first
        queue.queued = try entries(.queued)
        queue.leftOut = Set(try database.rows("SELECT track_id FROM queue_left_out") { $0.int(0) })
        return (queue, queue.current == nil ? 0 : position)
    }
}
