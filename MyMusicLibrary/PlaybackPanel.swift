//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import MusicCore
import SwiftUI

/// The top of the window: the buttons in the middle with the volume on the right,
/// and under them what is playing, in a box.
///
/// It takes the place of the title bar, so dragging it moves the window.
struct PlaybackPanel: View {
    let list: PlaybackList
    /// In a wider window, the panel stays in the middle.
    private let maxWidth: CGFloat = 1000

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 16) {
                // As wide as the right, so that the buttons are in the middle of the
                // window. The close, minimize and zoom buttons are here.
                Color.clear.frame(maxWidth: .infinity)
                PlaybackButtons(list: list)
                VolumeSlider(player: list.player)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: maxWidth)
            // This lines them up with the window's own buttons.
            .frame(height: 32)
            NowPlaying(list: list)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator).allowsHitTesting(false) }
                // The text is part of the title bar.
                .gesture(WindowDragGesture())
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
                .frame(maxWidth: maxWidth)
        }
        // The title bar behind it is as wide as the window.
        .frame(maxWidth: .infinity)
        .background {
            Rectangle().fill(.bar)
                .overlay(alignment: .bottom) { Divider() }
                .gesture(WindowDragGesture())
                .allowsWindowActivationEvents(true)
        }
    }
}

private struct PlaybackButtons: View {
    let list: PlaybackList

    var body: some View {
        HStack(spacing: 4) {
            button("Previous", "backward.fill", list.goToPrevious)
                .disabled(!list.canGoToPrevious)
            let isPlaying = list.player.status == .playing
            button(isPlaying ? "Pause" : "Play", isPlaying ? "pause.fill" : "play.fill", list.togglePlayPause)
                .font(.title)
                .disabled(!list.canPlayOrPause)
            button("Next", "forward.fill", list.goToNext)
                .disabled(!list.canGoToNext)
        }
        .font(.title3)
        .buttonStyle(.borderless)
        .fixedSize()
    }

    private func button(_ name: String, _ image: String, _ action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Label(name, systemImage: image)
                .labelStyle(.iconOnly)
                .frame(width: 30, height: 30)
                .contentShape(.rect)
        }
        .help(name)
    }
}

private struct VolumeSlider: View {
    @Bindable var player: Player

    var body: some View {
        Slider(value: $player.volume, in: 0...1) {
            Text("Volume")
        } minimumValueLabel: {
            Image(systemName: "speaker.fill").accessibilityHidden(true)
        } maximumValueLabel: {
            Image(systemName: "speaker.wave.3.fill").accessibilityHidden(true)
        }
        .labelsHidden()
        .controlSize(.small)
        .frame(width: 120)
        .accessibilityValue(player.volume.formatted(.percent.precision(.fractionLength(0))))
        .help("Volume")
    }
}

/// What is playing, and where it is in it.
private struct NowPlaying: View {
    let list: PlaybackList

    var body: some View {
        let lines = list.nowPlaying
        VStack(spacing: 2) {
            ScrollingLine(text: lines.title, style: .title3)
            ScrollingLine(text: lines.artist)
            ScrollingLine(text: lines.album)
            PositionSlider(player: list.player)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

/// A line of text in the middle of its space. If it does not fit, it scrolls
/// slowly from right to left, around and around, with a rest each time it is back
/// at its start. It takes up a line even when it is empty.
private struct ScrollingLine: View {
    let text: String
    var style = NSFont.TextStyle.callout
    @Environment(\.textSize) private var textSize
    @State private var width: CGFloat = 0
    @State private var space: CGFloat = 0

    var body: some View {
        let isTooLong = width > space && space > 0
        let font = Font.scaled(style, textSize)
        Text(text.isEmpty ? " " : text)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .opacity(isTooLong ? 0 : 1)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { space = $0 }
            .background {
                Text(text)
                    .fixedSize()
                    .hidden()
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            }
            .overlay(alignment: .leading) {
                if isTooLong { ScrollingText(text: text, font: font) }
            }
            .clipped()
            .font(font)
            .help(isTooLong ? text : "")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityHidden(text.isEmpty)
    }
}

/// Text that goes around and around. The system moves the layer that it is drawn
/// in, which takes the app no time. SwiftUI's animations draw every frame in the
/// app, and took it 9% of a processor for each line.
private struct ScrollingText: NSViewRepresentable {
    let text: String
    let font: Font

    func makeNSView(context: Context) -> LayerView { LayerView() }
    func updateNSView(_ view: LayerView, context: Context) { view.show(text, font: font) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LayerView, context: Context) -> CGSize? {
        nsView.textSize
    }

    final class LayerView: NSView {
        /// Between the end of the text and its start coming around again.
        private let gap: CGFloat = 60
        /// In points a second.
        private let speed: CGFloat = 30
        /// In seconds, each time it is back at its start.
        private let rest: CGFloat = 3

        private var shown: (text: String, font: Font)?
        private var line: NSView?
        var textSize: CGSize { line?.frame.size ?? .zero }

        func show(_ text: String, font: Font) {
            if let shown, shown == (text, font) { return }
            shown = (text, font)
            line?.removeFromSuperview()
            let line = NSHostingView(rootView: HStack(spacing: gap) {
                Text(text)
                Text(text)
            }.font(font).fixedSize())
            line.wantsLayer = true
            line.frame.size = line.fittingSize
            addSubview(line)
            self.line = line
            scroll()
        }

        /// A layer that leaves its window stops moving.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scroll()
        }

        private func scroll() {
            guard window != nil, let line else { return }
            let distance = (line.frame.width + gap) / 2
            let time = rest + distance / speed
            let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
            animation.values = [0, 0, -distance]
            animation.keyTimes = [0, NSNumber(value: rest / time), 1]
            animation.duration = time
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            line.layer?.add(animation, forKey: "scroll")
        }

        /// Clicks go to the title bar behind it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// It is a view of its own because it changes ten times a second.
private struct PositionSlider: View {
    let player: Player
    @Environment(\.textSize) private var textSize

    var body: some View {
        HStack(spacing: 8) {
            Text(clockTime(player.position))
                .accessibilityLabel("Elapsed time")
                .accessibilityValue(clockTime(player.position))
            Slider(
                value: Binding { player.position } set: { player.seek(to: $0) },
                // A slider needs somewhere to go, even with no file.
                in: 0...max(player.duration, 1)
            ) {
                Text("Position")
            } onEditingChanged: { isDragging in
                if isDragging { player.beginDragging() } else { player.endDragging() }
            }
            .labelsHidden()
            .controlSize(.mini)
            .accessibilityValue(clockTime(player.position))
            .disabled(!player.canSeek)
            // Counting down, as the time on the left counts up.
            Text(clockTimeLeft(at: player.position, of: player.duration))
                .accessibilityLabel("Time left")
                .accessibilityValue(clockTime(max(0, player.duration - player.position)))
        }
        .font(.scaled(.caption1, textSize))
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
    }
}
