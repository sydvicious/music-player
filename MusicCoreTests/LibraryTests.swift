//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Testing

@testable import MusicCore

struct LibraryTests {
    private let folder: TemporaryFolder
    private let library: Library
    private var file: URL { folder["Library/Library.sqlite"] }

    init() throws {
        folder = try TemporaryFolder("Album/1.mp3", "Album/2.mp3", "Album/Disc 2/1.mp3", "Single.mp3")
        library = Library(file: folder["Library/Library.sqlite"])
    }

    @discardableResult
    private func add(_ paths: String..., to library: Library? = nil) async throws -> [Library.Track] {
        let found = await findMusic(in: paths.map { folder[$0] }, includingSubfolders: true)
        return try await (library ?? self.library).add(found)
    }

    /// Where the library says that its tracks are, from the folder down.
    private func places(_ library: Library) async throws -> [String] {
        var places: [String] = []
        for track in try await library.tracks() {
            let path = try await library.url(of: track.id).resolvingSymlinksInPath().path(percentEncoded: false)
            places.append(path.replacing(folder.url.path(percentEncoded: false), with: ""))
        }
        return places
    }

    private func sourceCount() throws -> Int64? {
        try Database(path: file.path(percentEncoded: false)).rows("SELECT count(*) FROM source") { $0.int(0) }.first
    }

    @Test func startsEmpty() async throws {
        #expect(try await library.tracks().isEmpty)
    }

    @Test func keepsTracksInTheOrderTheyWereAdded() async throws {
        let first = try await add("Single.mp3")
        let second = try await add("Album")
        #expect(second.map(\.name) == ["1.mp3", "2.mp3", "1.mp3"])
        #expect(try await library.tracks() == first + second)
        #expect(try await places(library) == ["Single.mp3", "Album/1.mp3", "Album/2.mp3", "Album/Disc 2/1.mp3"])
    }

    @Test func remembersItsTracks() async throws {
        try await add("Album", "Single.mp3")
        let tracks = try await library.tracks()
        let again = Library(file: file)
        #expect(try await again.tracks() == tracks)
        #expect(try await places(again) == places(library))
    }

    @Test func addsAFileAgainWhenItIsOpenedAgain() async throws {
        try await add("Single.mp3")
        try await add("Single.mp3")
        let tracks = try await library.tracks()
        #expect(tracks.map(\.name) == ["Single.mp3", "Single.mp3"])
        #expect(tracks[0].id != tracks[1].id)
    }

    @Test func removesTracksAndLeavesTheirFiles() async throws {
        let tracks = try await add("Album", "Single.mp3")
        try await library.remove([tracks[0].id, tracks[3].id])
        #expect(try await places(Library(file: file)) == ["Album/2.mp3", "Album/Disc 2/1.mp3"])
        for path in ["Album/1.mp3", "Single.mp3"] {
            #expect(FileManager.default.fileExists(atPath: folder[path].path(percentEncoded: false)))
        }
    }

    @Test func forgetsASourceWithNoTracksLeft() async throws {
        let tracks = try await add("Album", "Single.mp3")
        #expect(try sourceCount() == 2)
        try await library.remove([tracks[0].id, tracks[3].id])
        #expect(try sourceCount() == 1)
        try await library.remove(Set(tracks.map(\.id)))
        #expect(try sourceCount() == 0)
    }

    /// A later track must not be taken for one that was removed.
    @Test func neverUsesATracksIDAgain() async throws {
        let first = try await add("Single.mp3")
        try await library.remove([first[0].id])
        let second = try await add("Single.mp3")
        #expect(first[0].id != second[0].id)
    }

    @Test func findsAFolderThatWasRenamed() async throws {
        try await add("Album")
        try FileManager.default.moveItem(at: folder["Album"], to: folder["Renamed"])
        let expected = ["Renamed/1.mp3", "Renamed/2.mp3", "Renamed/Disc 2/1.mp3"]
        #expect(try await places(library) == expected)
        #expect(try await places(Library(file: file)) == expected)
    }

    @Test func saysWhenAFolderIsGoneAndKeepsItsTracks() async throws {
        let tracks = try await add("Album")
        try FileManager.default.removeItem(at: folder["Album"])
        await #expect(throws: LibraryError.sourceNotFound) { try await Library(file: file).url(of: tracks[0].id) }
        #expect(try await Library(file: file).tracks() == tracks)
    }

    @Test func saysWhenItCannotBeOpened() async throws {
        try folder.make("Not a folder")
        let library = Library(file: folder["Not a folder/Library.sqlite"])
        await #expect(throws: (any Error).self) { try await library.tracks() }
    }

    @Test func theSystemDiskGivesBackAFileThatIsHere() async throws {
        let url = try await SystemDisk().download(folder["Single.mp3"])
        #expect(url.resolvingSymlinksInPath() == folder["Single.mp3"].resolvingSymlinksInPath())
    }

    @Test func canBeKeptInMemory() async throws {
        let library = Library(file: nil)
        try await add("Single.mp3", to: library)
        #expect(try await library.tracks().count == 1)
    }
}
