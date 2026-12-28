//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AppKit
import MusicCore

/// The headings of a table, with room for bigger text. The system's are always as
/// high as the usual size needs, and draw a line through anything bigger.
final class TableHeadings: NSTableHeaderView {
    private static let usualHeight: CGFloat = 28

    /// Gives a table headings that are high enough. SwiftUI's own are replaced only
    /// when they are too small.
    static func fit(_ table: NSTableView, to size: TextSize) {
        guard let current = table.headerView, let scrollView = table.enclosingScrollView else { return }
        // Headings have the same text as the list, with the same space around it.
        let text = NSFont.preferredFont(forTextStyle: .body).pointSize
        let height = usualHeight + max(0, (1.25 * (size.points(text) - text)).rounded())
        let growth = height - current.frame.height
        guard growth != 0 else { return }
        var frame = current.frame
        frame.size.height = height
        if current is TableHeadings {
            current.frame = frame
        } else {
            table.headerView = TableHeadings(frame: frame)
        }
        scrollView.tile()
        // The headings cover the top of the list, so it moves along with them.
        let clip = scrollView.contentView
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: clip.bounds.minY - growth))
        scrollView.reflectScrolledClipView(clip)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let tableView, frame.height > Self.usualHeight else { return super.draw(dirtyRect) }
        let sorting = tableView.sortDescriptors.first
        for (index, column) in tableView.tableColumns.enumerated() where !column.isHidden {
            var place = headerRect(ofColumn: index)
            guard place.intersects(dirtyRect) else { continue }
            NSColor.separatorColor.setFill()
            NSRect(x: place.maxX - 1, y: place.minY + 6, width: 1, height: place.height - 12).fill()
            let cell = column.headerCell
            if let sorting, sorting.key == column.sortDescriptorPrototype?.key {
                cell.drawSortIndicator(withFrame: place, in: self, ascending: sorting.ascending, priority: 0)
                place.size.width = max(0, cell.sortIndicatorRect(forBounds: place).minX - place.minX)
            }
            // It puts the text in the middle of the usual height.
            place.origin.y += (place.height - Self.usualHeight) / 2
            cell.drawInterior(withFrame: place, in: self)
        }
    }
}
