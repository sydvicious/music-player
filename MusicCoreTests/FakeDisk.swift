//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation

@testable import MusicCore

/// Drives with nothing on them, which connect, disconnect and dawdle when a test
/// says so. A drive is the folder in `/Volumes` that a path starts with.
@MainActor
final class FakeDisk: Disk {
    struct NotConnected: LocalizedError {
        var errorDescription: String? { "It is not connected." }
    }
    struct Offline: LocalizedError {
        var errorDescription: String? { "There is no connection." }
    }

    var disconnected: Set<String> = []
    /// Drives that do not answer until `answer`.
    private(set) var slow: Set<String> = []
    /// How many times a source was looked for again.
    private(set) var searches = 0
    /// The names of files in the cloud that are not on this device yet. Those
    /// that are being waited for are downloaded when `answer` is called.
    var inCloud: Set<String> = []
    /// The names of files in the cloud that cannot be downloaded.
    var cannotDownload: Set<String> = []
    /// The drives that are on a network or in the cloud.
    var isRemote: Set<String> = []
    /// True if this device is on no network.
    var hasNoNetwork = false
    /// The drives that connect when the system is asked to mount them.
    var canMount: Set<String> = []
    /// How many times the system was asked to mount each drive.
    private(set) var mounts: [String: Int] = [:]
    /// How many times each drive has been checked.
    private(set) var checks: [String: Int] = [:]
    private var files: [String: [MusicFile]] = [:]
    private var lastSize = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// The names of the files in the cloud that are being waited for.
    private var downloading: Set<String> = []

    var isWaiting: Bool { !waiting.isEmpty }

    func slowDown(_ drive: String) { slow.insert(drive) }

    /// Answers everything that is waiting, and is slow no longer. The files are
    /// here at once, and not when those that waited go on, so that an ask for one
    /// of them in between does not wait for an answer that has been given.
    func answer() {
        slow = []
        inCloud.subtract(downloading)
        downloading = []
        let waiting = waiting
        self.waiting = []
        for one in waiting { one.resume() }
    }

    /// Sets what is on a drive. A file that was there already is as it was.
    func put(_ paths: [String], on drive: String) {
        files[drive] = paths.map { path in
            if let file = files[drive]?.first(where: { $0.path == path }) { return file }
            lastSize += 1
            return MusicFile(path: path, stamp: FileStamp(size: lastSize, modified: 0))
        }
    }

    func rename(_ path: String, to newPath: String, on drive: String) {
        files[drive] = files[drive]?.map { $0.path == path ? MusicFile(path: newPath, stamp: $0.stamp) : $0 }
    }

    func contents(of folder: URL, includingSubfolders: Bool) async -> FolderContents? {
        let drive = drive(of: folder)
        checks[drive, default: 0] += 1
        await wait(for: drive)
        return disconnected.contains(drive) ? nil : files[drive].map { FolderContents(files: $0) }
    }

    func stamp(of url: URL) async -> FileStamp? {
        let drive = drive(of: url)
        guard !disconnected.contains(drive) else { return nil }
        return files[drive]?.first { $0.name == url.lastPathComponent }?.stamp ?? FileStamp(size: 0, modified: 0)
    }

    func isConnected(_ url: URL) async -> Bool { !disconnected.contains(drive(of: url)) }
    func isLocal(_ url: URL) async -> Bool { !isRemote.contains(drive(of: url)) }
    func hasNetwork() async -> Bool { !hasNoNetwork }

    func canRead(_ url: URL) async -> Bool {
        let drive = drive(of: url)
        await wait(for: drive)
        return !disconnected.contains(drive)
    }

    func isDownloaded(_ url: URL) async -> Bool {
        let name = url.lastPathComponent
        return !disconnected.contains(drive(of: url)) && !inCloud.contains(name) && !cannotDownload.contains(name)
    }

    func bookmark(for url: URL) async throws -> Data {
        Data(url.path(percentEncoded: false).utf8)
    }

    func resolve(_ bookmark: Data, mounting: Bool) async throws -> (url: URL, isStale: Bool) {
        searches += 1
        let url = URL(filePath: String(decoding: bookmark, as: UTF8.self))
        let drive = drive(of: url)
        if mounting, disconnected.contains(drive) {
            mounts[drive, default: 0] += 1
            if canMount.contains(drive) { disconnected.remove(drive) }
        }
        guard await canRead(url) else { throw NotConnected() }
        return (url, false)
    }

    func download(_ url: URL) async throws -> URL {
        let name = url.lastPathComponent
        if inCloud.contains(name) {
            downloading.insert(name)
            await withCheckedContinuation { waiting.append($0) }
        }
        guard !cannotDownload.contains(name) else { throw Offline() }
        return url
    }

    private func drive(of url: URL) -> String { url.pathComponents[2] }

    private func wait(for drive: String) async {
        if slow.contains(drive) { await withCheckedContinuation { waiting.append($0) } }
    }
}
