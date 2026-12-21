import AppKit
import MarkdownCore
import Testing

@testable import MarkdownRender

/// A bare path is interactive, but it is not inline code: only backticked text
/// owns the code marker, pill and air.
@Suite("Path token presentation")
@MainActor
struct PathTokenPresentationTests {
    @Test func aBarePathInAHeadingKeepsHeadingTypography() throws {
        let source = "## flip-audio-format.swift → `~/.local/bin/flip-audio-format`\n"
        let storage = NSTextStorage(string: source)
        let view = MarkdownTextView(
            frame: NSRect(x: 0, y: 0, width: 700, height: 200), storage: storage
        )
        view.mode = .read
        view.update(document: MarkdownParser.parse(source), dirty: .wholesale)
        view.prepareForDisplay()

        let ns = source as NSString
        let bare = ns.range(of: "flip-audio-format.swift")
        let code = ns.range(of: "~/.local/bin/flip-audio-format")

        #expect(storage.attribute(.drPathToken, at: bare.location, effectiveRange: nil) != nil)
        #expect(storage.attribute(.drInlineCode, at: bare.location, effectiveRange: nil) == nil,
                "a bare path must not carry the inline-code marker")
        #expect(storage.attribute(.drInlineCodeLead, at: bare.location, effectiveRange: nil) == nil,
                "a bare path reserves no inline-code air")

        #expect(storage.attribute(.drInlineCode, at: code.location, effectiveRange: nil) != nil,
                "the backticked span stays inline code")
    }
}
