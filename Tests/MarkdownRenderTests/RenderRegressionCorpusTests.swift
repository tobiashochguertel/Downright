import AppKit
import MarkdownCore
import Testing

@testable import MarkdownRender

/// The documents behind reported rendering defects, kept together so each fix
/// has one replayable fixture.
///
/// Add a case by copying the reported Markdown into a test and asserting an
/// invariant (geometry, attribute ownership, one control per object) rather
/// than only a screenshot. See ADR 0002.
@Suite("Render regression corpus", .serialized)
@MainActor
struct RenderRegressionCorpusTests {
    private func makeView(_ source: String) -> (MarkdownTextView, NSTextStorage) {
        let storage = NSTextStorage(string: source)
        let view = MarkdownTextView(
            frame: NSRect(x: 0, y: 0, width: 720, height: 320), storage: storage
        )
        view.mode = .live
        view.update(document: MarkdownParser.parse(source), dirty: .wholesale)
        view.resizeToFitContent()
        return (view, storage)
    }

    /// Every pill must stay inside the line box that produced it.
    private func pillBandsStayInsideTheirLine(_ view: MarkdownTextView) throws {
        let layout = try #require(view.textLayoutManager)
        layout.ensureLayout(for: layout.documentRange)
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { fragment in
            let lines = fragment.textLineFragments
            for band in fragment.inlineCodePillBands(
                at: fragment.layoutFragmentFrame.origin,
                padX: view.styleSheet.inlineCodePadding
            ) {
                let line = lines.first { $0.typographicBounds.intersects(band) }
                guard let bounds = line?.typographicBounds else { continue }
                #expect(band.minY >= bounds.minY - 0.5, "pill starts above its line")
                #expect(band.maxY <= bounds.maxY + 0.5, "pill overflows its line")
            }
            return true
        }
    }

    @Test func aHeadingWithABarePathAndACodeSpan() throws {
        let source = "## flip-audio-format.swift → `~/.local/bin/flip-audio-format`\n"
        let (view, storage) = makeView(source)
        let ns = source as NSString
        let bare = ns.range(of: "flip-audio-format.swift")
        let code = ns.range(of: "~/.local/bin/flip-audio-format")

        #expect(storage.attribute(.drInlineCode, at: bare.location, effectiveRange: nil) == nil)
        #expect(storage.attribute(.drInlineCode, at: code.location, effectiveRange: nil) != nil)
        try pillBandsStayInsideTheirLine(view)
    }

    @Test func parenthesizedCodeAfterATable() throws {
        let source = "| a | b |\n|---|---|\n| 1 | 2 |\n\nRequires a working Xcode toolchain ( `xcrun --find swiftc` ).\n"
        let (view, storage) = makeView(source)
        let ns = source as NSString
        let content = ns.range(of: "xcrun --find swiftc")
        view.setSourceSelectedRanges([NSRange(location: content.location + 2, length: 0)])
        view.handleSelectionChanged(allowTypewriterScrolling: false)

        #expect(storage.attribute(.drInlineCode, at: content.location, effectiveRange: nil) != nil)
        #expect(storage.attribute(.drHidden, at: content.location - 1, effectiveRange: nil) != nil)
        try pillBandsStayInsideTheirLine(view)
    }

    @Test func anOrderedListItemWithCodeKeepsItsMarker() throws {
        let source = "1. `flip-audio-format` 48→44.1→48 kHz on LG ULTRAFINE\n\n2. Second.\n"
        let (view, _) = makeView(source)
        let layout = try #require(view.textLayoutManager)
        func markerX() -> CGFloat? {
            var ornament: ListOrnamentFragment?
            layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { fragment in
                if let match = fragment as? ListOrnamentFragment { ornament = match; return false }
                return true
            }
            guard let ornament, let line = ornament.textLineFragments.first else { return nil }
            return ornament.layoutFragmentFrame.minX + line.typographicBounds.minX
        }
        let before = try #require(markerX())
        let code = (source as NSString).range(of: "flip-audio-format")
        view.setSourceSelectedRanges([NSRange(location: code.location + 2, length: 0)])
        view.handleSelectionChanged(allowTypewriterScrolling: false)
        let rect = try #require(view.rect(forOffset: code.location + 2))
        view.updateHover(at: NSPoint(x: rect.midX, y: rect.midY))
        #expect(markerX() == before, "the marker moved when the code was hovered")
    }

    @Test func aFencedCodeBlockHasOneCopyControlAndNoBottomEdge() throws {
        let source = "Intro\n\n```swift\nlet sample = 1\n```\n"
        let (view, _) = makeView(source)
        let layout = try #require(view.textLayoutManager)
        layout.ensureLayout(for: layout.documentRange)
        var controls = 0
        var closingEdge = false
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { fragment in
            guard let code = fragment as? CodeBlockFragment else { return true }
            if code.copyButtonInTextContainer != nil { controls += 1 }
            if code.role == .closeChrome { closingEdge = code.opticalEdgeRect != nil }
            return true
        }
        #expect(controls == 1)
        #expect(!closingEdge)
    }
}
