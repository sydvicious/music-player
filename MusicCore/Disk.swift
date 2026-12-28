//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation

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
    /// Makes what finds a file or folder again later, even if it has moved.
    func bookmark(for url: URL) async throws -> Data
    /// Finds what a bookmark was made for. It is stale if a new one is needed.
    func resolve(_ bookmark: Data) async throws -> (url: URL, isStale: Bool)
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
    public func resolve(_ bookmark: Data) async throws -> (url: URL, isStale: Bool) {
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: bookmark, options: resolutionOptions, bookmarkDataIsStale: &isStale)
        return (url, isStale)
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
