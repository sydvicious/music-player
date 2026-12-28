//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Testing

@testable import MusicCore

/// Which part of a file is read next. The file has 100 bytes, read 10 at a time.
struct ReadPlanTests {
    private var plan = ReadPlan(size: 100, blockSize: 10)

    private mutating func readNext(wanted: Range<Int>...) -> Range<Int>? {
        guard let block = plan.next(wanted: wanted) else { return nil }
        plan.finish(block)
        return block
    }

    @Test mutating func readsStraightThrough() {
        #expect((0..<10).map { _ in readNext() } == (0..<10).map { $0 * 10..<$0 * 10 + 10 })
        #expect(plan.isFinished)
        #expect(readNext() == nil)
    }

    @Test mutating func endsWithTheFile() {
        plan = ReadPlan(size: 15, blockSize: 10)
        #expect(readNext() == 0..<10)
        #expect(readNext() == 10..<15)
        #expect(plan.isFinished)
    }

    @Test mutating func hasNothingToReadInAnEmptyFile() {
        plan = ReadPlan(size: 0, blockSize: 10)
        #expect(plan.isFinished)
        #expect(readNext() == nil)
    }

    @Test mutating func readsWhatIsWantedFirst() {
        _ = readNext()
        #expect(readNext(wanted: 50..<100) == 50..<60)
        #expect(readNext(wanted: 50..<100) == 60..<70)
        // It goes on from there, and then fills in what it left out.
        #expect(readNext() == 70..<80)
        #expect(readNext() == 80..<90)
        #expect(readNext() == 90..<100)
        #expect(readNext() == 10..<20)
    }

    /// The player looks at the end of a file while it asks for all of it.
    @Test mutating func readsTheShortestThingWantedFirst() {
        #expect(readNext(wanted: 0..<100, 95..<100) == 95..<100)
        #expect(readNext(wanted: 0..<100, 95..<100) == 0..<10)
    }

    @Test mutating func readsNothingTwice() {
        _ = readNext(wanted: 15..<20)
        #expect(readNext(wanted: 0..<30) == 0..<10)
        #expect(readNext(wanted: 0..<30) == 10..<15)
        #expect(readNext(wanted: 0..<30) == 25..<35)
    }

    @Test mutating func knowsHowMuchThereIsFromAPlace() {
        _ = readNext()
        _ = readNext()
        #expect(plan.finished(from: 5, upTo: 100) == 5..<20)
        #expect(plan.finished(from: 5, upTo: 8) == 5..<8)
        #expect(plan.finished(from: 20, upTo: 100) == nil)
    }
}
