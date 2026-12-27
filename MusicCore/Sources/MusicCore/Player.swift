//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Observation

/// The player as a window shows it: which file is open, and what it is doing.
/// It is on the Main Actor because windows are; the engine need not be.
@MainActor
@Observable
public final class Player {
    public private(set) var status = PlaybackStatus.noFile
    public private(set) var fileName: String?

    public var canPlayOrPause: Bool { status == .playing || status == .paused }

    @ObservationIgnored private let engine: any PlaybackEngine
    @ObservationIgnored private var access: FileAccess?
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var opens = 0

    public init(engine: any PlaybackEngine) {
        self.engine = engine
    }

    /// Opens a file and plays it. Until it is ready, a file that was already
    /// open carries on.
    public func open(_ url: URL) async {
        opens += 1
        let thisOpen = opens
        let access = FileAccess(url)
        let events = try? await engine.open(url)
        // Another file was opened while this one was on its way.
        guard thisOpen == opens else { return }

        listening?.cancel()
        listening = nil
        fileName = url.lastPathComponent
        guard let events else {
            self.access = nil
            status = .couldNotOpen
            return
        }
        self.access = access
        status = .playing
        listening = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { return }
                self?.handle(event)
            }
        }
        await engine.play()
    }

    public func togglePlayPause() async {
        switch status {
        case .playing:
            status = .paused
            await engine.pause()
        case .paused:
            status = .playing
            await engine.play()
        case .noFile, .couldNotOpen, .couldNotPlay:
            break
        }
    }

    private func handle(_ event: PlaybackEvent) {
        switch event {
        case .finished: status = .paused
        case .failed: status = .couldNotPlay
        }
    }
}

/// Holds the sandbox's permission to read a file the user chose, for as long
/// as the file is open.
private final class FileAccess {
    private let url: URL
    private let isScoped: Bool

    init(_ url: URL) {
        self.url = url
        isScoped = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if isScoped { url.stopAccessingSecurityScopedResource() }
    }
}
