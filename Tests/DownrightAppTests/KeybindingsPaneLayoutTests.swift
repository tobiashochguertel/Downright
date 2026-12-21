import AppKit
import Testing

@testable import DownrightApp

/// The Keys pane is the Settings window's largest surface: the shortcut table
/// must adopt the tab's width and height instead of keeping its column widths.
@Suite("Keys pane layout", .serialized)
@MainActor
struct KeybindingsPaneLayoutTests {
    private func firstDescendant<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        for subview in view.subviews {
            if let match = subview as? T { return match }
            if let match = firstDescendant(type, in: subview) { return match }
        }
        return nil
    }

    @Test(arguments: [CGFloat(680), 900, 1200])
    func theTableFillsThePane(width: CGFloat) throws {
        let pane = KeybindingsPane()
        _ = pane.view
        pane.view.frame = NSRect(x: 0, y: 0, width: width, height: 640)
        pane.view.layoutSubtreeIfNeeded()

        let scroll = try #require(firstDescendant(NSScrollView.self, in: pane.view))
        #expect(abs(scroll.frame.width - (width - 32)) < 1)
        #expect(abs(scroll.frame.height - (640 - 86)) < 1)
        #expect(!scroll.hasHorizontalScroller, "the columns share the width instead of overflowing")

        let table = try #require(scroll.documentView as? NSTableView)
        #expect(table.columnAutoresizingStyle == .uniformColumnAutoresizingStyle,
                "the columns must be allowed to share the window width")
    }
}
