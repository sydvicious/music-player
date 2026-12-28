//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation

/// Decides which part of a file to read next, so that all of it is read once,
/// straight through where it can be, and what is wanted now comes first.
struct ReadPlan {
    private let size: Int
    private let blockSize: Int
    private var finished = IndexSet()
    /// Where the last block ended.
    private var place = 0

    init(size: Int, blockSize: Int) {
        self.size = size
        self.blockSize = blockSize
    }

    var isFinished: Bool { finished.count == size }

    /// The next block to read, or nil if there is nothing left.
    ///
    /// What is wanted with the least left to read comes first. A player may ask
    /// for a whole file, and for a little of its end, at the same time.
    func next(wanted: [Range<Int>]) -> Range<Int>? {
        let starts = wanted.compactMap { range in
            firstUnread(from: range.lowerBound).flatMap { $0 < range.upperBound ? ($0, range.upperBound - $0) : nil }
        }
        let start = starts.min { $0.1 < $1.1 }?.0 ?? firstUnread(from: place) ?? firstUnread(from: 0)
        guard let start else { return nil }
        let end = min(start + blockSize, size)
        return start..<(finished.integerGreaterThanOrEqualTo(start).map { min($0, end) } ?? end)
    }

    mutating func finish(_ block: Range<Int>) {
        finished.insert(integersIn: block)
        place = block.upperBound
    }

    /// What has been read from a place on, without a gap. Nil if that is nothing.
    func finished(from start: Int, upTo end: Int) -> Range<Int>? {
        guard start < end, let run = finished.rangeView(of: start..<end).first, run.lowerBound == start else {
            return nil
        }
        return run
    }

    private func firstUnread(from start: Int) -> Int? {
        guard start < size else { return nil }
        guard let run = finished(from: start, upTo: size) else { return start }
        return run.upperBound < size ? run.upperBound : nil
    }
}
