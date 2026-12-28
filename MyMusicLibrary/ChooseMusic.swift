//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AppKit
import UniformTypeIdentifiers

/// Asks for music files and folders, any number of each.
///
/// This is AppKit's panel and not SwiftUI's `fileImporter`, which has no room
/// for a checkbox.
///
/// - Returns: What was chosen, or nil if the panel was cancelled.
func chooseMusic() async -> (urls: [URL], includesSubfolders: Bool)? {
    let checkbox = NSButton(checkboxWithTitle: "Include subfolders", target: nil, action: nil)
    checkbox.state = .on
    checkbox.sizeToFit()
    let margin: CGFloat = 12
    let accessory = NSView(frame: checkbox.frame.insetBy(dx: -margin, dy: -margin))
    checkbox.setFrameOrigin(NSPoint(x: margin, y: margin))
    accessory.addSubview(checkbox)

    let panel = NSOpenPanel()
    panel.message = "Choose music files and folders."
    panel.allowedContentTypes = [.audio]
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = true
    panel.accessoryView = accessory
    panel.isAccessoryViewDisclosed = true
    guard await panel.begin() == .OK else { return nil }
    return (panel.urls, checkbox.state == .on)
}
