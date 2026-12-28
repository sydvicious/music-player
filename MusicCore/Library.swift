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
        public let name: String
    }

    /// Where a source is now, and the permission to read it.
    private struct Root {
        let url: URL
        let access: FileAccess
    }

    private let file: URL?
    private let disk: any Disk
    private var openDatabase: Database?
    private var roots: [Int64: Root] = [:]

    /// - Parameter file: The database, which is made if it is not there. If this
    ///   is nil, the library is only in memory.
    public init(file: URL?, disk: any Disk = SystemDisk()) {
        self.file = file
        self.disk = disk
    }

    /// Every track, in the order that they were added.
    public func tracks() throws -> [Track] {
        try database().rows("SELECT id, name FROM track ORDER BY id") {
            Track(id: $0.int(0), name: $0.text(1) ?? "")
        }
    }

    /// Adds what the user opened, even if it is here already, and gives back the
    /// new tracks.
    @discardableResult
    public func add(_ sources: [MusicSource]) async throws -> [Track] {
        // A bookmark can be made only while there is access.
        let added = sources.map { Root(url: $0.url, access: FileAccess($0.url)) }
        var bookmarks: [Database.Value] = []
        for source in sources { bookmarks.append(await bookmark(of: source.url)) }
        let database = try database()
        var sourceIDs: [Int64] = []
        let tracks = try database.transaction {
            try zip(sources, bookmarks).flatMap { source, bookmark in
                try database.run(
                    "INSERT INTO source (kind, locator, bookmark, includes_subfolders, added_at) VALUES (?, ?, ?, ?, ?)",
                    [
                        .text(source.kind.rawValue), .text(source.url.path(percentEncoded: false)),
                        bookmark, .int(source.includesSubfolders ? 1 : 0),
                        .int(Int64(Date.now.timeIntervalSince1970)),
                    ])
                let sourceID = database.lastInsertedID
                sourceIDs.append(sourceID)
                return try zip(source.paths, source.files).map { path, file in
                    let name = file.lastPathComponent
                    try database.run(
                        "INSERT INTO track (source_id, path, name) VALUES (?, ?, ?)",
                        [.int(sourceID), .text(path), .text(name)])
                    return Track(id: database.lastInsertedID, name: name)
                }
            }
        }
        for (id, root) in zip(sourceIDs, added) { roots[id] = root }
        return tracks
    }

    /// Takes tracks out of the library, and leaves their files alone. A source
    /// with no tracks left goes too.
    public func remove(_ ids: Set<Track.ID>) throws {
        let database = try database()
        try database.transaction {
            for id in ids { try database.run("DELETE FROM track WHERE id = ?", [.int(id)]) }
            try database.run("DELETE FROM source WHERE id NOT IN (SELECT source_id FROM track)")
        }
        let left = Set(try database.rows("SELECT id FROM source") { $0.int(0) })
        roots = roots.filter { left.contains($0.key) }
    }

    /// Where a track's file is now. The app can read it from then on. A file in
    /// the cloud is downloaded first.
    public func url(of id: Track.ID) async throws -> URL {
        let found = try database().rows("SELECT source_id, path FROM track WHERE id = ?", [.int(id)]) {
            (source: $0.int(0), path: $0.text(1) ?? "")
        }
        guard let track = found.first else { throw LibraryError.trackNotFound }
        let root = try await root(of: track.source)
        return try await disk.download(track.path.isEmpty ? root : root.appending(path: track.path))
    }

    private func root(of id: Int64) async throws -> URL {
        if let root = roots[id], await disk.canRead(root.url) { return root.url }
        let database = try database()
        let found = try database.rows("SELECT locator, bookmark FROM source WHERE id = ?", [.int(id)]) {
            (path: $0.text(0) ?? "", bookmark: $0.data(1))
        }
        guard let source = found.first else { throw LibraryError.sourceNotFound }
        guard let bookmark = source.bookmark else { return URL(filePath: source.path) }

        let (url, isStale): (URL, Bool)
        do {
            (url, isStale) = try await disk.resolve(bookmark)
        } catch {
            log.error("Could not find \(source.path, privacy: .public): \(error, privacy: .public)")
            throw LibraryError.sourceNotFound
        }
        let root = Root(url: url, access: FileAccess(url))
        guard await disk.canRead(url) else { throw LibraryError.sourceNotFound }
        roots[id] = root
        let path = url.path(percentEncoded: false)
        if isStale || path != source.path {
            let bookmark = isStale ? await self.bookmark(of: url) : .blob(bookmark)
            try database.run(
                "UPDATE source SET locator = ?, bookmark = ? WHERE id = ?", [.text(path), bookmark, .int(id)])
        }
        return url
    }

    /// Whether a file is there. One that is not may be on a drive that is only
    /// disconnected.
    func canRead(_ url: URL) async -> Bool { await disk.canRead(url) }

    private func bookmark(of url: URL) async -> Database.Value {
        do {
            return .blob(try await disk.bookmark(for: url))
        } catch {
            log.error("Could not make a bookmark for \(url.path(percentEncoded: false), privacy: .public): \(error, privacy: .public)")
            return .null
        }
    }

    private func database() throws -> Database {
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
