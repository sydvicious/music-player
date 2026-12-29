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
    public private(set) var status = PlaybackStatus.noFile {
        didSet { if status != .playing { isBuffering = false } }
    }
    /// True while it would be playing, but has to wait for more of the file.
    public private(set) var isBuffering = false
    /// What it is doing, in words.
    public var statusWords: String { isBuffering ? "Buffering" : status.words }
    public private(set) var fileName: String?
    /// What went wrong with the last file, until it is dismissed.
    public private(set) var problem: PlaybackProblem?
    /// How long the file is, in seconds, or 0 if there is none.
    public private(set) var duration: TimeInterval = 0
    /// Where it is in the file, in seconds. While it is on its way somewhere,
    /// this is already where it is going.
    public private(set) var position: TimeInterval = 0

    /// This app's own, from 0 to 1.
    public var volume: Double {
        didSet {
            let limited = min(max(0, volume), 1)
            if volume != limited { volume = limited }
            tellVolume()
        }
    }

    public var canPlayOrPause: Bool { status == .playing || status == .paused }
    public var canSeek: Bool { canPlayOrPause && duration > 0 }

    /// Called when a file has played to its end.
    @ObservationIgnored var whenFinished: (() async -> Void)?
    /// Called when the engine has gone on by itself to the file it was asked to
    /// get ready, at the moment that this shows it. It is given that file.
    @ObservationIgnored var whenWentOn: ((URL) -> Void)?
    /// Called when a file that was open could not go on playing. It gives back
    /// what to do next, which is not done if another file was already on its way.
    @ObservationIgnored var whenFailed: ((URL) -> (() async -> Void))?

    @ObservationIgnored private let engine: any PlaybackEngine
    @ObservationIgnored private var url: URL?
    /// The file that the engine is to go on to by itself.
    @ObservationIgnored private var next: (url: URL, name: String)?
    /// The last file that was to follow the open one. The engine may go on to it in
    /// the moment before it can be told that nothing is to follow any more.
    @ObservationIgnored private var lastNext: (url: URL, name: String)?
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

    public init(engine: any PlaybackEngine, volume: Double = 1) {
        self.engine = engine
        self.volume = min(max(0, volume), 1)
        tellVolume()
    }

    public func turnUp() { volume = ((volume * 10).rounded() + 1) / 10 }
    public func turnDown() { volume = ((volume * 10).rounded() - 1) / 10 }

    private func tellVolume() {
        // Whatever it is by then, so that the last one always counts.
        Task { await engine.setVolume(volume) }
    }

    /// A file that could be opened.
    public struct Candidate: Sendable {
        let name: String
        /// Finds the file, just before it is to be opened.
        let locate: @Sendable () async throws -> URL

        public init(name: String, locate: @escaping @Sendable () async throws -> URL) {
            self.name = name
            self.locate = locate
        }

        public init(_ url: URL) {
            self.init(name: url.lastPathComponent) { url }
        }
    }

    /// Opens a file and plays it. Until it is ready, a file that was already
    /// open carries on, and if it cannot be opened, that file stays.
    public func open(_ url: URL) async {
        await open([Candidate(url)])
    }

    /// Thrown by a candidate that is not to be tried. Nothing is said of it.
    public struct PassedOver: Error {
        public init() {}
    }

    /// Thrown by a candidate so that neither it nor any after it is tried. Nothing is
    /// said of it.
    public struct GaveUp: Error {
        public init() {}
    }

    /// Opens the first of these files that can be opened, and plays it. The
    /// rest are ignored. If any could not be opened before it, or none can be,
    /// the problem is that of the first which is worth an alert.
    ///
    /// - Parameters:
    ///   - place: Where to start in the first file, in seconds from its start, for one
    ///     that was left there. A file that was left at its end starts again.
    ///   - paused: True to open the file and not play it.
    ///   - afterProblem: True if a problem led to this, so that it is not followed
    ///     by another.
    ///   - refused: Called with the index of each file that could not be opened,
    ///     its place, if it was found, and why. It gives back whether that is worth
    ///     an alert, which there is if there has been none.
    ///   - opened: Called with the index of the file that was opened, at the
    ///     moment that it takes the place of the one before it.
    public func open(
        _ candidates: [Candidate],
        at place: TimeInterval = 0,
        paused: Bool = false,
        afterProblem: Bool = false,
        refused: (Int, URL?, any Error) -> Bool = { _, _, _ in true },
        opened: (Int) -> Void = { _ in }
    ) async {
        guard !candidates.isEmpty else { return }
        opens += 1
        let thisOpen = opens
        isOpening = true
        var hasReported = afterProblem
        for (index, candidate) in candidates.enumerated() {
            var url: URL?
            let result: Result<PlayableFile, any Error>
            do {
                let found = try await candidate.locate()
                // Another file was opened while this one was being found.
                guard thisOpen == opens else { return }
                url = found
                result = .success(try await engine.open(found))
            } catch {
                result = .failure(error)
            }
            // Another file was opened while this one was on its way.
            guard thisOpen == opens else { return }

            switch result {
            case .success(let file):
                isOpening = false
                opened(index)
                await play(file, at: url, named: candidate.name, from: index == 0 ? place : 0, paused: paused)
                return
            case .failure(let error):
                if error is GaveUp {
                    isOpening = false
                    if fileName == nil { await engine.close() }
                    return
                }
                if !(error is PassedOver) {
                    let place = url?.path(percentEncoded: false) ?? candidate.name
                    log.error("Could not open \(place, privacy: .public): \(error, privacy: .public)")
                }
                if refused(index, url, error), !hasReported {
                    hasReported = true
                    problem = .couldNotOpen(fileName: candidate.name, reason: reason(for: error))
                }
            }
        }
        isOpening = false
        // The file that was open may have failed while these were on their way,
        // and been left for one of them to replace.
        if fileName == nil { await engine.close() }
    }

    private func play(
        _ file: PlayableFile, at url: URL?, named name: String, from place: TimeInterval, paused: Bool
    ) async {
        forgetFile()
        self.url = url
        fileName = name
        duration = file.duration
        status = paused ? .paused : .playing
        listening = Task { [weak self] in
            for await event in file.events {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
        let thisOpen = opens
        if place > 0, place < duration {
            position = place
            await engine.seek(to: place)
        }
        // It may have been paused or played, or closed, in the meantime.
        guard thisOpen == opens, status == .playing else { return }
        await engine.play()
        follow()
    }

    /// Gets a file ready, so that it follows this one with as little of a gap as
    /// there can be. `nil` is for no file.
    func prepare(_ url: URL?, named name: String = "") async {
        next = url.map { ($0, name) }
        if let next { lastNext = next }
        if !isDragging { await engine.prepare(url) }
    }

    /// Closes the file, and stops any that is on its way.
    public func close() async {
        opens += 1
        isOpening = false
        next = nil
        forgetFile()
        await engine.close()
    }

    public func dismissProblem() {
        problem = nil
    }

    /// Goes back to having no file open. It does not tell the engine.
    private func forgetFile() {
        url = nil
        listening?.cancel()
        listening = nil
        status = .noFile
        fileName = nil
        duration = 0
        position = 0
        destination = nil
        isDragging = false
        isAtEnd = false
        lastNext = nil
    }

    /// Pauses, or plays from where it is, or from the start if that is the end.
    public func togglePlayPause() async {
        switch status {
        case .playing:
            await pause()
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

    /// Pauses, if it is playing.
    func pause() async {
        guard status == .playing else { return }
        status = .paused
        await engine.pause()
        await updatePosition()
    }

    /// Plays the file from its start.
    func restart() async {
        guard canPlayOrPause else { return }
        seek(to: 0)
        if status == .paused { await togglePlayPause() }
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
    /// pause it, so that it plays on if the slider is dragged back. For the same
    /// reason, the engine does not go on to the next file.
    public func beginDragging() {
        isDragging = true
        if next != nil { Task { await engine.prepare(nil) } }
    }

    public func endDragging() {
        isDragging = false
        if let next { Task { await engine.prepare(next.url) } }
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
        case .wentOn(let url, let duration):
            await goOn(to: url, duration: duration)
        case .buffering(let isBuffering):
            self.isBuffering = isBuffering && status == .playing
        case .failed(let reason):
            guard let fileName, let url else { return }
            log.error("Could not play \(url.path(percentEncoded: false), privacy: .public): \(reason, privacy: .public)")
            next = nil
            forgetFile()
            status = .noFilePlaying
            problem = .couldNotPlay(fileName: fileName, reason: reason)
            let goOn = whenFailed?(url)
            // If another file is on its way, it takes this one's place, and
            // closing now might close that one instead.
            guard !isOpening else { return }
            let lastOpen = opens
            await engine.close()
            // Not in this task, which was listening to the file that failed.
            if let goOn, lastOpen == opens { Task { await goOn() } }
        }
    }

    /// Shows the file that the engine is already playing.
    private func goOn(to url: URL, duration: TimeInterval) async {
        // It was sent to the end just before, and what follows is on its way.
        guard !isAtEnd else { return }
        // A position that was asked for before this is one in the last file.
        seeks += 1
        position = 0
        destination = nil
        // With nothing to follow, it went on before it could be told so, and that
        // file is the one that is playing.
        guard let file = next ?? lastNext, file.url == url else {
            log.notice("The engine went on to \(url.lastPathComponent, privacy: .public), and \(self.next?.name ?? "nothing", privacy: .public) was to follow, so that is opened instead")
            // What is to follow changed at the last moment, so that is opened.
            isAtEnd = true
            await stopAtEnd()
            return
        }
        next = nil
        lastNext = nil
        self.url = url
        fileName = file.name
        self.duration = duration
        isDragging = false
        isBuffering = false
        whenWentOn?(url)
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
