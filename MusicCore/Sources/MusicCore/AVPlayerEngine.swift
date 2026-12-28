//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AVFoundation

/// Plays files with `AVPlayer`, which belongs to the Main Actor, and so this
/// does too.
@MainActor
public final class AVPlayerEngine: PlaybackEngine {
    private enum Problem: Error {
        case notPlayableAudio
    }

    private let player = AVPlayer()
    private var current: OpenFile?
    /// How many times `open` has been called, to tell the latest call from one
    /// that it overtook.
    private var opens = 0

    public init() {}

    public func open(_ url: URL) async throws -> PlayableFile {
        opens += 1
        let thisOpen = opens
        // Without this, the duration of some MP3s is only a guess.
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let result: Result<TimeInterval?, any Error>
        do {
            let isPlayable = try await asset.load(.isPlayable)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            let duration = try await asset.load(.duration)
            result = .success(isPlayable && !audio.isEmpty
                ? (duration.isNumeric ? duration.seconds : 0)
                : nil)
        } catch {
            result = .failure(error)
        }
        guard thisOpen == opens else { throw CancellationError() }

        close()
        guard let duration = try result.get() else { throw Problem.notPlayableAudio }
        let (events, continuation) = AsyncStream.makeStream(of: PlaybackEvent.self)
        let file = OpenFile(item: AVPlayerItem(asset: asset), events: continuation)
        current = file
        player.replaceCurrentItem(with: file.item)
        return PlayableFile(duration: duration, events: events)
    }

    public func play() async {
        guard current != nil else { return }
        player.play()
    }

    public func pause() async {
        player.pause()
    }

    public func position() async -> TimeInterval {
        let time = player.currentTime()
        return time.isNumeric ? time.seconds : 0
    }

    public func seek(to position: TimeInterval) async {
        let time = CMTime(seconds: position, preferredTimescale: 90_000)
        _ = await current?.item.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func close() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        current?.close()
        current = nil
    }

    /// The item being played, and what is listening to it.
    ///
    /// **AVFoundation may call these observers on any thread.** They only pass
    /// an event on, which is safe from anywhere, and touch nothing that belongs
    /// to the Main Actor.
    private final class OpenFile {
        let item: AVPlayerItem
        private let events: AsyncStream<PlaybackEvent>.Continuation
        private var notifications: [any NSObjectProtocol] = []
        private var status: NSKeyValueObservation?

        init(item: AVPlayerItem, events: AsyncStream<PlaybackEvent>.Continuation) {
            self.item = item
            self.events = events
            for (name, event) in [
                (AVPlayerItem.didPlayToEndTimeNotification, PlaybackEvent.finished),
                (AVPlayerItem.failedToPlayToEndTimeNotification, .failed),
            ] {
                notifications.append(NotificationCenter.default.addObserver(
                    forName: name, object: item, queue: nil
                ) { _ in events.yield(event) })
            }
            status = item.observe(\.status) { item, _ in
                if item.status == .failed { events.yield(.failed) }
            }
        }

        func close() {
            notifications.forEach(NotificationCenter.default.removeObserver)
            status?.invalidate()
            events.finish()
        }
    }
}
