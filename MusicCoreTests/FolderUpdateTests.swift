//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Testing

@testable import MusicCore

/// What the library does when the files in its folders change. The files are
/// real, and each has its title for its contents.
@Suite(.timeLimit(.minutes(1)))
struct FolderUpdateTests {
    private let folder: TemporaryFolder
    private let library: Library
    private var file: URL { folder["Library.sqlite"] }

    init() throws {
        folder = try TemporaryFolder()
        library = Library(file: folder["Library.sqlite"], readTags: Self.readTitle)
        for name in ["One", "Two", "Three"] { try write(name, to: "Album/\(name).mp3") }
    }

    private static let readTitle: Library.TagReader = {
        Tags(title: String(decoding: try Data(contentsOf: $0), as: UTF8.self))
    }

    private func write(_ title: String, to path: String) throws {
        try folder.make(path)
        try Data(title.utf8).write(to: folder[path])
    }

    private func move(_ path: String, to newPath: String) throws {
        try? FileManager.default.createDirectory(
            at: folder[newPath].deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: folder[path], to: folder[newPath])
    }

    private func delete(_ path: String) throws { try FileManager.default.removeItem(at: folder[path]) }

    private func open(_ path: String, subfolders: Bool = true) async throws {
        try await library.add(await findMusic(in: [folder[path]], includingSubfolders: subfolders))
        try await readTags(library)
    }

    private func readTags(_ library: Library) async throws {
        for await _ in library.readTags(of: try await library.tracks().map(\.id)) {}
    }

    /// Checks every source, and reads the tags that it says to. Gives back
    /// whether anything changed.
    @discardableResult
    private func check(_ library: Library? = nil) async throws -> Bool {
        let library = library ?? self.library
        var isChanged = false
        for source in try await library.sources() {
            let check = try await library.check(source)
            isChanged = isChanged || check.isChanged || !check.toRead.isEmpty
            for await _ in library.readTags(of: check.toRead) {}
        }
        return isChanged
    }

    /// Each track's title, with what is wrong with it.
    private func shown(_ library: Library? = nil) async throws -> [String] {
        try await (library ?? self.library).tracks().inFolderOrder().map {
            $0.title + ($0.problem.map { " (\($0.words))" } ?? "")
        }
    }

    private func id(_ title: String) async throws -> Library.Track.ID {
        try #require(try await library.tracks().first { $0.title == title }).id
    }

    @Test func changesNothingWhenNothingHasChanged() async throws {
        try await open("Album")
        #expect(try await !check())
        #expect(try await !check())
        #expect(try await shown() == ["One", "Three", "Two"])
    }

    @Test func readingNoTagsIsOverAtOnce() async throws {
        for await _ in library.readTags(of: []) {}
    }

    // MARK: New and changed files

    @Test func addsNewFilesWhereTheyBelong() async throws {
        try write("Later", to: "Later/Later.mp3")
        try await open("Album")
        try await open("Later")
        try write("Four", to: "Album/Four.mp3")
        try write("Five", to: "Album/Disc 2/Five.mp3")
        #expect(try await check())
        #expect(try await shown() == ["Four", "One", "Three", "Two", "Five", "Later"])
        #expect(try await !check())
    }

    @Test func leavesOutSubfoldersThatWereNotAskedFor() async throws {
        try await open("Album", subfolders: false)
        try write("Five", to: "Album/Disc 2/Five.mp3")
        #expect(try await !check())
    }

    @Test func readsTheTagsOfAChangedFileAgain() async throws {
        try await open("Album")
        let track = try await id("One")
        try write("One, remastered", to: "Album/One.mp3")
        #expect(try await check())
        #expect(try await id("One, remastered") == track)
        #expect(try await library.tracks().count == 3)
        #expect(try await !check())
    }

    // MARK: Files that move

    @Test(arguments: ["Album/Uno.mp3", "Album/Disc 2/One.mp3", "Album/Disc 2/Deep/Uno.mp3"])
    func followsAFileInTheSameSource(newPath: String) async throws {
        try await open("Album")
        let track = try await id("One")
        try move("Album/One.mp3", to: newPath)
        #expect(try await check())
        #expect(try await id("One") == track)
        #expect(try await library.tracks().count == 3)
        #expect(try await library.tracks().allSatisfy { $0.problem == nil })
        #expect(try await library.url(of: track).lastPathComponent == folder[newPath].lastPathComponent)
        #expect(try await library.tracks().first { $0.id == track }?.name == folder[newPath].lastPathComponent)
    }

    @Test func followsAFolderInTheSameSource() async throws {
        try await open("Album")
        for name in ["Six", "Seven"] { try write(name, to: "Album/Disc 1/\(name).mp3") }
        try await check()
        let before = try await library.tracks().map(\.id)
        try move("Album/Disc 1", to: "Album/Disc One")
        #expect(try await check())
        #expect(try await library.tracks().map(\.id) == before)
        #expect(try await library.tracks().allSatisfy { $0.problem == nil })
    }

    /// Each moves to where the next one was.
    @Test func followsFilesThatChangePlaces() async throws {
        try await open("Album")
        let (one, two) = (try await id("One"), try await id("Two"))
        try move("Album/Two.mp3", to: "Album/Zwei.mp3")
        try move("Album/One.mp3", to: "Album/Two.mp3")
        #expect(try await check())
        #expect(try await library.url(of: one).lastPathComponent == "Two.mp3")
        #expect(try await library.url(of: two).lastPathComponent == "Zwei.mp3")
        #expect(try await shown() == ["Three", "One", "Two"])
        #expect(try await !check())
    }

    @Test func aFileThatIsReplacedByAnotherIsMissing() async throws {
        try await open("Album")
        try delete("Album/Two.mp3")
        try move("Album/One.mp3", to: "Album/Two.mp3")
        #expect(try await check())
        #expect(try await Set(shown()) == ["One", "Three", "Two (Missing)"])
        #expect(try await !check())
    }

    @Test func doesNotGuessBetweenFilesThatAreAlike() async throws {
        try await open("Album")
        try delete("Album/Two.mp3")
        try FileManager.default.copyItem(at: folder["Album/One.mp3"], to: folder["Album/A.mp3"])
        try FileManager.default.copyItem(at: folder["Album/One.mp3"], to: folder["Album/B.mp3"])
        try delete("Album/One.mp3")
        try await check()
        #expect(try await Set(shown()) == ["One (Missing)", "One", "Three", "Two (Missing)"])
        #expect(try await library.tracks().count == 5)
    }

    @Test func followsAFileThatWasOpenedByItself() async throws {
        try await open("Album/One.mp3")
        let track = try await id("One")
        try move("Album/One.mp3", to: "Elsewhere/Uno.mp3")
        #expect(try await check())
        #expect(try await library.tracks().map(\.name) == ["Uno.mp3"])
        #expect(try await library.tracks().map(\.id) == [track])
        #expect(try await library.tracks().allSatisfy { $0.problem == nil })
        #expect(try await !check())
    }

    // MARK: Missing files

    @Test func marksAMissingFileUntilItReturns() async throws {
        try await open("Album")
        let track = try await id("One")
        try move("Album/One.mp3", to: "Elsewhere.mp3")
        #expect(try await check())
        #expect(try await shown() == ["One (Missing)", "Three", "Two"])
        #expect(try await !check())
        #expect(try await shown(Library(file: file)) == ["One (Missing)", "Three", "Two"])
        try move("Elsewhere.mp3", to: "Album/One.mp3")
        #expect(try await check())
        #expect(try await shown() == ["One", "Three", "Two"])
        #expect(try await id("One") == track)
    }

    @Test(arguments: [false, true])
    func marksEverythingInAFolderThatIsGone(inTrash: Bool) async throws {
        try await open("Album")
        if inTrash { try move("Album", to: ".Trash/Album") } else { try delete("Album") }
        // As it is after a relaunch, and as it is before one.
        #expect(try await check(Library(file: file)))
        #expect(try await !check())
        #expect(try await shown() == ["One (Missing)", "Three (Missing)", "Two (Missing)"])
    }

    @Test func marksAFileThatWasOpenedByItself() async throws {
        try await open("Album/One.mp3")
        try delete("Album/One.mp3")
        #expect(try await check())
        #expect(try await shown() == ["One (Missing)"])
        #expect(try await !check())
    }

    /// Nothing is known about what is in it.
    @Test func tracksInASubfolderThatCannotBeReadAreUnavailable() async throws {
        try write("Five", to: "Album/Disc 2/Five.mp3")
        try await open("Album")
        let subfolder = folder["Album/Disc 2"].path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: subfolder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: subfolder) }
        try delete("Album/One.mp3")
        try await check()
        #expect(try await shown() == ["One (Missing)", "Three", "Two", "Five (Unavailable)"])
    }

    // MARK: Removed tracks

    @Test func aRemovedTrackStaysRemoved() async throws {
        try await open("Album")
        try await library.remove([try await id("One")])
        #expect(try await !check())
        #expect(try await !check(Library(file: file)))
        // Not even under another name, or with other contents.
        try move("Album/One.mp3", to: "Album/Uno.mp3")
        #expect(try await !check())
        #expect(try await shown() == ["Three", "Two"])
    }

    @Test func openingAFolderAgainAddsWhatWasRemoved() async throws {
        try await open("Album")
        try await library.remove([try await id("One")])
        try await open("Album")
        try await check()
        #expect(try await shown() == ["Three", "Two", "One", "Three", "Two"])
    }

    // MARK: Unplayable files

    @Test func anUnplayableFileGetsAnotherChanceWhenItChanges() async throws {
        try await open("Album")
        try await library.mark(try await id("One"), .unplayable)
        #expect(try await !check())
        #expect(try await shown(Library(file: file)) == ["One (Unplayable)", "Three", "Two"])
        try write("One, repaired", to: "Album/One.mp3")
        #expect(try await check())
        #expect(try await shown() == ["One, repaired", "Three", "Two"])
    }

    // MARK: Libraries from before this

    @Test func keepsTheTracksOfAnOlderLibrary() async throws {
        let old = folder["Old.sqlite"]
        let database = try Database(path: old.path(percentEncoded: false))
        try database.migrate(Array(libraryMigrations.prefix(2)))
        let place = folder["Album"].path(percentEncoded: false)
        try database.run(
            "INSERT INTO source (kind, locator, includes_subfolders, added_at, opened_with) VALUES ('folder', ?, 1, 7, 1)",
            [.text(place)])
        try database.execute("""
            INSERT INTO track (source_id, path, name, title, tags_read_at)
              VALUES (1, 'One.mp3', 'One.mp3', 'Saved', 1), (1, 'Gone.mp3', 'Gone.mp3', 'Gone', 1), (1, 'X.mp3', 'X.mp3', 'X', 1);
            DELETE FROM track WHERE id = 3;
            """)
        let library = Library(file: old, readTags: Self.readTitle)
        #expect(try await library.tracks().map(\.id) == [1, 2])
        try await check(library)
        #expect(try await shown(library) == ["Gone (Missing)", "Saved", "Three", "Two"])
        // An ID is still never used again.
        #expect(try await library.tracks().map(\.id) == [1, 2, 4, 5])
    }

    /// They were added before protected files were left out.
    @Test func clearsProtectedTracksOutOfAnOlderLibrary() async throws {
        let old = folder["Old.sqlite"]
        let database = try Database(path: old.path(percentEncoded: false))
        try database.migrate(Array(libraryMigrations.prefix(3)))
        try database.execute("""
            INSERT INTO source (kind, locator, includes_subfolders, added_at, opened_with)
              VALUES ('folder', '/Music', 1, 7, 1), ('file', '/Two.M4P', 0, 7, 2);
            INSERT INTO track (source_id, path, name, title, problem)
              VALUES (1, 'A/One.m4p', 'One.m4p', 'One', 'missing'), (1, 'A/Three.m4a', 'Three.m4a', 'Three', NULL),
                (2, '', 'Two.M4P', 'Two', NULL);
            """)
        let library = Library(file: old)
        #expect(try await library.tracks().map(\.name) == ["Three.m4a"])
        #expect(try await library.sources() == [1])
    }
}
