import AppKit
import MarkdownCore
import Testing

@testable import MarkdownRender

/// Hovering or selecting inline code in a list item must not move the list
/// marker. The marker's x comes from the ornament fragment's first line; a
/// reveal that changes that line's geometry drags the number out of view.
@Suite("List marker hover")
@MainActor
struct ListMarkerHoverTests {
    /// The ornament's frame and the x its marker is actually drawn at.
    private func ornamentGeometry(in view: MarkdownTextView) throws -> (frame: NSRect, markerX: CGFloat) {
        let layout = try #require(view.textLayoutManager)
        layout.ensureLayout(for: layout.documentRange)
        var ornament: ListOrnamentFragment?
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { fragment in
            if let match = fragment as? ListOrnamentFragment {
                ornament = match
                return false
            }
            return true
        }
        let found = try #require(ornament, "the ordered list has an ornament")
        let firstLine = found.textLineFragments.first?.typographicBounds
        return (found.layoutFragmentFrame, found.layoutFragmentFrame.minX + (firstLine?.minX ?? 0))
    }

    @Test func hoveringOrSelectingInlineCodeKeepsTheMarkerInPlace() throws {
        let source = "1. `flip-audio-format` 48→44.1→48 kHz on LG ULTRAFINE and DP UHD HDR\n\n2. Second item.\n"
        let storage = NSTextStorage(string: source)
        let view = MarkdownTextView(
            frame: NSRect(x: 0, y: 0, width: 700, height: 300), storage: storage
        )
        view.mode = .live
        view.update(document: MarkdownParser.parse(source), dirty: .wholesale)
        view.resizeToFitContent()

        let before = try ornamentGeometry(in: view)
        let code = (source as NSString).range(of: "flip-audio-format")
        let caret = NSRange(location: code.location + 2, length: 0)

        view.setSourceSelectedRanges([caret])
        view.handleSelectionChanged(allowTypewriterScrolling: false)
        #expect(try ornamentGeometry(in: view) == before, "the caret reveal moved the marker")

        let caretRect = try #require(view.rect(forOffset: caret.location))
        view.updateHover(at: NSPoint(x: caretRect.midX, y: caretRect.midY))
        #expect(try ornamentGeometry(in: view) == before, "hovering the code moved the marker")
        view.clearHoverState()

        view.setSourceSelectedRanges([code])
        view.handleSelectionChanged(allowTypewriterScrolling: false)
        #expect(try ornamentGeometry(in: view) == before, "selecting the code moved the marker")
    }
}
