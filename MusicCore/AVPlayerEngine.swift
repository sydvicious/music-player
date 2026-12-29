//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AVFoundation
import os

/// What goes wrong in the player, for finding out why playback stopped.
private let log = Logger(subsystem: "com.sydpolk.MyMusicLibrary", category: "engine")

/// Plays files with `AVQueuePlayer`, which belongs to the Main Actor, and so
/// this does too. It is the kind of `AVPlayer` that can be given the next file
/// ahead of time. Giving `AVPlayer` a new file when the last one ends leaves
/// about 140 milliseconds of silence.
@MainActor
public final class AVPlayerEngine: PlaybackEngine {
    private enum Problem: LocalizedError {
        case notPlayableAudio
        case unreadable
        case cutOff

        var errorDescription: String? {
            switch self {
            case .notPlayableAudio: "There is nothing in it that this app can play."
            case .unreadable: "It may be damaged, or not be a music file."
            case .cutOff: "The rest of it could not be read from its drive."
            }
        }
    }

    /// A file with everything known that is needed to play it.
    private struct LoadedFile {
        /// The name of the file, for the log.
        let name: String
        let asset: AVURLAsset
        let duration: TimeInterval
        /// What reads it ahead, if it is on a slow drive.
        let buffer: BufferedFile?
    }

    /// The file to follow the open one.
    private struct NextFile {
        let url: URL
        let loading: Task<LoadedFile, any Error>
        /// Nothing until it has loaded.
        var file: LoadedFile?
        /// Nothing unless the player is to go on to it by itself.
        var item: AVPlayerItem?
    }

    private let player = AVQueuePlayer()
    private var next: NextFile?
    private var current: OpenFile?
    /// True once the open file has ended, or was sent to its end. The player is
    /// not to go on by itself from there.
    private var isAtEnd = false
    private var watching: [NSKeyValueObservation] = []
    /// The bytes of a file, if it has to be read ahead of the player.
    private let bytesToBuffer: @Sendable (URL) throws -> (any ByteSource)?
    /// How many times `open` has been called, to tell the latest call from one
    /// that it overtook.
    private var opens = 0

    public convenience init() {
        self.init { url in
            // One that is in the cloud has been downloaded by now.
            let values = try url.resourceValues(forKeys: [.volumeIsLocalKey])
            return values.volumeIsLocal == false ? try DiskBytes(url) : nil
        }
    }

    init(bytesToBuffer: @escaping @Sendable (URL) throws -> (any ByteSource)?) {
        self.bytesToBuffer = bytesToBuffer
        player.actionAtItemEnd = .pause
        // These may be called on any thread, so they only pass the news on.
        watching = [
            player.observe(\.currentItem) { [weak self] _, _ in
                Task { @MainActor in self?.goOnIfPlayerDid() }
            },
            player.observe(\.timeControlStatus) { [weak self] _, _ in
                Task { @MainActor in self?.sayIfBuffering() }
            },
            player.observe(\.reasonForWaitingToPlay) { [weak self] _, _ in
                Task { @MainActor in self?.sayIfBuffering() }
            },
        ]
    }

    private func sayIfBuffering() {
        let isBuffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            && player.reasonForWaitingToPlay == .toMinimizeStalls
        guard let current else { return }
        // The player would wait for ever. It plays what it has first.
        if isBuffering, current.file.buffer?.state == .failed {
            current.events.yield(.failed(reason: reason(for: Problem.cutOff)))
            return
        }
        guard current.isBuffering != isBuffering else { return }
        current.isBuffering = isBuffering
        current.events.yield(.buffering(isBuffering))
    }

    public func open(_ url: URL) async throws -> PlayableFile {
        opens += 1
        let thisOpen = opens
        let result: Result<LoadedFile, any Error>
        // It may still be waiting for its turn, and now its turn has come.
        if let next, next.url == url, isDoneReading, case .success(let file) = await next.loading.result {
            result = .success(file)
        } else {
            result = await Task { try await load(url) }.result
        }
        guard thisOpen == opens else { throw CancellationError() }

        let loaded = try result.get()
        if next?.url == url {
            next?.loading.cancel()
            unqueueNext()
            next = nil
        }
        closeFile()
        let (events, continuation) = AsyncStream.makeStream(of: PlaybackEvent.self)
        let item = AVPlayerItem(asset: loaded.asset)
        startFile(item, loaded, events: continuation)
        player.insert(item, after: nil)
        queueNext()
        return PlayableFile(duration: loaded.duration, events: events)
    }

    private func startFile(
        _ item: AVPlayerItem, _ file: LoadedFile, events: AsyncStream<PlaybackEvent>.Continuation
    ) {
        isAtEnd = false
        current = OpenFile(item: item, file: file, events: events) { [weak self] in
            Task { @MainActor in self?.reachEnd(of: item) }
        }
    }

    public func prepare(_ url: URL?) async {
        unqueueNext()
        next?.loading.cancel()
        next = nil
        guard let url else { return }
        let loading = Task {
            // What is playing needs the drive more.
            while !isDoneReading { try await Task.sleep(for: .milliseconds(100)) }
            return try await load(url)
        }
        next = NextFile(url: url, loading: loading)
        let result = await loading.result
        // Another may have taken its place while it loaded.
        guard next?.loading == loading, case .success(let file) = result else { return }
        next?.file = file
        queueNext()
    }

    /// Whether the open file needs no more from its drive.
    private var isDoneReading: Bool { current?.file.buffer?.state != .reading }

    /// Lets the player go on to the next file by itself.
    private func queueNext() {
        guard let current, !isAtEnd, let file = next?.file, next?.item == nil else { return }
        let item = AVPlayerItem(asset: file.asset)
        guard player.canInsert(item, after: current.item) else { return }
        player.insert(item, after: current.item)
        player.actionAtItemEnd = .advance
        next?.item = item
    }

    /// Has the player stop at the end of the open file. The next one stays ready.
    private func unqueueNext() {
        player.actionAtItemEnd = .pause
        guard let item = next?.item else { return }
        next?.item = nil
        player.remove(item)
    }

    private func goOnIfPlayerDid() {
        guard let last = current, let next, let item = next.item, let file = next.file,
              player.currentItem === item else { return }
        last.stopWatching()
        player.actionAtItemEnd = .pause
        self.next = nil
        last.events.yield(.wentOn(to: next.url, duration: file.duration))
        startFile(item, file, events: last.events)
        sayIfBuffering()
    }

    private func reachEnd(of item: AVPlayerItem) {
        goOnIfPlayerDid()
        guard let current, current.item === item else { return }
        // With another file to go on to, the player is about to do that, unless it
        // had stopped before it was given one.
        guard next?.item == nil || player.rate == 0 else { return }
        isAtEnd = true
        unqueueNext()
        current.events.yield(.finished)
    }

    private func load(_ url: URL) async throws -> LoadedFile {
        try await Self.load(url, bytesToBuffer) { [weak self] in
            Task { @MainActor in self?.sayIfBuffering() }
        }
    }

    @concurrent
    private static func load(
        _ url: URL, _ bytesToBuffer: @Sendable (URL) throws -> (any ByteSource)?,
        whenCutOff: @escaping @Sendable () -> Void
    ) async throws -> LoadedFile {
        let buffer: BufferedFile?
        do {
            buffer = try bytesToBuffer(url).map { try BufferedFile($0, for: url, whenFailed: whenCutOff) }
        } catch {
            throw errorReaching(url) ?? error
        }
        // Without this, the duration of some MP3s is only a guess.
        let asset = buffer?.asset
            ?? AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        do {
            let isPlayable = try await asset.load(.isPlayable)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            let duration = try await asset.load(.duration)
            guard isPlayable, !audio.isEmpty else { throw Problem.notPlayableAudio }
            return LoadedFile(
                name: url.lastPathComponent, asset: asset, duration: duration.isNumeric ? duration.seconds : 0,
                buffer: buffer)
        } catch AVError.unknown {
            // It says this of a file that is not music, and of one that is not
            // there, with only a number to tell them apart.
            throw errorReaching(url) ?? Problem.unreadable
        }
    }

    public func play() async {
        guard current != nil else { return }
        player.play()
    }

    public func pause() async {
        player.pause()
    }

    public func setVolume(_ volume: Double) async {
        player.volume = Float(volume)
    }

    public func position() async -> TimeInterval {
        let time = player.currentTime()
        return time.isNumeric ? time.seconds : 0
    }

    public func seek(to position: TimeInterval) async {
        guard let current else { return }
        isAtEnd = current.file.duration > 0 && position >= current.file.duration
        if isAtEnd { unqueueNext() } else { queueNext() }
        let time = CMTime(seconds: position, preferredTimescale: 90_000)
        _ = await current.item.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    public func close() async {
        closeFile()
        next = nil
    }

    private nonisolated static func errorReaching(_ url: URL) -> (any Error)? {
        do {
            _ = try url.checkResourceIsReachable()
            return nil
        } catch {
            return error
        }
    }

    private func closeFile() {
        player.pause()
        unqueueNext()
        player.removeAllItems()
        current?.stopWatching()
        current?.file.buffer?.stop()
        current?.events.finish()
        current = nil
    }

    /// The item being played, and what is listening to it.
    ///
    /// **AVFoundation may call these observers on any thread.** They only pass
    /// news on, which is safe from anywhere, and touch nothing that belongs
    /// to the Main Actor.
    private final class OpenFile {
        let item: AVPlayerItem
        let file: LoadedFile
        let events: AsyncStream<PlaybackEvent>.Continuation
        /// Whether the player was last said to be waiting for more of it.
        var isBuffering = false
        private var notifications: [any NSObjectProtocol] = []
        private var status: NSKeyValueObservation?

        init(
            item: AVPlayerItem, file: LoadedFile,
            events: AsyncStream<PlaybackEvent>.Continuation, reachedEnd: @escaping @Sendable () -> Void
        ) {
            self.item = item
            self.file = file
            self.events = events
            let center = NotificationCenter.default
            notifications = [
                center.addObserver(
                    forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: nil
                ) { _ in reachedEnd() },
                center.addObserver(
                    forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: nil
                ) { notification in
                    let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? any Error
                    log.notice("\(file.name, privacy: .public) failed to play to its end: \(String(describing: error), privacy: .public)")
                    events.yield(.failed(reason: reason(for: error)))
                },
                // Only for the log.
                center.addObserver(
                    forName: AVPlayerItem.playbackStalledNotification, object: item, queue: nil
                ) { notification in
                    guard let item = notification.object as? AVPlayerItem else { return }
                    let time = item.currentTime()
                    let loaded = item.loadedTimeRanges.map(\.timeRangeValue)
                        .map { "\(Int($0.start.seconds))–\(Int($0.end.seconds)) s" }.joined(separator: ", ")
                    log.notice("\(file.name, privacy: .public) stalled at \(time.isNumeric ? time.seconds : -1). The player has [\(loaded, privacy: .public)]")
                },
                center.addObserver(
                    forName: AVPlayerItem.newErrorLogEntryNotification, object: item, queue: nil
                ) { _ in log.notice("\(file.name, privacy: .public) has a new entry in the player's error log") },
            ]
            // It may have failed already, while it was the next one.
            status = item.observe(\.status, options: .initial) { item, _ in
                if item.status == .failed {
                    log.notice("The item of \(file.name, privacy: .public) failed: \(String(describing: item.error), privacy: .public)")
                    events.yield(.failed(reason: reason(for: item.error)))
                }
            }
        }

        func stopWatching() {
            notifications.forEach(NotificationCenter.default.removeObserver)
            status?.invalidate()
        }
    }
}
