//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import os

private let log = Logger(subsystem: "com.sydpolk.MyMusicLibrary", category: "library")

/// Bringing the library up to date with the files in its sources.
extension Library {
    /// What came of checking a source.
    struct Check {
        /// Whether any track is different now, or new.
        var isChanged = false
        /// Whether the source was there to be looked at.
        var isReachable = false
        /// The tracks that are new, or whose files have changed, so that their
        /// tags have to be read.
        var toRead: [Track.ID] = []
    }

    private struct Known {
        let id: Track.ID
        let path: String
        let name: String
        let stamp: FileStamp?
        let problem: TrackProblem?
        /// True if its tags have not been read, or not by this version of the app.
        let needsTags: Bool
    }

    /// Every source, or only those that are on a local drive, or only the others.
    func sources(local: Bool? = nil) async throws -> [Int64] {
        let all = try database().rows("SELECT id, locator FROM source ORDER BY id") {
            (id: $0.int(0), url: URL(filePath: $0.text(1) ?? ""))
        }
        guard let local else { return all.map(\.id) }
        var ids: [Int64] = []
        for source in all where await disk.isLocal(source.url) == local { ids.append(source.id) }
        return ids
    }

    func source(of id: Track.ID) throws -> Int64? {
        try database().rows("SELECT source_id FROM track WHERE id = ?", [.int(id)]) { $0.int(0) }.first
    }

    /// Notes what is wrong with a track, or that nothing is.
    func mark(_ id: Track.ID, _ problem: TrackProblem?) throws {
        try database().run("UPDATE track SET problem = ? WHERE id = ?", [text(problem), .int(id)])
    }

    /// Looks at the files that a source has now, and changes its tracks to match.
    /// If the source cannot be reached, its tracks are unavailable.
    func check(_ id: Int64) async throws -> Check {
        let found = try database().rows("SELECT kind, includes_subfolders FROM source WHERE id = ?", [.int(id)]) {
            (isFile: $0.text(0) == MusicSource.Kind.file.rawValue, includesSubfolders: $0.int(1) != 0)
        }
        guard let source = found.first else { return Check() }
        var contents = FolderContents()
        var name: String?
        var isReachable = false
        do {
            let root = try await root(of: id)
            if source.isFile {
                name = root.lastPathComponent
                contents.files = await disk.stamp(of: root).map { [MusicFile(path: "", stamp: $0)] } ?? []
            } else if let now = await disk.contents(of: root, includingSubfolders: source.includesSubfolders) {
                contents = now
            } else if await disk.stamp(of: root) != nil {
                // It is there, and cannot be read.
                return try makeUnavailable(id)
            }
            if contents.files.isEmpty, await !disk.isConnected(root) { return try makeUnavailable(id) }
            isReachable = true
        } catch is SourceGone {
            // All of its files are gone with it.
        } catch LibraryError.sourceNotFound {
            return try makeUnavailable(id)
        }
        var check = try update(id, to: contents, name: name)
        check.isReachable = isReachable
        return check
    }

    /// Marks the tracks of a source that cannot be reached, but for those that had
    /// something else wrong with them.
    private func makeUnavailable(_ source: Int64) throws -> Check {
        let isAny = try !database().rows(
            "SELECT 1 FROM track WHERE source_id = ? AND problem IS NULL LIMIT 1", [.int(source)]
        ) { $0.int(0) }.isEmpty
        guard isAny else { return Check() }
        try database().run(
            "UPDATE track SET problem = ? WHERE source_id = ? AND problem IS NULL",
            [text(.unavailable), .int(source)])
        return Check(isChanged: true)
    }

    /// - Parameter name: The name of the file, if the source is one.
    private func update(_ source: Int64, to contents: FolderContents, name: String?) throws -> Check {
        let database = try database()
        let tracks = try database.rows(
            """
            SELECT id, path, name, size, modified_at, problem, tags_read_at IS NULL OR tags_read_at = 0
            FROM track WHERE source_id = ?
            """, [.int(source)]
        ) {
            Known(
                id: $0.int(0), path: $0.text(1) ?? "", name: $0.text(2) ?? "",
                stamp: FileStamp(size: $0.optionalInt(3), modified: $0.double(4)),
                problem: $0.text(5).flatMap(TrackProblem.init), needsTags: $0.int(6) != 0)
        }
        var check = Check()
        var files = Dictionary(contents.files.map { ($0.path, $0) }) { one, _ in one }
        // What to do to the database, if anything.
        var changes: [(sql: String, values: [Database.Value])] = []

        /// The track's file is this one, wherever it was before.
        func keep(_ track: Known, _ file: MusicFile) {
            files[file.path] = nil
            let newName = name ?? file.name
            let problem = track.problem == .unplayable ? track.problem : nil
            let isDifferent = track.path != file.path || track.name != newName || track.problem != problem
            if isDifferent { check.isChanged = true }
            // Its file can be reached again, and its tags could not be read without it.
            if track.problem != nil, problem == nil, track.needsTags { check.toRead.append(track.id) }
            guard isDifferent || track.stamp != file.stamp else { return }
            changes.append((
                "UPDATE track SET path = ?, name = ?, size = ?, modified_at = ?, problem = ? WHERE id = ?",
                [
                    .text(file.path), .text(newName), .int(Int64(file.stamp.size)), .double(file.stamp.modified),
                    text(problem), .int(track.id),
                ]))
        }

        // Most files are where they were, and as they were.
        var left: [Known] = []
        for track in tracks {
            if let file = files[track.path], track.stamp == nil || track.stamp == file.stamp {
                keep(track, file)
            } else {
                left.append(track)
            }
        }

        // One that moved is as it was, somewhere else. If several files could be
        // the one, it is the one with the same name, and otherwise there is no
        // telling.
        let alike = Dictionary(grouping: left.filter { $0.stamp != nil }, by: \.stamp)
        var places = left.isEmpty ? [:] : Dictionary(grouping: files.values, by: \.stamp)
        var unfound: [Known] = []
        for track in left {
            guard let stamp = track.stamp, let candidates = places[stamp], !candidates.isEmpty else {
                unfound.append(track)
                continue
            }
            let sameName = candidates.filter { $0.name == track.name }
            let file: MusicFile
            if candidates.count == 1, alike[stamp]?.count == 1 {
                file = candidates[0]
            } else if sameName.count == 1 {
                file = sameName[0]
            } else {
                unfound.append(track)
                continue
            }
            places[stamp]?.removeAll { $0.path == file.path }
            keep(track, file)
        }

        for track in unfound {
            if files[track.path] != nil {
                // Its file has changed. What it is like now is saved with its tags,
                // so that if they cannot be read yet, this is found again.
                files[track.path] = nil
                check.toRead.append(track.id)
                if track.problem != nil {
                    check.isChanged = true
                    changes.append(("UPDATE track SET problem = NULL WHERE id = ?", [.int(track.id)]))
                }
            } else {
                // Nothing new is known of one in a folder that cannot be read.
                let isUnreadable = contents.isUnreadable(track.path)
                let problem: TrackProblem = isUnreadable ? track.problem ?? .unavailable : .missing
                guard track.problem != problem else { continue }
                check.isChanged = true
                changes.append(("UPDATE track SET problem = ? WHERE id = ?", [text(problem), .int(track.id)]))
            }
        }

        // The rest are new, but for those that the user removed.
        if !files.isEmpty {
            let removed = try database.rows(
                "SELECT path, size, modified_at FROM removed_track WHERE source_id = ?", [.int(source)]
            ) { (path: $0.text(0) ?? "", stamp: FileStamp(size: $0.optionalInt(1), modified: $0.double(2))) }
            let (paths, stamps) = (Set(removed.map(\.path)), Set(removed.compactMap(\.stamp)))
            for file in contents.files where files[file.path] != nil {
                guard !paths.contains(file.path), !stamps.contains(file.stamp) else { continue }
                changes.append((
                    "INSERT INTO track (source_id, path, name, size, modified_at) VALUES (?, ?, ?, ?, ?)",
                    [
                        .int(source), .text(file.path), .text(file.name), .int(Int64(file.stamp.size)),
                        .double(file.stamp.modified),
                    ]))
                check.isChanged = true
            }
        }

        guard !changes.isEmpty else { return check }
        let last = try database.rows("SELECT max(id) FROM track") { $0.int(0) }.first ?? 0
        try database.transaction {
            for change in changes { try database.run(change.sql, change.values) }
        }
        check.toRead += try database.rows("SELECT id FROM track WHERE id > ? ORDER BY id", [.int(last)]) { $0.int(0) }
        if check.isChanged { log.notice("Brought source \(source) up to date, with \(changes.count) changes") }
        return check
    }

    private func text(_ problem: TrackProblem?) -> Database.Value { problem.map { .text($0.rawValue) } ?? .null }
}
