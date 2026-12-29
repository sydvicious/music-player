//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Network

/// What the library asks of the disk. A drive can be slow to answer, so each of
/// these can wait without holding anything else up.
public protocol Disk: Sendable {
    /// Whether a file or folder is there and can be read.
    func canRead(_ url: URL) async -> Bool
    /// Whether what is in a file is on this device, so that reading it downloads
    /// nothing. It is not if there is no such file.
    func isDownloaded(_ url: URL) async -> Bool
    /// Gets a file that is in the cloud onto this device, if it is not here yet,
    /// and gives back where it is. This can take as long as the download does.
    func download(_ url: URL) async throws -> URL
    /// The music in a folder, or nil if the folder cannot be read.
    func contents(of folder: URL, includingSubfolders: Bool) async -> FolderContents?
    /// What a file or folder is like from the outside, or nil if it is not there.
    func stamp(of url: URL) async -> FileStamp?
    /// Whether the drive that this is, or was, on is connected.
    func isConnected(_ url: URL) async -> Bool
    /// Whether this is on a drive of this device's own or one plugged into it, and
    /// not on a network or in the cloud. If there is no telling, it is.
    func isLocal(_ url: URL) async -> Bool
    /// Whether this device is on a network of any kind, so that a drive on one
    /// could be connected.
    func hasNetwork() async -> Bool
    /// Makes what finds a file or folder again later, even if it has moved.
    func bookmark(for url: URL) async throws -> Data
    /// Finds what a bookmark was made for. It is stale if a new one is needed.
    /// - Parameter mounting: True to have the system connect the drive that it is
    ///   on, if that is not connected. The system may show a window of its own, to
    ///   connect or to ask for a password, and this waits for it.
    func resolve(_ bookmark: Data, mounting: Bool) async throws -> (url: URL, isStale: Bool)
}

/// The disks of this device.
public struct SystemDisk: Disk {
    public init() {}

    @concurrent
    public func canRead(_ url: URL) async -> Bool {
        FileManager.default.isReadableFile(atPath: url.path(percentEncoded: false))
    }

    @concurrent
    public func isDownloaded(_ url: URL) async -> Bool {
        var info = stat()
        guard stat(url.path(percentEncoded: false), &info) == 0 else { return false }
        // Every kind of cloud drive marks a file that has only its name here.
        return info.st_flags & UInt32(SF_DATALESS) == 0
    }

    /// This asks for the file with a file coordinator, which has whatever keeps
    /// it fetch it: iCloud Drive, or another service such as Dropbox. Only
    /// iCloud answers to `startDownloadingUbiquitousItem`.
    public func download(_ url: URL) async throws -> URL {
        let intent = NSFileAccessIntent.readingIntent(with: url, options: .withoutChanges)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            NSFileCoordinator().coordinate(with: [intent], queue: OperationQueue()) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        // It may have moved in the meantime.
        return intent.url
    }

    @concurrent
    public func bookmark(for url: URL) async throws -> Data {
        try url.bookmarkData(options: creationOptions)
    }

    @concurrent
    public func resolve(_ bookmark: Data, mounting: Bool) async throws -> (url: URL, isStale: Bool) {
        var isStale = false
        let options = mounting ? resolutionOptions.subtracting([.withoutUI, .withoutMounting]) : resolutionOptions
        let url = try URL(resolvingBookmarkData: bookmark, options: options, bookmarkDataIsStale: &isStale)
        // A bookmark goes on finding what has been thrown away.
        guard url.pathComponents.allSatisfy({ $0 != ".Trash" && $0 != ".Trashes" }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return (url, isStale)
    }

    @concurrent
    public func contents(of folder: URL, includingSubfolders: Bool) async -> FolderContents? {
        FolderContents(of: folder, includingSubfolders: includingSubfolders)
    }

    @concurrent
    public func stamp(of url: URL) async -> FileStamp? {
        // A URL can remember what it was told before.
        FileStamp(URL(filePath: url.path(percentEncoded: false)))
    }

    @concurrent
    public func isConnected(_ url: URL) async -> Bool {
        let parts = url.pathComponents
        guard parts.count > 2, parts[1] == "Volumes" else { return true }
        let drives = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []
        return drives.contains { $0.pathComponents.prefix(3) == parts.prefix(3) }
    }

    @concurrent
    public func isLocal(_ url: URL) async -> Bool {
        let path = url.path(percentEncoded: false)
        // Where macOS keeps iCloud Drive, and every other cloud drive.
        if path.contains("/Library/Mobile Documents/") || path.contains("/Library/CloudStorage/") { return false }
        let values = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey])
        return values?.volumeIsLocal != false && values?.isUbiquitousItem != true
    }

    @concurrent
    public func hasNetwork() async -> Bool {
        // The first that it tells of is how things are now.
        for await path in NWPathMonitor() { return path.status != .unsatisfied }
        return true
    }
}

// Only a Mac app needs a kind of bookmark of its own to be let in again.
#if os(macOS)
private let creationOptions: URL.BookmarkCreationOptions = [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
private let resolutionOptions: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI, .withoutMounting]
#else
private let creationOptions: URL.BookmarkCreationOptions = []
private let resolutionOptions: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
#endif
