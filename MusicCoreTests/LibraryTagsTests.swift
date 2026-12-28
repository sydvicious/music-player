//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Testing

@testable import MusicCore

/// The library with tags that a test makes up, and the list that shows them.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LibraryTagsTests {
    /// Gives each file the tags that a test chose, by its name.
    private actor FakeTags {
        struct NotMusic: Error {}
        private var tags: [String: Tags] = [:]
        private(set) var reads: [String] = []
        /// The name of a file that is not read until `answer`.
        private var slow: String?
        private var waiting: CheckedContinuation<Void, Never>?

        func slowDown(_ name: String) { slow = name }
        func answer() {
            slow = nil
            waiting?.resume()
            waiting = nil
        }

        func set(_ tags: [String: Tags]) { self.tags = tags }
        func read(_ url: URL) async throws -> Tags {
            reads.append(url.lastPathComponent)
            if url.lastPathComponent == slow { await withCheckedContinuation { waiting = $0 } }
            guard let tags = tags[url.lastPathComponent] else { throw NotMusic() }
            return tags
        }
    }

    private let folder: TemporaryFolder
    private let fake = FakeTags()
    private let disk = FakeDisk()
    private let engine = FakeEngine()
    private var file: URL { folder["Library.sqlite"] }

    init() throws { folder = try TemporaryFolder() }

    private func library(_ file: URL? = nil) -> Library {
        Library(file: file, disk: disk) { [fake] in try await fake.read($0) }
    }

    private func list(_ library: Library) -> PlaybackList {
        PlaybackList(player: Player(engine: engine), library: library)
    }

    private func album(_ name: String = "Album", _ paths: String...) -> MusicSource {
        MusicSource(
            url: URL(filePath: "/Volumes/Local/\(name)", directoryHint: .isDirectory), kind: .folder,
            includesSubfolders: true, paths: paths)
    }

    private func readAll(_ library: Library) async throws {
        for await _ in library.readTags(of: try await library.tracks().map(\.id)) {}
    }

    // MARK: Saving

    private let full = Tags(
        title: "Café", artist: "A", album: "B", albumArtist: "C", composer: "E", genre: "D", year: 1973, trackNumber: 3,
        discNumber: 2, duration: 61.25, format: "MP3")

    @Test func remembersTags() async throws {
        await fake.set(["1.mp3": full, "2.mp3": Tags(format: "FLAC")])
        let library = library(file)
        #expect(try await library.add([album("Album", "1.mp3", "2.mp3")]).map(\.tags) == [nil, nil])
        try await readAll(library)
        #expect(try await library.tracks().map(\.tags) == [full, Tags(format: "FLAC")])
        #expect(try await self.library(file).tracks() == library.tracks())
    }

    @Test func showsTheFileNameUntilThereIsATitle() async throws {
        await fake.set(["1.mp3": full, "2.mp3": Tags()])
        let library = library()
        try await library.add([album("Album", "1.mp3", "2.mp3")])
        #expect(try await library.tracks().map(\.title) == ["1.mp3", "2.mp3"])
        try await readAll(library)
        #expect(try await library.tracks().map(\.title) == ["Café", "2.mp3"])
    }

    /// It is not tried again at every launch.
    @Test func remembersThatAFileHasNoTagsThatCanBeRead() async throws {
        let library = library()
        try await library.add([album("Album", "Damaged.mp3")])
        try await readAll(library)
        #expect(try await library.tracks().map(\.tags) == [Tags()])
    }

    @Test func triesAgainWhenTheDriveIsBack() async throws {
        await fake.set(["1.mp3": full])
        let library = library()
        try await library.add([album("Album", "1.mp3")])
        disk.disconnected = ["Local"]
        try await readAll(library)
        #expect(try await library.tracks().map(\.tags) == [nil])
        disk.disconnected = []
        try await readAll(library)
        #expect(try await library.tracks().map(\.tags) == [full])
    }

    @Test func keepsTheTracksOfALibraryFromBeforeTags() async throws {
        let database = try Database(path: file.path(percentEncoded: false))
        try database.migrate([libraryMigrations[0]])
        try database.execute("""
            INSERT INTO source (kind, locator, includes_subfolders, added_at)
              VALUES ('file', '/M/2.mp3', 0, 7), ('file', '/M/1.mp3', 0, 7), ('file', '/M/0.mp3', 0, 8);
            INSERT INTO track (source_id, path, name) VALUES (1, '', '2.mp3'), (2, '', '1.mp3'), (3, '', '0.mp3');
            """)
        let tracks = try await library(file).tracks()
        #expect(tracks.map(\.name) == ["2.mp3", "1.mp3", "0.mp3"])
        #expect(tracks.allSatisfy { $0.tags == nil })
        // The first two were opened together, and the last one later.
        #expect(tracks.inFolderOrder().map(\.name) == ["1.mp3", "2.mp3", "0.mp3"])
    }

    /// It has the tags that were read before composers were, and shows them until
    /// they have been read again. That is done once.
    @Test func readsTheTagsOfALibraryFromBeforeComposersOnceMore() async throws {
        let database = try Database(path: file.path(percentEncoded: false))
        try database.migrate(Array(libraryMigrations.prefix(4)))
        try database.execute("""
            INSERT INTO source (kind, locator, includes_subfolders, added_at, opened_with)
              VALUES ('folder', '/Volumes/Local/Album', 1, 7, 1);
            INSERT INTO track (source_id, path, name, title, tags_read_at)
              VALUES (1, '1.mp3', '1.mp3', 'One', 5), (1, '2.mp3', '2.mp3', 'Damaged since', 5);
            """)
        await fake.set(["1.mp3": Tags(title: "One", composer: "Clara")])
        let library = library(file)
        #expect(try await library.tracks().map(\.title) == ["One", "Damaged since"])
        let list = list(library)
        await list.load()
        await until { list.tracks.first.flatMap(list.tags(of:))?.composer == "Clara" }
        while await fake.reads.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(list.tracks.map(\.title) == ["One", "Damaged since"])

        let tracks = try await self.library(file).tracks()
        #expect(tracks.map(\.title) == ["One", "Damaged since"])
        #expect(tracks.map(\.areTagsOld) == [false, true])
    }

    // MARK: Files in the cloud

    @Test func waitsForAFileInTheCloudToBePlayed() async throws {
        await fake.set(["1.mp3": Tags(title: "One"), "2.mp3": Tags(title: "Two"), "3.mp3": Tags(title: "Three")])
        disk.inCloud = ["2.mp3", "3.mp3"]
        let list = list(library())
        await list.add([album("Album", "1.mp3", "2.mp3", "3.mp3")])
        // The next track is downloaded while the first is playing.
        await until { disk.isWaiting }
        #expect(list.tracks.map(\.title) == ["One", "2.mp3", "3.mp3"])
        #expect(await fake.reads == ["1.mp3"])
        disk.answer()
        await until { list.tracks.map(\.title) == ["One", "Two", "3.mp3"] }
        #expect(await fake.reads == ["1.mp3", "2.mp3"])
    }

    // MARK: The order of the list

    private func numbered(_ track: Int, disc: Int? = nil) -> Tags { Tags(trackNumber: track, discNumber: disc) }

    @Test func listsByFolderThenDiscThenTrackThenName() async throws {
        await fake.set([
            "a.mp3": numbered(2, disc: 1), "b.mp3": numbered(1, disc: 2), "c.mp3": numbered(1), "e.mp3": Tags(),
            "d.mp3": Tags(), "x.mp3": numbered(2), "y.mp3": numbered(1),
        ])
        let library = library()
        try await library.add([album("Album", "a.mp3", "b.mp3", "c.mp3", "d.mp3", "e.mp3", "More/x.mp3", "More/y.mp3")])
        #expect(try await library.tracks().inFolderOrder().map(\.name)
            == ["a.mp3", "b.mp3", "c.mp3", "d.mp3", "e.mp3", "x.mp3", "y.mp3"])
        try await readAll(library)
        #expect(try await library.tracks().inFolderOrder().map(\.name)
            == ["c.mp3", "a.mp3", "d.mp3", "e.mp3", "b.mp3", "y.mp3", "x.mp3"])
    }

    @Test func keepsWhatWasOpenedLaterAfterWhatWasOpenedBefore() async throws {
        let list = list(library())
        await list.add([album("Album", "2.mp3"), album("Album", "3.mp3")])
        await list.add([album("Album", "1.mp3")])
        await list.add([MusicSource(file: URL(filePath: "/Volumes/Local/B.mp3"))])
        await list.add([MusicSource(file: URL(filePath: "/Volumes/Local/A.mp3"))])
        #expect(list.tracks.map(\.name) == ["2.mp3", "3.mp3", "1.mp3", "B.mp3", "A.mp3"])
    }

    @Test func playsTheFirstTrackOfAnAlbumAndNotItsFirstFile() async throws {
        await fake.set(["Alpha.mp3": numbered(2), "Beta.mp3": numbered(1)])
        let list = list(library())
        await list.add([album("Album", "Alpha.mp3", "Beta.mp3")])
        #expect(engine.openFile == "Beta.mp3")
        #expect(engine.opens == 1)
        await until { engine.next?.lastPathComponent == "Alpha.mp3" }
    }

    @Test func readsTagsThatAreMissingWhenItLaunches() async throws {
        let library = library()
        try await library.add([album("Album", "1.mp3")])
        await fake.set(["1.mp3": Tags(title: "One")])
        let list = list(library)
        await list.load()
        await until { list.tracks.map(\.title) == ["One"] }
        #expect(engine.opens == 0)
    }

    // MARK: While tags are being read

    /// One slow file does not hold up the tags of the rest. They are shown at
    /// once, and the list is sorted again only when all of them are there.
    @Test func showsTagsWhileOthersAreStillBeingRead() async throws {
        await fake.set([
            "1.mp3": Tags(title: "Cherry"), "2.mp3": Tags(title: "Banana"), "3.mp3": Tags(title: "Apple"),
        ])
        await fake.slowDown("2.mp3")
        let library = library()
        try await library.add([album("Album", "1.mp3", "2.mp3", "3.mp3")])
        let list = list(library)
        list.sorting = TrackComparator(.title)
        await list.load()
        await until { list.tracks.map { list.tags(of: $0)?.title } == ["Cherry", nil, "Apple"] }
        #expect(list.tracks.map(\.name) == ["1.mp3", "2.mp3", "3.mp3"])
        await fake.answer()
        await until { list.tracks.map(\.title) == ["Apple", "Banana", "Cherry"] }
        #expect(list.tracks.map { list.tags(of: $0)?.title } == ["Apple", "Banana", "Cherry"])
    }

    /// If it is sorted in the meantime, it goes by what is known by then.
    @Test func sortsByTheTagsReadSoFar() async throws {
        await fake.set(["1.mp3": Tags(title: "Cherry"), "2.mp3": Tags(), "3.mp3": Tags(title: "Apple")])
        await fake.slowDown("2.mp3")
        let library = library()
        try await library.add([album("Album", "1.mp3", "2.mp3", "3.mp3")])
        let list = list(library)
        await list.load()
        await until { list.tracks.map { list.tags(of: $0)?.title } == ["Cherry", nil, "Apple"] }
        list.sorting = TrackComparator(.title)
        #expect(list.tracks.map(\.title) == ["2.mp3", "Apple", "Cherry"])
        await fake.answer()
        await until { list.tracks.allSatisfy { $0.tags != nil } }
    }

    // MARK: Sorting

    /// A table takes seconds to move tens of thousands of rows.
    @Test func startsAfreshWhenALargeListIsSorted() async throws {
        func order(after change: (PlaybackList) -> Void, count: Int) async throws -> Bool {
            let library = Library(file: nil, disk: disk, readTags: nil)
            let source = MusicSource(
                url: URL(filePath: "/Volumes/Local/Many"), kind: .folder, includesSubfolders: true,
                paths: (0..<count).map { "\($0).mp3" })
            try await library.add([source])
            let list = list(library)
            await list.load()
            let before = list.arrangement
            change(list)
            return list.arrangement != before
        }
        #expect(try await order(after: { $0.sorting = TrackComparator(.title) }, count: 3_000))
        #expect(try await !order(after: { $0.sorting = TrackComparator(.title) }, count: 100))
        #expect(try await !order(after: { $0.sorting = nil }, count: 3_000))
    }

    @Test func playsInTheOrderThatIsShown() async throws {
        await fake.set([
            "1.mp3": Tags(title: "Banana"), "2.mp3": Tags(title: "cherry"), "3.mp3": Tags(title: "Apple"),
        ])
        let list = list(library())
        await list.add([album("Album", "1.mp3", "2.mp3", "3.mp3")])
        #expect(list.sorting == nil)
        await until { engine.next?.lastPathComponent == "2.mp3" }
        list.sorting = TrackComparator(.title, order: .reverse)
        #expect(list.tracks.map(\.title) == ["cherry", "Banana", "Apple"])
        await until { engine.next?.lastPathComponent == "3.mp3" }
        engine.reachEnd()
        await until { engine.openFile == "3.mp3" && list.currentID == list.tracks[2].id }
        list.sorting = nil
        #expect(list.tracks.map(\.title) == ["Banana", "cherry", "Apple"])
    }

    @Test func sortsByEveryColumn() async throws {
        let low = Tags(
            title: "Song 2", artist: "a", album: "a", albumArtist: "a", genre: "a", year: 1, trackNumber: 1,
            duration: 1, format: "a")
        let high = Tags(
            title: "Song 10", artist: "B", album: "B", albumArtist: "B", genre: "B", year: 2, trackNumber: 2,
            duration: 2, format: "B")
        await fake.set(["high.mp3": high, "low.mp3": low, "same.mp3": low, "~blank.mp3": Tags()])
        let library = library()
        try await library.add([
            album("1", "high.mp3"), album("2", "~blank.mp3"), album("3", "low.mp3"), album("4", "same.mp3"),
        ])
        try await readAll(library)
        let tracks = try await library.tracks()
        for column in TrackColumn.allCases {
            // Ties stay in folder order, and blanks come last either way. There is
            // always a title, if only the name of the file.
            let up = tracks.sorted(by: TrackComparator(column)).map(\.name)
            let down = tracks.sorted(by: TrackComparator(column, order: .reverse)).map(\.name)
            if column == .title {
                #expect(up.filter { $0 != "~blank.mp3" } == ["low.mp3", "same.mp3", "high.mp3"])
            } else {
                #expect(up == ["low.mp3", "same.mp3", "high.mp3", "~blank.mp3"], "\(column)")
                #expect(down == ["high.mp3", "low.mp3", "same.mp3", "~blank.mp3"], "\(column)")
            }
        }
    }
}
