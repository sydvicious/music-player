//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Synchronization
import UniformTypeIdentifiers
import os

private let log = Logger(subsystem: "com.sydpolk.MyMusicLibrary", category: "library")

/// A folder or a file that the user opened, and the music in it.
public struct MusicSource: Sendable {
    public enum Kind: String, Sendable {
        case folder, file
    }

    public let url: URL
    public let kind: Kind
    public let includesSubfolders: Bool
    /// Where each music file is, from the folder down. For a source that is a
    /// file, this is one empty path.
    public let paths: [String]

    public var files: [URL] {
        paths.map { $0.isEmpty ? url : url.appending(path: $0) }
    }

    /// One file, which is taken to be music.
    public init(file url: URL) {
        self.init(url: url, kind: .file, includesSubfolders: false, paths: [""])
    }

    init(url: URL, kind: Kind, includesSubfolders: Bool, paths: [String]) {
        self.url = url
        self.kind = kind
        self.includesSubfolders = includesSubfolders
        self.paths = paths
    }
}

/// The music in these files and folders, in the order to play it: by folder, and
/// then by file name as Finder sorts it. A folder's own files come before those
/// in its subfolders. Hidden files are left out, and so are protected ones
/// (`.m4p`) and anything opened that has no music in it.
///
/// This goes by the type of each file, and does not open any. It reads the
/// disk, which can be slow, and so it never runs on the caller's actor.
@concurrent
public func findMusic(in urls: [URL], includingSubfolders: Bool) async -> [MusicSource] {
    urls.sorted(by: isBefore).compactMap { url in
        guard isFolder(url) else { return isMusic(url) ? MusicSource(file: url) : nil }
        let contents = FolderContents(of: url, includingSubfolders: includingSubfolders)
        let paths = contents?.files.map(\.path) ?? []
        guard !paths.isEmpty else { return nil }
        return MusicSource(url: url, kind: .folder, includesSubfolders: includingSubfolders, paths: paths)
    }
}

/// What a file is like from the outside. If this is the same, so is what is in it.
public struct FileStamp: Hashable, Sendable {
    /// In bytes.
    public let size: Int
    /// When it was last changed, in seconds since 2001.
    public let modified: TimeInterval

    public init(size: Int, modified: TimeInterval) {
        self.size = size
        self.modified = modified
    }

    init?(size: Int?, modified: TimeInterval?) {
        guard let size, let modified else { return nil }
        self.init(size: size, modified: modified)
    }

    /// Nil if there is nothing there. It does not open the file.
    init?(_ url: URL) {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        guard let modified = values?.contentModificationDate else { return nil }
        // A folder has no size.
        self.init(size: values?.fileSize ?? 0, modified: modified.timeIntervalSinceReferenceDate)
    }
}

/// A music file in a folder.
public struct MusicFile: Sendable {
    /// Where it is, from the folder down.
    public let path: String
    public let stamp: FileStamp
    var name: String { String(path[(path.lastIndex(of: "/").map(path.index(after:)) ?? path.startIndex)...]) }

    public init(path: String, stamp: FileStamp) {
        self.path = path
        self.stamp = stamp
    }
}

/// The music in a folder, in the order that `findMusic` has it.
public struct FolderContents: Sendable {
    public var files: [MusicFile] = []
    /// The subfolders that could not be read, so that nothing is known of them.
    public var unreadable: [String] = []

    public init(files: [MusicFile] = [], unreadable: [String] = []) {
        self.files = files
        self.unreadable = unreadable
    }

    /// Nil if the folder itself cannot be read.
    init?(of folder: URL, includingSubfolders: Bool) {
        guard add(folder, at: "", includingSubfolders) else { return nil }
    }

    func isUnreadable(_ path: String) -> Bool { unreadable.contains { path.hasPrefix("\($0)/") } }

    private mutating func add(_ folder: URL, at place: String, _ includingSubfolders: Bool) -> Bool {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [
                .isDirectoryKey, .isPackageKey, .contentTypeKey, .fileSizeKey, .contentModificationDateKey,
            ],
            options: .skipsHiddenFiles
        ) else { return false }
        let sorted = contents.sorted(by: isBefore)
        for file in sorted where isMusic(file) {
            guard let stamp = FileStamp(file) else { continue }
            files.append(MusicFile(path: place + file.lastPathComponent, stamp: stamp))
        }
        guard includingSubfolders else { return true }
        for subfolder in sorted where isFolder(subfolder) {
            let path = place + subfolder.lastPathComponent
            if !add(subfolder, at: "\(path)/", true) { unreadable.append(path) }
        }
        return true
    }
}

private func isBefore(_ one: URL, _ other: URL) -> Bool {
    one.path(percentEncoded: false)
        .localizedStandardCompare(other.path(percentEncoded: false)) == .orderedAscending
}

private func isFolder(_ url: URL) -> Bool {
    let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
    return values?.isDirectory == true && values?.isPackage != true
}

/// Tells which files have come up before, so that each is logged once and not at
/// every check.
final class SeenFiles: Sendable {
    private let paths = Mutex<Set<String>>([])

    func isNew(_ url: URL) -> Bool {
        paths.withLock { $0.insert(url.path(percentEncoded: false)).inserted }
    }
}

private let protectedFiles = SeenFiles()

private func isMusic(_ url: URL) -> Bool {
    let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentTypeKey])
    guard values?.isDirectory == false, let type = values?.contentType, type.conforms(to: .audio) else { return false }
    guard !type.conforms(to: .appleProtectedMPEG4Audio) else {
        if protectedFiles.isNew(url) {
            log.notice("Left out a protected file: \(url.path(percentEncoded: false), privacy: .public)")
        }
        return false
    }
    return true
}
