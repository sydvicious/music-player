//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import os

private let log = Logger(subsystem: "com.sydpolk.MyMusicLibrary", category: "library")

/// The tracks that the app remembers, and where they are.
///
/// It is made of sources, each a folder or a file that the user opened. The
/// files stay where they are, and nothing here changes them.
public actor Library {
    public struct Track: Identifiable, Equatable, Sendable {
        public let id: Int64
        /// The name of its file.
        public let name: String
        /// Nil until they have been read.
        public internal(set) var tags: Tags?
        /// True if an older version of the app read them, which did not read all that
        /// this one does.
        var areTagsOld = false
        /// What is wrong with it, if anything.
        public internal(set) var problem: TrackProblem?
        let folder: Folder
        /// The folder or file that the user opened, which it came with.
        let source: Int64

        /// What to call it: the name of its file, if it has no title.
        public var title: String { tags?.title ?? name }
    }

    /// Tracks are listed together if they are in one folder and were opened
    /// together.
    struct Folder: Hashable, Sendable {
        /// Which was opened first.
        let opened: Int64
        let path: String
        /// The source, if that is a folder.
        let source: Int64
    }

    /// Thrown when a source is no longer on a drive that is connected.
    struct SourceGone: Error {}

    /// Thrown when the system was asked to connect a source's drive, and did not.
    struct CouldNotMount: Error {
        /// Why, as the system has it.
        let reason: String
    }

    /// The drive of a source, which is not connected.
    struct AbsentDrive: Equatable, Sendable {
        let name: String
        /// True if it is known to be on a network, so that the system can be asked
        /// to connect it. One that was plugged in has to be plugged in again.
        let isOnNetwork: Bool
    }

    /// Where a source is now, and the permission to read it.
    private struct Root {
        let url: URL
        let access: FileAccess
    }

    private let file: URL?
    let disk: any Disk
    private let readTags: TagReader?
    private let queue: TaskQueue
    private var openDatabase: Database?
    private var roots: [Int64: Root] = [:]

    public typealias TagReader = @Sendable (URL) async throws -> Tags

    /// - Parameters:
    ///   - file: The database, which is made if it is not there. If this is nil,
    ///     the library is only in memory.
    ///   - queue: What reads and downloads files.
    ///   - readTags: Reads the tags of a file. If this is nil, none are read.
    public init(
        file: URL?, disk: any Disk = SystemDisk(), queue: TaskQueue = TaskQueue(),
        readTags: TagReader? = { try await Tags(readingFrom: $0) }
    ) {
        self.file = file
        self.disk = disk
        self.queue = queue
        self.readTags = readTags
    }

    /// Every track, in the order that they were added.
    public func tracks() throws -> [Track] {
        try tracks(after: 0)
    }

    private func tracks(after id: Track.ID) throws -> [Track] {
        try database().rows("""
            SELECT track.id, name, tags_read_at IS NOT NULL, title, artist, album, album_artist, genre, year,
              track_number, disc_number, duration, format, kind, locator, path, opened_with, source_id, problem,
              composer, tags_read_at = 0
            FROM track JOIN source ON source.id = source_id WHERE track.id > ? ORDER BY track.id
            """, [.int(id)]) { row in
            let isFile = row.text(13) == MusicSource.Kind.file.rawValue
            let locator = (row.text(14) ?? "") as NSString
            let place = isFile ? locator : locator.appendingPathComponent(row.text(15) ?? "") as NSString
            // As it comes from Foundation, a string is many times slower to compare.
            var path = place.deletingLastPathComponent
            path.makeContiguousUTF8()
            return Track(
                id: row.int(0), name: row.text(1) ?? "",
                tags: row.int(2) == 0 ? nil : Tags(
                    title: row.text(3), artist: row.text(4), album: row.text(5), albumArtist: row.text(6),
                    composer: row.text(19), genre: row.text(7), year: row.optionalInt(8),
                    trackNumber: row.optionalInt(9), discNumber: row.optionalInt(10), duration: row.double(11),
                    format: row.text(12)),
                areTagsOld: row.int(20) == 1,
                problem: row.text(18).flatMap(TrackProblem.init),
                folder: Folder(
                    opened: row.int(16), path: path, source: isFile ? 0 : row.int(17)),
                source: row.int(17))
        }
    }

    /// Adds what the user opened, even if it is here already, and gives back the
    /// new tracks.
    @discardableResult
    public func add(_ sources: [MusicSource]) async throws -> [Track] {
        // A bookmark can be made only while there is access.
        let added = sources.map { Root(url: $0.url, access: FileAccess($0.url)) }
        var bookmarks: [Database.Value] = []
        var areLocal: [Bool] = []
        for source in sources {
            bookmarks.append(await bookmark(of: source.url))
            areLocal.append(await disk.isLocal(source.url))
        }
        let database = try database()
        let last = try database.rows("SELECT max(id) FROM track") { $0.int(0) }.first ?? 0
        var sourceIDs: [Int64] = []
        try database.transaction {
            for (source, (bookmark, isLocal)) in zip(sources, zip(bookmarks, areLocal)) {
                try database.run(
                    """
                    INSERT INTO source (kind, locator, bookmark, includes_subfolders, added_at, is_local)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    [
                        .text(source.kind.rawValue), .text(source.url.path(percentEncoded: false)),
                        bookmark, .int(source.includesSubfolders ? 1 : 0),
                        .int(Int64(Date.now.timeIntervalSince1970)), .int(isLocal ? 1 : 0),
                    ])
                let sourceID = database.lastInsertedID
                sourceIDs.append(sourceID)
                try database.run(
                    "UPDATE source SET opened_with = ? WHERE id = ?", [.int(sourceIDs[0]), .int(sourceID)])
                for (path, file) in zip(source.paths, source.files) {
                    try database.run(
                        "INSERT INTO track (source_id, path, name) VALUES (?, ?, ?)",
                        [.int(sourceID), .text(path), .text(file.lastPathComponent)])
                }
            }
        }
        for (id, root) in zip(sourceIDs, added) { roots[id] = root }
        return try tracks(after: last)
    }

    /// Takes tracks out of the library, and leaves their files alone. They stay
    /// out when their folder is checked. A source with no tracks left goes too.
    public func remove(_ ids: Set<Track.ID>) throws {
        let database = try database()
        try database.transaction {
            for id in ids {
                try database.run("""
                    INSERT INTO removed_track (source_id, path, size, modified_at)
                      SELECT source_id, path, size, modified_at FROM track WHERE id = ?
                    """, [.int(id)])
                try database.run("DELETE FROM track WHERE id = ?", [.int(id)])
            }
            try database.run("DELETE FROM source WHERE id NOT IN (SELECT source_id FROM track)")
        }
        let left = Set(try database.rows("SELECT id FROM source") { $0.int(0) })
        roots = roots.filter { left.contains($0.key) }
    }

    /// Where a track's file is now. The app can read it from then on. A file in
    /// the cloud is downloaded first.
    public func url(of id: Track.ID) async throws -> URL {
        let url = try await place(of: id)
        return try await queue.run(.playback) { [disk] in try await disk.download(url) }
    }

    /// Where a track's file is now, even if only its name is on this device.
    private func place(of id: Track.ID) async throws -> URL {
        let found = try database().rows("SELECT source_id, path FROM track WHERE id = ?", [.int(id)]) {
            (source: $0.int(0), path: $0.text(1) ?? "")
        }
        guard let track = found.first else { throw LibraryError.trackNotFound }
        let root: URL
        do {
            root = try await self.root(of: track.source)
        } catch is SourceGone {
            throw LibraryError.sourceNotFound
        }
        return track.path.isEmpty ? root : root.appending(path: track.path)
    }

    // MARK: Tags

    /// Reads the tags of these tracks, several at once, and saves them. It gives
    /// them back in batches, so that a list of them does not change too often.
    ///
    /// A file that is not on this device, because it is in the cloud or on a drive
    /// that is not connected, is left for another time.
    public nonisolated func readTags(of ids: [Track.ID]) -> AsyncStream<[Track.ID: Tags]> {
        AsyncStream { batches in
            let reading = Task {
                var batch: [Track.ID: FileTags] = [:]
                // With no ID, it is time for the next batch.
                await withTaskGroup(of: (id: Track.ID?, tags: FileTags?).self) { group in
                    func waitForBatch() {
                        group.addTask {
                            try? await Task.sleep(for: .milliseconds(500))
                            return (nil, nil)
                        }
                    }
                    var left = ids[...]
                    var unread = ids.count
                    guard unread > 0 else { return }
                    waitForBatch()
                    // The queue decides how many are read at once. This only keeps
                    // it from having to hold a whole library.
                    for id in left.prefix(queue.limit * 2) { group.addTask { (id, await self.tags(of: id)) } }
                    left = left.dropFirst(queue.limit * 2)
                    for await (id, tags) in group {
                        if let id {
                            if let tags { batch[id] = tags }
                            if let next = left.popFirst() { group.addTask { (next, await self.tags(of: next)) } }
                            unread -= 1
                            if unread == 0 { break }
                        } else {
                            if !batch.isEmpty {
                                await save(batch)
                                batches.yield(batch.mapValues(\.tags))
                                batch = [:]
                            }
                            waitForBatch()
                        }
                    }
                    group.cancelAll()
                }
                if !batch.isEmpty {
                    await save(batch)
                    batches.yield(batch.mapValues(\.tags))
                }
                batches.finish()
            }
            batches.onTermination = { _ in reading.cancel() }
        }
    }

    /// The tags of a file, and what the file was like just before they were read.
    private struct FileTags {
        var tags: Tags
        let stamp: FileStamp?
    }

    private func tags(of id: Track.ID) async -> FileTags? {
        guard let readTags, !Task.isCancelled, let url = try? await place(of: id), await disk.isDownloaded(url) else {
            return nil
        }
        let stamp = await disk.stamp(of: url)
        do {
            let start = ContinuousClock.now
            let tags = try await queue.run(.background) { try await readTags(url) }
            let took = ContinuousClock.now - start
            // For finding out what else is using a drive while a track plays from it.
            if took > .seconds(1) {
                log.notice("Reading the tags of \(url.lastPathComponent, privacy: .public) took \(took, privacy: .public), with the wait for its turn")
            }
            return FileTags(tags: tags, stamp: stamp)
        } catch {
            guard !Task.isCancelled, await disk.isDownloaded(url) else { return nil }
            log.error("Could not read the tags of \(url.path(percentEncoded: false), privacy: .public): \(error, privacy: .public)")
            // What was read from it before is better than nothing.
            let areOld = try? database().rows("SELECT tags_read_at = 0 FROM track WHERE id = ?", [.int(id)]) { $0.int(0) == 1 }
            return areOld?.first == true ? nil : FileTags(tags: Tags(), stamp: stamp)
        }
    }

    private func save(_ batch: [Track.ID: FileTags]) {
        func text(_ value: String?) -> Database.Value { value.map { .text($0) } ?? .null }
        func int(_ value: Int?) -> Database.Value { value.map { .int(Int64($0)) } ?? .null }
        do {
            let database = try database()
            try database.transaction {
                for (id, file) in batch {
                    let tags = file.tags
                    try database.run("""
                        UPDATE track SET title = ?, artist = ?, album = ?, album_artist = ?, composer = ?, genre = ?, year = ?,
                          track_number = ?, disc_number = ?, duration = ?, format = ?, tags_read_at = ?,
                          size = coalesce(?, size), modified_at = coalesce(?, modified_at) WHERE id = ?
                        """, [
                            text(tags.title), text(tags.artist), text(tags.album), text(tags.albumArtist),
                            text(tags.composer), text(tags.genre), int(tags.year), int(tags.trackNumber), int(tags.discNumber),
                            tags.duration.map { .double($0) } ?? .null, text(tags.format),
                            .int(Int64(Date.now.timeIntervalSince1970)), int(file.stamp?.size),
                            file.stamp.map { .double($0.modified) } ?? .null, .int(id),
                        ])
                }
            }
        } catch {
            // They are read again at the next launch.
            log.error("Could not save tags: \(error, privacy: .public)")
        }
    }

    /// Has the system connect the drive that a source is on, if it is not
    /// connected. The system may show a window of its own, and this waits for it.
    func mount(_ id: Int64) async throws {
        _ = try await root(of: id, mounting: true)
    }

    /// Where a source is now.
    /// - Parameter mounting: True to have the system connect its drive, if that is
    ///   not connected.
    func root(of id: Int64, mounting: Bool = false) async throws -> URL {
        if let root = roots[id], await disk.canRead(root.url) { return root.url }
        let database = try database()
        let found = try database.rows("SELECT locator, bookmark, is_local FROM source WHERE id = ?", [.int(id)]) {
            (path: $0.text(0) ?? "", bookmark: $0.data(1), isLocal: $0.optionalInt(2).map { $0 != 0 })
        }
        guard let source = found.first else { throw LibraryError.sourceNotFound }
        guard let bookmark = source.bookmark else { return URL(filePath: source.path) }

        let (url, isStale): (URL, Bool)
        do {
            (url, isStale) = try await disk.resolve(bookmark, mounting: mounting)
        } catch {
            log.error("Could not find \(source.path, privacy: .public): \(error, privacy: .public)")
            let isGone = [.fileNoSuchFile, .fileReadNoSuchFile].contains((error as? CocoaError)?.code)
            if isGone, await disk.isConnected(URL(filePath: source.path)) { throw SourceGone() }
            if mounting { throw CouldNotMount(reason: reason(for: error)) }
            throw LibraryError.sourceNotFound
        }
        let root = Root(url: url, access: FileAccess(url))
        guard await disk.canRead(url) else { throw LibraryError.sourceNotFound }
        roots[id] = root
        let path = url.path(percentEncoded: false)
        // While its drive is here to be asked.
        let isLocal = await disk.isLocal(url)
        if isStale || path != source.path || isLocal != source.isLocal {
            let bookmark = isStale ? await self.bookmark(of: url) : .blob(bookmark)
            try database.run(
                "UPDATE source SET locator = ?, bookmark = ?, is_local = ? WHERE id = ?",
                [.text(path), bookmark, .int(isLocal ? 1 : 0), .int(id)])
        }
        return url
    }

    /// The drive that a source was last seen on, if that is not connected now.
    func absentDrive(of id: Int64) async throws -> AbsentDrive? {
        let found = try database().rows("SELECT locator, is_local FROM source WHERE id = ?", [.int(id)]) {
            (path: $0.text(0) ?? "", isLocal: $0.optionalInt(1).map { $0 != 0 })
        }
        guard let source = found.first else { return nil }
        let url = URL(filePath: source.path)
        guard await !disk.isConnected(url) else { return nil }
        let parts = url.pathComponents
        // A drive is the folder in `/Volumes` that its path starts with.
        return AbsentDrive(name: parts.count > 2 ? parts[2] : url.lastPathComponent, isOnNetwork: source.isLocal == false)
    }

    /// What is wrong with a track that could not be opened or played, or nil if
    /// its source has to be checked to tell.
    /// - Parameter url: Its file, if the engine was given it.
    func problem(with id: Track.ID, at url: URL?) async -> TrackProblem? {
        guard let file = if let url { url } else { try? await place(of: id) }, await disk.canRead(file) else {
            return nil
        }
        guard await disk.isDownloaded(file) else { return .unavailable }
        // Without having been tried, it cannot be called unplayable.
        return url == nil ? nil : .unplayable
    }

    private func bookmark(of url: URL) async -> Database.Value {
        do {
            return .blob(try await disk.bookmark(for: url))
        } catch {
            log.error("Could not make a bookmark for \(url.path(percentEncoded: false), privacy: .public): \(error, privacy: .public)")
            return .null
        }
    }

    func database() throws -> Database {
        if let openDatabase { return openDatabase }
        if let file {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let database = try Database(path: file?.path(percentEncoded: false) ?? ":memory:")
        try database.migrate(libraryMigrations)
        openDatabase = database
        return database
    }
}

public enum LibraryError: LocalizedError {
    case sourceNotFound
    case trackNotFound

    public var errorDescription: String? {
        switch self {
        case .sourceNotFound: "It was moved or deleted, or the drive that it is on is not connected."
        case .trackNotFound: "It is no longer in the library."
        }
    }
}
