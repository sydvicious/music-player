//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Testing

@testable import MusicCore

struct QueueStorageTests {
    private let folder: TemporaryFolder
    private let library: Library
    private var file: URL { folder["Library/Library.sqlite"] }

    init() throws {
        folder = try TemporaryFolder("1.mp3", "2.mp3", "3.mp3", "4.mp3", "5.mp3")
        library = Library(file: folder["Library/Library.sqlite"])
    }

    /// Adds the five tracks, and gives back their IDs.
    private func add() async throws -> [Library.Track.ID] {
        try await library.add(await findMusic(in: [folder.url], includingSubfolders: true)).map(\.id)
    }

    /// A queue with something in every part of it.
    private func queue(of tracks: [Library.Track.ID]) -> PlayQueue {
        var queue = PlayQueue()
        queue.take(.chosen(tracks[0]))
        queue.take(.automatic(tracks[1]))
        queue.take(.automatic(tracks[2]))
        queue.addToQueue([tracks[4], tracks[0], tracks[4]])
        queue.startAutomatic(after: tracks[2], leavingOut: [tracks[3], tracks[4]])
        return queue
    }

    @Test func hasAnEmptyQueueAtFirst() async throws {
        let saved = try await library.savedQueue()
        #expect(saved.queue == PlayQueue())
        #expect(saved.position == 0)
    }

    @Test func remembersTheQueue() async throws {
        let queue = queue(of: try await add())
        try await library.save(queue, position: 12.5)
        let saved = try await Library(file: file).savedQueue()
        #expect(saved.queue == queue)
        #expect(saved.position == 12.5)
    }

    @Test func remembersThatTheQueueWasCleared() async throws {
        var queue = queue(of: try await add())
        queue.clear()
        try await library.save(queue, position: 3)
        let saved = try await Library(file: file).savedQueue()
        #expect(saved.queue == queue)
        #expect(saved.queue.isEmpty(in: [1, 2, 3, 4, 5]))
    }

    @Test func remembersOnlyTheLastQueue() async throws {
        let tracks = try await add()
        try await library.save(queue(of: tracks), position: 12.5)
        var queue = PlayQueue()
        queue.playNext([tracks[3]])
        try await library.save(queue, position: 0)
        let saved = try await Library(file: file).savedQueue()
        #expect(saved.queue == queue)
        #expect(saved.position == 0)
    }

    /// An entry must not be taken for one that was there before it.
    @Test func neverUsesAnEntrysIDAgain() async throws {
        let tracks = try await add()
        var queue = queue(of: tracks)
        let old = Set(queue.queued.map(\.id))
        queue.remove(old)
        try await library.save(queue, position: 0)
        var saved = try await Library(file: file).savedQueue().queue
        saved.addToQueue([tracks[0]])
        #expect(!old.contains(saved.queued[0].id))
    }

    @Test func forgetsTracksThatLeaveTheLibrary() async throws {
        let tracks = try await add()
        try await library.save(queue(of: tracks), position: 12.5)
        try await library.remove([tracks[0], tracks[2]])
        let saved = try await Library(file: file).savedQueue()
        #expect(saved.queue.played.map(\.track) == [tracks[1]])
        #expect(saved.queue.current == nil)
        #expect(saved.queue.queued.map(\.track) == [tracks[4], tracks[4]])
        #expect(saved.queue.after == nil)
        #expect(saved.position == 0, "the track that it was a position in is gone")
    }

    @Test func addsTheQueueToAnOlderLibrary() async throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            let database = try Database(path: file.path(percentEncoded: false))
            try database.migrate(Array(libraryMigrations.prefix(5)))
            try database.run("""
                INSERT INTO source (kind, locator, includes_subfolders, added_at, opened_with)
                  VALUES ('file', '/Music/1.mp3', 0, 0, 1)
                """)
            try database.run("INSERT INTO track (source_id, path, name) VALUES (1, '', '1.mp3')")
        }
        let track = try #require(try await library.tracks().first).id
        var queue = PlayQueue()
        queue.take(.chosen(track))
        try await library.save(queue, position: 3)
        #expect(try await library.savedQueue().queue == queue)
    }
}
