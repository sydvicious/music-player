//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import UniformTypeIdentifiers

/// The music files among these files and folders, in the order to play them: by
/// folder, and then by file name as Finder sorts it. A folder's own files come
/// before those in its subfolders. Hidden files are left out.
///
/// This goes by the type of each file, and does not open any. It reads the
/// disk, which can be slow, and so it never runs on the caller's actor.
@concurrent
public func musicFiles(in urls: [URL], includingSubfolders: Bool) async -> [URL] {
    urls.sorted(by: isBefore).flatMap { url in
        isFolder(url) ? music(inFolder: url, includingSubfolders: includingSubfolders) : isMusic(url) ? [url] : []
    }
}

private func music(inFolder folder: URL, includingSubfolders: Bool) -> [URL] {
    let contents = (try? FileManager.default.contentsOfDirectory(
        at: folder,
        includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .contentTypeKey],
        options: .skipsHiddenFiles
    )) ?? []
    let sorted = contents.sorted(by: isBefore)
    let files = sorted.filter(isMusic)
    guard includingSubfolders else { return files }
    return files + sorted.filter(isFolder).flatMap { music(inFolder: $0, includingSubfolders: true) }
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
    return values?.isDirectory == false && values?.contentType?.conforms(to: .audio) == true
}
