//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Testing

@testable import MusicCore

struct TextSizeTests {
    @Test func startsAtTheActualSize() {
        #expect(TextSize.actual.rawValue == 100)
        #expect(TextSize.actual.points(13) == 13)
    }

    @Test func goesUpAndDownOneStepAtATime() throws {
        let bigger = try #require(TextSize.actual.bigger)
        #expect(bigger.points(13) > 13)
        #expect(bigger.smaller == .actual)
        let smaller = try #require(TextSize.actual.smaller)
        #expect(smaller.points(13) < 13)
        #expect(smaller.bigger == .actual)
    }

    /// Not as big as on iOS, which goes to three times the usual size.
    @Test func hasASmallestAndABiggest() {
        let up = Array(sequence(first: TextSize.actual, next: \.bigger))
        #expect(up.last?.rawValue == 200)
        let down = Array(sequence(first: TextSize.actual, next: \.smaller))
        #expect(down.last.map { $0.points(10) >= 8 } == true)
    }

    /// Every step can be seen, even in the smallest text.
    @Test func everyStepChangesEveryText() throws {
        let smallest = try #require(Array(sequence(first: TextSize.actual, next: \.smaller)).last)
        for size in sequence(first: smallest, next: \.bigger) {
            guard let bigger = size.bigger else { break }
            for points in [10.0, 12, 13, 15] { #expect(bigger.points(points) > size.points(points)) }
        }
    }

    @Test func comesBackFromWhatWasSaved() throws {
        let bigger = try #require(TextSize.actual.bigger)
        #expect(TextSize(rawValue: bigger.rawValue) == bigger)
        #expect(TextSize(rawValue: 0) == nil)
        #expect(TextSize(rawValue: 101) == nil)
    }
}
