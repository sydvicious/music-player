//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

// Built with the code in MusicCore by measure-library.sh, which says what it is
// for.

import Foundation

@main
struct MeasureLibrary {
    static func main() async throws {
        // Show each line as it comes, even in a pipe.
        setvbuf(stdout, nil, _IOLBF, 0)
        let folder = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
        let limits = CommandLine.arguments.dropFirst(2).compactMap { Int($0) }

        var start = ContinuousClock.now
        let found = await findMusic(in: [folder], includingSubfolders: true)
        let count = found.reduce(0) { $0 + $1.paths.count }
        print("Found \(count) music files in \(seconds(since: start)).")
        guard count > 0 else { return }

        print("\nReading tags. The first pass may be slower, since nothing is in memory yet.")
        var tracks: [Library.Track] = []
        for limit in limits {
            let library = Library(file: nil, queue: TaskQueue(limit: limit))
            let ids = try await library.add(found).map(\.id)
            start = .now
            for await _ in library.readTags(of: ids) {}
            let time = ContinuousClock.now - start
            print("  \(limit) at once: \(seconds(time)), \(Int(Double(count) / (time / .seconds(1)))) files a second")
            tracks = try await library.tracks()
        }

        print("\nSorting:")
        start = .now
        _ = tracks.inFolderOrder()
        print("  by folder: \(seconds(since: start))")
        for column in TrackColumn.allCases {
            start = .now
            _ = tracks.sorted(by: TrackComparator(column))
            print("  by \(column.rawValue): \(seconds(since: start))")
        }

        print("\nTracks with each tag:")
        func show(_ name: String, _ has: (Tags) -> Bool) {
            print("  \(name): \(tracks.count { $0.tags.map(has) ?? false })")
        }
        show("title") { $0.title != nil }
        show("artist") { $0.artist != nil }
        show("album") { $0.album != nil }
        show("album artist") { $0.albumArtist != nil }
        show("composer") { $0.composer != nil }
        show("genre") { $0.genre != nil }
        show("year") { $0.year != nil }
        show("track number") { $0.trackNumber != nil }
        show("disc number") { $0.discNumber != nil }
        show("time") { $0.duration != nil }

        print("\nFormats:")
        let formats = Dictionary(grouping: tracks.compactMap(\.tags?.format)) { $0 }
        for (format, files) in formats.sorted(by: { $0.value.count > $1.value.count }) {
            print("  \(format): \(files.count)")
        }
        print("\nNot read, because they are in the cloud or cannot be reached: \(tracks.count { $0.tags == nil })")
        print("Could not be read: \(tracks.count { $0.tags == Tags() })")
    }

    private static func seconds(since start: ContinuousClock.Instant) -> String { seconds(ContinuousClock.now - start) }
    private static func seconds(_ time: Duration) -> String { String(format: "%.3f seconds", time / .seconds(1)) }
}
