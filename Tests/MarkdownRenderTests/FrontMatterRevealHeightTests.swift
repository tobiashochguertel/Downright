import AppKit
import MarkdownCore
import Testing
@testable import MarkdownRender

@Suite(.serialized)
@MainActor
struct FrontMatterRevealHeightTests {
    private func drainMainQueue() async {
        for _ in 0..<4 {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    private func fragment(at sourceOffset: Int, in view: MarkdownTextView) throws -> NSTextLayoutFragment {
        let layout = try #require(view.textLayoutManager)
        let content = try #require(layout.textContentManager)
        let offset = view.currentDisplayMap.textKitOffset(forSource: sourceOffset)
        let location = try #require(content.location(content.documentRange.location, offsetBy: offset))
        layout.ensureLayout(for: NSTextRange(location: location))
        return try #require(layout.textLayoutFragment(for: location))
    }

    @Test func revealingTallFrontMatterResizesTheDocumentAndActiveFragment() async throws {
        let nested = (0..<60).map { "    field\($0): value\($0)" }.joined(separator: "\n")
        let source = """
        ---
        title: Demo
        authors:
          - name: Alice
        \(nested)
        ---

        # Body

        Paragraph.
        """
        let document = MarkdownParser.parse(source)
        let storage = NSTextStorage(string: source)
        let container = MarkdownContainerView(storage: storage)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.contentView = container
        window.layoutIfNeeded()
        let view = container.textView
        view.update(document: document, dirty: .wholesale)
        view.resizeToFitContent()

        let initialHeight = view.frame.height
        #expect(try fragment(at: 0, in: view) is FrontMatterFragment)

        let caretSource = (source as NSString).range(of: "field30").location
        let caretTextKit = view.currentDisplayMap.textKitOffset(forSource: caretSource)
        view.setSelectedRange(NSRange(location: caretTextKit, length: 0))
        view.handleSelectionChanged()
        await drainMainQueue()

        #expect(try fragment(at: 0, in: view) is ProseFragment)
        #expect(view.frame.height > initialHeight, "revealing tall front matter must grow the document frame")
        let revealedHeight = view.frame.height
        let used = try #require(view.textLayoutManager?.usageBoundsForTextContainer)
        #expect(view.frame.height >= used.maxY + view.textContainerInset.height,
                "the revealed front matter lines must fit inside the document frame")

        let bodySource = (source as NSString).range(of: "Paragraph.").location
        let bodyTextKit = view.currentDisplayMap.textKitOffset(forSource: bodySource)
        view.setSelectedRange(NSRange(location: bodyTextKit, length: 0))
        view.handleSelectionChanged()
        await drainMainQueue()

        #expect(try fragment(at: 0, in: view) is FrontMatterFragment)
        view.resizeToFitContent()
        // The shrink repair can be deferred one main-queue turn when the view
        // was bottom-pinned; drain it so the assertion observes the settled
        // document height.
        await drainMainQueue()
        #expect(view.frame.height < revealedHeight,
                "the card restored after leaving the block must fit in a shorter frame")
    }
}
