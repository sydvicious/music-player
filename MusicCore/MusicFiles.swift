//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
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
        let paths = musicPaths(inFolder: url, includingSubfolders: includingSubfolders)
        guard !paths.isEmpty else { return nil }
        return MusicSource(url: url, kind: .folder, includesSubfolders: includingSubfolders, paths: paths)
    }
}

private func musicPaths(inFolder folder: URL, includingSubfolders: Bool) -> [String] {
    let contents = (try? FileManager.default.contentsOfDirectory(
        at: folder,
        includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .contentTypeKey],
        options: .skipsHiddenFiles
    )) ?? []
    let sorted = contents.sorted(by: isBefore)
    let files = sorted.filter(isMusic).map(\.lastPathComponent)
    guard includingSubfolders else { return files }
    return files + sorted.filter(isFolder).flatMap { subfolder in
        musicPaths(inFolder: subfolder, includingSubfolders: true).map { "\(subfolder.lastPathComponent)/\($0)" }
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

private func isMusic(_ url: URL) -> Bool {
    let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentTypeKey])
    guard values?.isDirectory == false, let type = values?.contentType, type.conforms(to: .audio) else { return false }
    guard !type.conforms(to: .appleProtectedMPEG4Audio) else {
        log.notice("Left out a protected file: \(url.path(percentEncoded: false), privacy: .public)")
        return false
    }
    return true
}
