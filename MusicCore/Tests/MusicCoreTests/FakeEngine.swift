//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import MusicCore

/// An engine that plays nothing, and does what a test tells it to.
@MainActor
final class FakeEngine: PlaybackEngine {
    struct CannotOpen: Error {}

    /// The names of files it refuses to open.
    var refuses: Set<String> = []
    /// The names of files it does not finish opening until `finishOpening`.
    var holds: Set<String> = []

    private(set) var openFile: String?
    private(set) var isPlaying = false

    private var held: [String: CheckedContinuation<Void, Never>] = [:]
    private var events: AsyncStream<PlaybackEvent>.Continuation?

    func open(_ url: URL) async throws -> AsyncStream<PlaybackEvent> {
        let name = url.lastPathComponent
        if holds.contains(name) {
            await withCheckedContinuation { held[name] = $0 }
        }
        events?.finish()
        isPlaying = false
        guard !refuses.contains(name) else {
            openFile = nil
            throw CannotOpen()
        }
        openFile = name
        let (stream, continuation) = AsyncStream.makeStream(of: PlaybackEvent.self)
        events = continuation
        return stream
    }

    func play() async { isPlaying = true }
    func pause() async { isPlaying = false }

    func isHolding(_ name: String) -> Bool { held[name] != nil }
    func finishOpening(_ name: String) { held.removeValue(forKey: name)?.resume() }
    func send(_ event: PlaybackEvent) { events?.yield(event) }
}
