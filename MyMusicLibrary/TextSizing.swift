//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AppKit
import MusicCore
import SwiftUI

extension EnvironmentValues {
    /// The app's own setting. macOS keeps its Text Size setting to Apple's apps, and
    /// its text styles are the same size whatever `dynamicTypeSize` says.
    @Entry var textSize = TextSize.actual
}

extension Font {
    /// The font of one of the system's text styles, at the size the user chose.
    static func scaled(_ style: NSFont.TextStyle, _ size: TextSize) -> Font {
        .system(size: size.points(NSFont.preferredFont(forTextStyle: style).pointSize))
    }
}

/// Takes Command-= for Make Text Bigger, which is Command-+ without Shift.
struct PlusWithoutShift: View {
    @Binding var size: TextSize

    var body: some View {
        Button("") { size = size.bigger ?? size }
            .keyboardShortcut("=")
            .hidden()
            .accessibilityHidden(true)
    }
}

/// Items for the View menu, with the usual keys.
struct TextSizeCommands: View {
    @Binding var size: TextSize

    var body: some View {
        Button("Make Text Bigger") { size = size.bigger ?? size }
            .keyboardShortcut("+")
            .disabled(size.bigger == nil)
        Button("Make Text Smaller") { size = size.smaller ?? size }
            .keyboardShortcut("-")
            .disabled(size.smaller == nil)
        Button("Actual Size") { size = .actual }
            .keyboardShortcut("0")
            .disabled(size == .actual)
    }
}
