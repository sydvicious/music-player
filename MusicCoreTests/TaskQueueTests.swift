//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Testing

@testable import MusicCore

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TaskQueueTests {
    /// Work that goes on until a test says that it is done.
    @MainActor
    private final class Work {
        private(set) var started: [String] = []
        private var ending: [String: CheckedContinuation<Void, Never>] = [:]

        func `do`(_ name: String) async {
            started.append(name)
            await withCheckedContinuation { ending[name] = $0 }
        }

        func finish(_ name: String) { ending.removeValue(forKey: name)?.resume() }
        func isDoing(_ name: String) -> Bool { ending[name] != nil }
    }

    private let queue = TaskQueue(limit: 2)
    private let work = Work()

    /// Starts something, and returns once the queue is doing it or has it waiting.
    @discardableResult
    private func start(_ name: String, _ priority: TaskQueue.Priority = .background) async throws -> Task<Void, any Error> {
        let before = await queue.counts
        let task = Task { [queue, work] in try await queue.run(priority) { await work.do(name) } }
        while !work.isDoing(name), await queue.counts.waiting == before.waiting {
            try await Task.sleep(for: .milliseconds(1))
        }
        return task
    }

    @Test func doesAsManyThingsAtOnceAsThereAreCores() {
        #expect(TaskQueue().limit == ProcessInfo.processInfo.activeProcessorCount)
    }

    @Test func givesBackWhatTheWorkMade() async throws {
        #expect(try await queue.run(.background) { 42 } == 42)
        await #expect(throws: CancellationError.self) { try await queue.run(.background) { throw CancellationError() } }
        #expect(try await queue.run(.playback) { 43 } == 43)
    }

    @Test func doesOnlySoManyThingsAtOnceInTheOrderTheyCame() async throws {
        for name in ["A", "B", "C", "D"] { try await start(name) }
        #expect(work.started == ["A", "B"])
        work.finish("B")
        await until { work.isDoing("C") }
        #expect(work.started == ["A", "B", "C"])
        work.finish("A")
        await until { work.isDoing("D") }
        for name in ["C", "D"] { work.finish(name) }
    }

    @Test func playbackDoesNotWait() async throws {
        for name in ["A", "B", "C"] { try await start(name) }
        try await start("Song", .playback)
        #expect(work.isDoing("Song"))
        // The background makes room for it.
        let before = await queue.counts
        work.finish("A")
        while await queue.counts == before { try await Task.sleep(for: .milliseconds(1)) }
        let after = await queue.counts
        #expect(after.running == 2)
        #expect(after.waiting == 1, "C still waits")
        #expect(!work.isDoing("C"))
        work.finish("Song")
        await until { work.isDoing("C") }
        for name in ["B", "C"] { work.finish(name) }
    }

    @Test func neverBeginsWhatWasCanceledWhileItWaited() async throws {
        for name in ["A", "B"] { try await start(name) }
        let canceled = try await start("C")
        try await start("D")
        canceled.cancel()
        await #expect(throws: CancellationError.self) { try await canceled.value }
        work.finish("A")
        await until { work.isDoing("D") }
        #expect(work.started == ["A", "B", "D"])
        for name in ["B", "D"] { work.finish(name) }
    }
}
