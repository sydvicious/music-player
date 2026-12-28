//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Observation
import os

private let log = Logger(subsystem: "com.sydpolk.MyMusicLibrary", category: "playback")

/// The player as a window shows it: which file is open, what it is doing, and
/// where it is in it. It is on the Main Actor because windows are; the engine
/// need not be.
@MainActor
@Observable
public final class Player {
    public private(set) var status = PlaybackStatus.noFile
    public private(set) var fileName: String?
    /// What went wrong with the last file, until it is dismissed.
    public private(set) var problem: PlaybackProblem?
    /// How long the file is, in seconds, or 0 if there is none.
    public private(set) var duration: TimeInterval = 0
    /// Where it is in the file, in seconds. While it is on its way somewhere,
    /// this is already where it is going.
    public private(set) var position: TimeInterval = 0

    public var canPlayOrPause: Bool { status == .playing || status == .paused }
    public var canSeek: Bool { canPlayOrPause && duration > 0 }

    /// Called when a file has played to its end.
    @ObservationIgnored var whenFinished: (() async -> Void)?
    /// Called when a file that was open could not go on playing.
    @ObservationIgnored var whenFailed: (() -> Void)?

    @ObservationIgnored private let engine: any PlaybackEngine
    @ObservationIgnored private var url: URL?
    /// Where playback left off in each file that has not played to its end.
    @ObservationIgnored private var places: [URL: TimeInterval] = [:]
    @ObservationIgnored private var access: FileAccess?
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var opens = 0
    /// True while the engine is opening a file.
    @ObservationIgnored private var isOpening = false

    /// Where to go next, once the engine has got to where it is going now.
    @ObservationIgnored private var destination: TimeInterval?
    /// True until there is nowhere left to go.
    @ObservationIgnored private var isSeeking = false
    /// True while the engine is going somewhere, and not yet there.
    @ObservationIgnored private var isMoving = false
    /// How many times `seek` has been called, to tell a position read before
    /// one of them from a position read after it.
    @ObservationIgnored private var seeks = 0
    @ObservationIgnored private var isDragging = false
    @ObservationIgnored private var isAtEnd = false

    public init(engine: any PlaybackEngine) {
        self.engine = engine
    }

    /// Opens a file and plays it. Until it is ready, a file that was already
    /// open carries on, and if it cannot be opened, that file stays. A file that
    /// was left before its end picks up where it was left.
    public func open(_ url: URL) async {
        await open([url])
    }

    /// Opens the first of these files that can be opened, and plays it. The
    /// rest are ignored. If none of them can be, the problem is the first one's.
    ///
    /// - Parameters:
    ///   - refused: Called with the index of each file that cannot be opened.
    ///   - opened: Called with the index of the file that was opened, at the
    ///     moment that it takes the place of the one before it.
    public func open(
        _ urls: [URL],
        refused: (Int) -> Void = { _ in },
        opened: (Int) -> Void = { _ in }
    ) async {
        guard !urls.isEmpty else { return }
        opens += 1
        let thisOpen = opens
        isOpening = true
        var firstProblem: PlaybackProblem?
        for (index, url) in urls.enumerated() {
            let access = FileAccess(url)
            let result: Result<PlayableFile, any Error>
            do {
                result = .success(try await engine.open(url))
            } catch {
                result = .failure(error)
            }
            // Another file was opened while this one was on its way.
            guard thisOpen == opens else { return }

            switch result {
            case .success(let file):
                isOpening = false
                opened(index)
                await play(file, at: url, access: access)
                return
            case .failure(let error):
                log.error("Could not open \(url.path(percentEncoded: false), privacy: .public): \(error, privacy: .public)")
                refused(index)
                firstProblem = firstProblem
                    ?? .couldNotOpen(fileName: url.lastPathComponent, reason: reason(for: error))
            }
        }
        isOpening = false
        problem = firstProblem
        // The file that was open may have failed while these were on their way,
        // and been left for one of them to replace.
        if fileName == nil { await engine.close() }
    }

    private func play(_ file: PlayableFile, at url: URL, access: FileAccess) async {
        forgetFile()
        self.access = access
        self.url = url
        fileName = url.lastPathComponent
        duration = file.duration
        status = .playing
        listening = Task { [weak self] in
            for await event in file.events {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
        if let place = places.removeValue(forKey: url), place < duration {
            // It plays once it is there, so that its start is not heard first.
            seek(to: place)
        } else {
            await engine.play()
        }
        follow()
    }

    /// Closes the file, and stops any that is on its way.
    public func close() async {
        opens += 1
        isOpening = false
        forgetFile()
        await engine.close()
    }

    public func dismissProblem() {
        problem = nil
    }

    /// Goes back to having no file open, and remembers where it was in the one
    /// that it had. It does not tell the engine.
    private func forgetFile() {
        if let url { places[url] = isAtEnd || position == 0 ? nil : position }
        url = nil
        listening?.cancel()
        listening = nil
        access = nil
        status = .noFile
        fileName = nil
        duration = 0
        position = 0
        destination = nil
        isDragging = false
        isAtEnd = false
    }

    /// Pauses, or plays from where it is, or from the start if that is the end.
    public func togglePlayPause() async {
        switch status {
        case .playing:
            status = .paused
            await engine.pause()
            await updatePosition()
        case .paused:
            status = .playing
            if isAtEnd {
                isAtEnd = false
                position = 0
                await engine.seek(to: 0)
            }
            await engine.play()
            follow()
        case .noFile, .noFilePlaying:
            break
        }
    }

    // MARK: Going somewhere else in the file

    /// Goes to a place in the file, in seconds from its start. It can be called
    /// faster than the engine can move, as a drag does: the engine then goes to
    /// the latest place, and skips those in between.
    public func seek(to position: TimeInterval) {
        guard canSeek else { return }
        let place = min(max(0, position), duration)
        self.position = place
        isAtEnd = place >= duration
        destination = place
        seeks += 1
        guard !isSeeking else { return }
        isSeeking = true
        Task { await goToDestination() }
    }

    /// While the slider is being dragged, reaching the end of the file does not
    /// pause it, so that it plays on if the slider is dragged back.
    public func beginDragging() {
        isDragging = true
    }

    public func endDragging() {
        isDragging = false
        if isAtEnd, !isSeeking { Task { await stopAtEnd() } }
    }

    private func goToDestination() async {
        while let place = destination {
            destination = nil
            isMoving = true
            await engine.seek(to: place)
            isMoving = false
            // The engine has stopped by itself if it was at the end.
            if status == .playing, !isAtEnd { await engine.play() }
            await beHeard(at: place)
        }
        isSeeking = false
        if isAtEnd, !isDragging { await stopAtEnd() }
    }

    /// Waits, during a drag, until a moment of music has been heard at a place.
    ///
    /// An engine is silent for a while after it moves: `AVPlayer` for about 85
    /// milliseconds. A drag asks for the next place sooner than that, and going
    /// there at once would leave the whole drag silent. So this waits for the
    /// music and not for a fixed time, which would suit only one engine.
    private func beHeard(at place: TimeInterval) async {
        let enough: TimeInterval = 0.15
        // The music may never move, on a network disk for example.
        let latest = ContinuousClock.now + .seconds(1)
        while isDragging, status == .playing, !isAtEnd, ContinuousClock.now < latest {
            guard await engine.position() < place + enough else { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func stopAtEnd() async {
        guard isAtEnd, status == .playing else { return }
        status = .paused
        await engine.pause()
        // Not in this task, which may be the one that listens to the file, and
        // which is cancelled when another file takes its place.
        if let whenFinished { Task { await whenFinished() } }
    }

    // MARK: Following the engine

    private func handle(_ event: PlaybackEvent) async {
        switch event {
        case .finished:
            // On its way somewhere else, it will play on from there.
            guard !isMoving, destination == nil else { return }
            isAtEnd = true
            position = duration
            if !isDragging { await stopAtEnd() }
        case .failed(let reason):
            guard let fileName, let url else { return }
            log.error("Could not play \(url.path(percentEncoded: false), privacy: .public): \(reason, privacy: .public)")
            forgetFile()
            status = .noFilePlaying
            problem = .couldNotPlay(fileName: fileName, reason: reason)
            whenFailed?()
            // If another file is on its way, it takes this one's place, and
            // closing now might close that one instead.
            if !isOpening { await engine.close() }
        }
    }

    /// Keeps the position up to date for as long as the file plays.
    private func follow() {
        following?.cancel()
        following = Task { [weak self] in
            while !Task.isCancelled, self?.status == .playing {
                await self?.updatePosition()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func updatePosition() async {
        guard !isSeeking, !isAtEnd else { return }
        let (thisOpen, thisSeek) = (opens, seeks)
        let position = await engine.position()
        guard thisOpen == opens, thisSeek == seeks, !isAtEnd else { return }
        self.position = min(position, duration > 0 ? duration : position)
    }
}
