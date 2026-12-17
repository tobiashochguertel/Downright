import AppKit
import MarkdownCore
import Testing

@testable import MarkdownRender

/// Source view is raw Markdown: inline code spans (and path tokens) keep their
/// backticks and punctuation but get none of the rendered pill treatment.
@MainActor
struct SourceViewInlineCodeTests {
    private func makeView(_ source: String, mode: RenderMode) -> MarkdownTextView {
        let storage = NSTextStorage(string: source)
        let view = MarkdownTextView(
            frame: NSRect(x: 0, y: 0, width: 720, height: 500),
            storage: storage,
            styleSheet: StyleSheet(
                theme: .fallback,
                appearance: NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing()
            )
        )
        view.mode = mode
        view.update(
            document: MarkdownParser.parse(source),
            dirty: DirtySet(
                ranges: [NSRange(location: 0, length: storage.length)],
                isWholesale: true
            )
        )
        view.prepareForDisplay()
        return view
    }

    private func hasInlineCodeMarker(_ storage: NSTextStorage, at offset: Int) -> Bool {
        storage.attribute(.drInlineCode, at: offset, effectiveRange: nil) != nil
    }

    private func pillBands(in view: MarkdownTextView) -> [(text: String, bands: [CGRect])] {
        guard let layout = view.textLayoutManager else { return [] }
        layout.ensureLayout(for: layout.documentRange)
        var out: [(String, [CGRect])] = []
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { fragment in
            let text = fragment.textLineFragments
                .map { $0.attributedString.string }
                .joined()
            let bands = (fragment as? DownrightFragment)?.suppressesText == true
                ? []
                : fragment.inlineCodePillBands(at: .zero, padX: view.styleSheet.inlineCodePadding)
            out.append((text, bands))
            return true
        }
        return out
    }

    @Test func sourceModeShowsRawBackticksAndNoInlineCodePills() throws {
        let source = "Before `inline code` and `/tmp/example.swift` after.\n"
        let view = makeView(source, mode: .source)
        let storage = try #require(view.textStorage)
        let codeRange = (source as NSString).range(of: "inline code")
        let pathRange = (source as NSString).range(of: "/tmp/example.swift")

        #expect(storage.string == source)
        #expect(!hasInlineCodeMarker(storage, at: codeRange.location))
        #expect(!hasInlineCodeMarker(storage, at: pathRange.location))
        #expect(storage.attribute(.drInlineCodeLead, at: codeRange.location, effectiveRange: nil) == nil)
        #expect(storage.attribute(.drInlineCodeTrail, at: codeRange.location + codeRange.length - 1, effectiveRange: nil) == nil)

        let bands = pillBands(in: view)
        #expect(!bands.isEmpty)
        #expect(bands.allSatisfy { $0.bands.isEmpty }, "Source mode draws no inline-code pill bands")
        #expect(bands.contains { $0.text.contains("`inline code`") },
                "the raw backticks and code text remain the source lines")
    }

    @Test func leavingSourceModeRestoresInlineCodePills() throws {
        let source = "Before `inline code` after.\n"
        let view = makeView(source, mode: .source)
        let codeRange = (source as NSString).range(of: "inline code")
        #expect(!hasInlineCodeMarker(try #require(view.textStorage), at: codeRange.location))

        view.mode = .live
        let storage = try #require(view.textStorage)
        #expect(hasInlineCodeMarker(storage, at: codeRange.location))
        let liveBands = pillBands(in: view)
        #expect(liveBands.contains { !$0.bands.isEmpty }, "Document mode restores the rendered pill")
    }

    @Test func scopedSourceFocusRemovesOnlyThatParagraphsInlineCodePills() throws {
        let source = "First `focused code` paragraph.\n\nSecond `outside code` paragraph.\n"
        let view = makeView(source, mode: .live)
        let storage = try #require(view.textStorage)
        let focused = (source as NSString).range(of: "focused code")
        let outside = (source as NSString).range(of: "outside code")
        #expect(hasInlineCodeMarker(storage, at: focused.location))
        #expect(hasInlineCodeMarker(storage, at: outside.location))

        view.focusSource(in: focused)

        #expect(!hasInlineCodeMarker(storage, at: focused.location))
        #expect(hasInlineCodeMarker(storage, at: outside.location))
        let bands = pillBands(in: view)
        #expect(bands.filter { $0.text.contains("focused code") }.allSatisfy { $0.bands.isEmpty })
        #expect(bands.contains { $0.text.contains("outside code") && !$0.bands.isEmpty })

        view.clearSourceFocus()
        #expect(hasInlineCodeMarker(storage, at: focused.location))
        #expect(pillBands(in: view).filter { $0.text.contains("focused code") }.allSatisfy { !$0.bands.isEmpty })
    }
}
