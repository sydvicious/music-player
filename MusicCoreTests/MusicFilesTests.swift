//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
@testable import MusicCore
import Testing

struct MusicFilesTests {
    /// Makes empty files in a new folder, which is deleted afterwards.
    private func withFolder(_ files: [String], _ body: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        for file in files {
            let url = folder.appending(path: file)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        try await body(folder)
    }

    /// Paths from the folder down, to compare with what was made.
    private func names(_ urls: [URL], in folder: URL) -> [String] {
        let start = folder.resolvingSymlinksInPath().path(percentEncoded: false)
        return urls.map {
            String($0.resolvingSymlinksInPath().path(percentEncoded: false).dropFirst(start.count))
                .trimmingCharacters(in: ["/"])
        }
    }

    @Test func findsEveryFormatAndNothingElse() async throws {
        try await withFolder(["a.mp3", "b.flac", "c.m4a", "d.wav", "cover.jpg", "notes.txt", ".hidden.mp3"]) { folder in
            let found = await findMusic(in: [folder], includingSubfolders: true).flatMap(\.files)
            #expect(names(found, in: folder) == ["a.mp3", "b.flac", "c.m4a", "d.wav"])
        }
    }

    @Test func leavesOutProtectedFiles() async throws {
        try await withFolder(["A/1.m4p", "A/2.M4P", "A/3.m4a", "b.m4p"]) { folder in
            let inFolder = await findMusic(in: [folder], includingSubfolders: true).flatMap(\.files)
            #expect(names(inFolder, in: folder) == ["A/3.m4a"])
            #expect(await findMusic(in: [folder.appending(path: "b.m4p")], includingSubfolders: true).isEmpty)
        }
    }

    /// As Finder sorts them, where 2 comes before 10.
    @Test func sortsByFolderThenByFileName() async throws {
        let files = ["B/1.mp3", "A/10.mp3", "A/2.mp3", "A/Disc 1/1.mp3", "z.mp3"]
        try await withFolder(files) { folder in
            let found = await findMusic(in: [folder], includingSubfolders: true).flatMap(\.files)
            #expect(names(found, in: folder) == ["z.mp3", "A/2.mp3", "A/10.mp3", "A/Disc 1/1.mp3", "B/1.mp3"])
        }
    }

    @Test func leavesOutSubfolders() async throws {
        try await withFolder(["A/1.mp3", "z.mp3"]) { folder in
            let found = await findMusic(in: [folder], includingSubfolders: false).flatMap(\.files)
            #expect(names(found, in: folder) == ["z.mp3"])
        }
    }

    @Test func takesFilesAndFoldersTogether() async throws {
        try await withFolder(["A/1.mp3", "b.mp3", "c.txt"]) { folder in
            let chosen = ["b.mp3", "c.txt", "A"].map { folder.appending(path: $0) }
            let found = await findMusic(in: chosen, includingSubfolders: false).flatMap(\.files)
            #expect(names(found, in: folder) == ["A/1.mp3", "b.mp3"])
        }
    }

    @Test func findsNothingWhereThereIsNothing() async {
        let gone = URL(filePath: "/nowhere/\(UUID().uuidString)")
        #expect(await findMusic(in: [gone], includingSubfolders: true).flatMap(\.files).isEmpty)
    }

    @Test func keepsWhatWasChosenApartFromWhatIsInIt() async throws {
        try await withFolder(["A/Disc 1/1.mp3", "A/2.mp3", "b.mp3", "Empty/c.txt"]) { folder in
            let chosen = ["b.mp3", "A", "Empty"].map { folder.appending(path: $0) }
            let found = await findMusic(in: chosen, includingSubfolders: true)
            #expect(found.map(\.url) == [chosen[1], chosen[0]])
            #expect(found.map(\.kind) == [.folder, .file])
            #expect(found.map(\.paths) == [["2.mp3", "Disc 1/1.mp3"], [""]])
        }
    }

    /// Folders are checked every minute, and the log should not fill up.
    @Test func eachFileIsNewOnlyOnce() {
        let files = SeenFiles()
        #expect(files.isNew(URL(filePath: "/A/1.m4p")))
        #expect(files.isNew(URL(filePath: "/B/1.m4p")))
        #expect(!files.isNew(URL(filePath: "/A/1.m4p")))
    }
}
