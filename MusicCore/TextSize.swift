//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

/// How big the app's text is, where the system has no setting that apps can follow.
/// Its raw value is a percentage of the usual size.
public struct TextSize: RawRepresentable, Hashable, Sendable {
    private static let steps = [85, 100, 115, 130, 150, 175, 200]

    public static let actual = TextSize(step: 1)

    private let step: Int

    private init(step: Int) { self.step = step }

    /// Nil if it is not one of the sizes that there are.
    public init?(rawValue: Int) {
        guard let step = Self.steps.firstIndex(of: rawValue) else { return nil }
        self.step = step
    }

    public var rawValue: Int { Self.steps[step] }

    /// Nil at the biggest size.
    public var bigger: TextSize? { step + 1 < Self.steps.count ? TextSize(step: step + 1) : nil }

    /// Nil at the smallest size.
    public var smaller: TextSize? { step > 0 ? TextSize(step: step - 1) : nil }

    /// What a size in points comes to.
    public func points(_ usual: Double) -> Double { usual * Double(rawValue) / 100 }
}
