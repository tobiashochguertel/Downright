import AppKit
import MarkdownCore
import Testing

@testable import MarkdownRender

/// A parenthesized inline code span must read as one code span - code face,
/// pill and hidden backticks - with the caret inside it, wherever the
/// paragraph sits. The reported document put it after a code block, and the
/// earlier marker reveal left the backticks visible without the pill.
@Suite("Inline code reveal")
@MainActor
struct InlineCodeRevealTests {
    private static let sentence = "Requires a working Xcode toolchain ( `xcrun --find swiftc` )."

    private func makeView(_ source: String) -> (MarkdownTextView, NSTextStorage) {
        let storage = NSTextStorage(string: source)
        let view = MarkdownTextView(
            frame: NSRect(x: 0, y: 0, width: 720, height: 320), storage: storage
        )
        view.mode = .live
        view.update(document: MarkdownParser.parse(source), dirty: .wholesale)
        return (view, storage)
    }

    private func bandCount(in view: MarkdownTextView) -> Int {
        guard let layout = view.textLayoutManager else { return 0 }
        layout.ensureLayout(for: layout.documentRange)
        var count = 0
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { fragment in
            count += fragment.inlineCodePillBands(
                at: fragment.layoutFragmentFrame.origin,
                padX: view.styleSheet.inlineCodePadding
            ).count
            return true
        }
        return count
    }

    @Test(arguments: [
        "Requires a working Xcode toolchain ( `xcrun --find swiftc` ).\n",
        "```bash\necho hi\n```\n\nRequires a working Xcode toolchain ( `xcrun --find swiftc` ).\n",
        "| a | b |\n|---|---|\n| 1 | 2 |\n\nRequires a working Xcode toolchain ( `xcrun --find swiftc` ).\n",
    ])
    func theCodeSpanStaysWholeWithTheCaretInside(source: String) throws {
        let (view, storage) = makeView(source)
        let ns = source as NSString
        let content = ns.range(of: "xcrun --find swiftc")
        let openingTick = content.location - 1
        let closingTick = content.upperBound
        #expect(ns.substring(with: NSRange(location: openingTick, length: 1)) == "`")
        #expect(ns.substring(with: NSRange(location: closingTick, length: 1)) == "`")

        view.setSourceSelectedRanges([NSRange(location: content.location + 2, length: 0)])
        view.handleSelectionChanged(allowTypewriterScrolling: false)

        #expect(storage.attribute(.drInlineCode, at: content.location, effectiveRange: nil) != nil,
                "the code content keeps its inline-code styling")
        #expect(storage.attribute(.drHidden, at: openingTick, effectiveRange: nil) != nil,
                "the opening backtick stays hidden at the caret")
        #expect(storage.attribute(.drHidden, at: closingTick, effectiveRange: nil) != nil,
                "the closing backtick stays hidden at the caret")
        #expect(bandCount(in: view) == 1, "the span paints one pill")
    }
}
