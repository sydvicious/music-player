//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation

/// Does several things at once, and has the rest wait their turn. Reading
/// hundreds of files one after another is slow, and reading them all at once is
/// no faster and leaves nothing for playback.
public actor TaskQueue {
    public enum Priority: Sendable {
        /// What the listener is waiting for, or soon will be. It never waits, and
        /// what is in the background makes room for it.
        case playback
        /// Anything else, first come, first served.
        case background
    }

    /// How many things are done at once. One for each core is a good rule: with
    /// more, reading tags gains little, and less is left for everything else.
    public nonisolated let limit: Int
    private var running = 0
    private var waiting: [(id: Int, turn: CheckedContinuation<Void, any Error>)] = []
    private var lastID = 0

    /// How many things it is doing, and how many wait their turn. For tests, which
    /// would otherwise have to wait a while and hope.
    var counts: (running: Int, waiting: Int) { (running, waiting.count) }

    public init(limit: Int = ProcessInfo.processInfo.activeProcessorCount) {
        self.limit = limit
    }

    /// Does some work when its turn comes, and gives back what came of it. If the
    /// task that asks is canceled before then, the work is never begun.
    public func run<Result: Sendable>(
        _ priority: Priority, _ work: @Sendable @concurrent () async throws -> Result
    ) async throws -> Result {
        if priority == .background { try await waitForTurn() } else { running += 1 }
        defer {
            running -= 1
            startNext()
        }
        return try await work()
    }

    private func waitForTurn() async throws {
        try Task.checkCancellation()
        guard running >= limit || !waiting.isEmpty else {
            running += 1
            return
        }
        lastID += 1
        let id = lastID
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (turn: CheckedContinuation<Void, any Error>) in
                // It may have been canceled just before this.
                if Task.isCancelled { turn.resume(throwing: CancellationError()) } else { waiting.append((id, turn)) }
            }
        } onCancel: {
            Task { await self.giveUp(id) }
        }
    }

    private func giveUp(_ id: Int) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).turn.resume(throwing: CancellationError())
    }

    private func startNext() {
        while running < limit, !waiting.isEmpty {
            running += 1
            waiting.removeFirst().turn.resume()
        }
    }
}
