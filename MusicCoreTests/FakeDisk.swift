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
    struct NotConnected: Error {}
    struct Offline: LocalizedError {
        var errorDescription: String? { "There is no connection." }
    }

    var disconnected: Set<String> = []
    /// Drives that do not answer until `answer`.
    private(set) var slow: Set<String> = []
    /// How many times a source was looked for again.
    private(set) var searches = 0
    /// The names of files in the cloud that are not on this device yet. They
    /// are downloaded when `answer` is called.
    var inCloud: Set<String> = []
    /// The names of files in the cloud that cannot be downloaded.
    var cannotDownload: Set<String> = []
    private var waiting: [CheckedContinuation<Void, Never>] = []

    var isWaiting: Bool { !waiting.isEmpty }

    func slowDown(_ drive: String) { slow.insert(drive) }

    /// Answers everything that is waiting, and is slow no longer.
    func answer() {
        slow = []
        let waiting = waiting
        self.waiting = []
        for one in waiting { one.resume() }
    }

    func canRead(_ url: URL) async -> Bool {
        let drive = drive(of: url)
        await wait(for: drive)
        return !disconnected.contains(drive)
    }

    func isDownloaded(_ url: URL) async -> Bool {
        !disconnected.contains(drive(of: url)) && !inCloud.contains(url.lastPathComponent)
    }

    func bookmark(for url: URL) async throws -> Data {
        Data(url.path(percentEncoded: false).utf8)
    }

    func resolve(_ bookmark: Data) async throws -> (url: URL, isStale: Bool) {
        searches += 1
        let url = URL(filePath: String(decoding: bookmark, as: UTF8.self))
        guard await canRead(url) else { throw NotConnected() }
        return (url, false)
    }

    func download(_ url: URL) async throws -> URL {
        let name = url.lastPathComponent
        if inCloud.contains(name) {
            await withCheckedContinuation { waiting.append($0) }
            inCloud.remove(name)
        }
        guard !cannotDownload.contains(name) else { throw Offline() }
        return url
    }

    private func drive(of url: URL) -> String { url.pathComponents[2] }

    private func wait(for drive: String) async {
        if slow.contains(drive) { await withCheckedContinuation { waiting.append($0) } }
    }
}
