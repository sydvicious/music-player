//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AVFoundation

/// Plays files with `AVPlayer`, which belongs to the Main Actor, and so this
/// does too.
@MainActor
public final class AVPlayerEngine: PlaybackEngine {
    private enum Problem: LocalizedError {
        case notPlayableAudio
        case unreadable

        var errorDescription: String? {
            switch self {
            case .notPlayableAudio: "There is nothing in it that this app can play."
            case .unreadable: "It may be damaged, or not be a music file."
            }
        }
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
        } catch AVError.unknown {
            // It says this of a file that is not music, and of one that is not
            // there, with only a number to tell them apart.
            result = .failure(Self.errorReaching(url) ?? Problem.unreadable)
        } catch {
            result = .failure(error)
        }
        guard thisOpen == opens else { throw CancellationError() }

        guard let duration = try result.get() else { throw Problem.notPlayableAudio }
        closeFile()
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

    public func close() async {
        closeFile()
    }

    private static func errorReaching(_ url: URL) -> (any Error)? {
        do {
            _ = try url.checkResourceIsReachable()
            return nil
        } catch {
            return error
        }
    }

    private func closeFile() {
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
            let center = NotificationCenter.default
            notifications = [
                center.addObserver(
                    forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: nil
                ) { _ in events.yield(.finished) },
                center.addObserver(
                    forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: nil
                ) { notification in
                    let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? any Error
                    events.yield(.failed(reason: reason(for: error)))
                },
            ]
            status = item.observe(\.status) { item, _ in
                if item.status == .failed { events.yield(.failed(reason: reason(for: item.error))) }
            }
        }

        func close() {
            notifications.forEach(NotificationCenter.default.removeObserver)
            status?.invalidate()
            events.finish()
        }
    }
}
