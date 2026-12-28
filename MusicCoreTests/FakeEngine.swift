//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import MusicCore

/// An engine that plays nothing, and does what a test tells it to.
@MainActor
final class FakeEngine: PlaybackEngine {
    struct CannotOpen: LocalizedError {
        var errorDescription: String? { "It is not music." }
    }

    /// The names of files it refuses to open.
    var refuses: Set<String> = []
    /// The names of files it does not finish opening until `finishOpening`.
    var holds: Set<String> = []
    /// Does not finish seeking until `finishSeeking`.
    var holdsSeeks = false
    /// How long every file is, in seconds.
    var duration: TimeInterval = 100
    /// Where it is in the file, in seconds.
    var time: TimeInterval = 0

    /// Cannot get any file ready, so it stops at the end of each.
    var cannotPrepare = false

    private(set) var openFile: String?
    /// How many files it was told to open.
    private(set) var opens = 0
    /// The file that it goes on to by itself.
    private(set) var next: URL?
    /// The names of the files it was asked to get ready, in order.
    private(set) var prepared: [String] = []
    private(set) var isPlaying = false
    /// Everywhere it was told to go, in order.
    private(set) var seeks: [TimeInterval] = []

    private var held: [String: CheckedContinuation<Void, Never>] = [:]
    private var heldSeek: CheckedContinuation<Void, Never>?
    private var events: AsyncStream<PlaybackEvent>.Continuation?

    func open(_ url: URL) async throws -> PlayableFile {
        opens += 1
        let name = url.lastPathComponent
        if holds.contains(name) {
            await withCheckedContinuation { held[name] = $0 }
        }
        guard !refuses.contains(name) else { throw CannotOpen() }
        events?.finish()
        isPlaying = false
        openFile = name
        if next == url { next = nil }
        time = 0
        let (stream, continuation) = AsyncStream.makeStream(of: PlaybackEvent.self)
        events = continuation
        return PlayableFile(duration: duration, events: stream)
    }

    func prepare(_ url: URL?) async {
        next = nil
        guard let url else { return }
        let name = url.lastPathComponent
        prepared.append(name)
        if !cannotPrepare, !refuses.contains(name), !holds.contains(name) { next = url }
    }

    private(set) var volume = 1.0
    func setVolume(_ volume: Double) async { self.volume = volume }

    func play() async { isPlaying = true }
    func pause() async { isPlaying = false }

    func close() async {
        openFile = nil
        next = nil
        isPlaying = false
        events?.finish()
    }

    func position() async -> TimeInterval { time }

    func seek(to position: TimeInterval) async {
        seeks.append(position)
        if holdsSeeks {
            await withCheckedContinuation { heldSeek = $0 }
        }
        time = position
    }

    var isHoldingSeek: Bool { heldSeek != nil }

    func finishSeeking() {
        heldSeek?.resume()
        heldSeek = nil
    }

    /// Plays to the end, and goes on to the next file, or stops if there is none.
    func reachEnd() {
        if let next {
            self.next = nil
            openFile = next.lastPathComponent
            time = 0
            send(.wentOn(to: next, duration: duration))
            return
        }
        time = duration
        isPlaying = false
        send(.finished)
    }

    func isHolding(_ name: String) -> Bool { held[name] != nil }
    func finishOpening(_ name: String) { held.removeValue(forKey: name)?.resume() }
    func send(_ event: PlaybackEvent) { events?.yield(event) }
}
