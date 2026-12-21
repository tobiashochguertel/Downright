import AppKit
import MarkdownCore
import Testing

@testable import MarkdownRender

/// A link is not inline code. Its text keeps the link colour and prose face;
/// only backticked link text is both.
@Suite("Link text presentation")
@MainActor
struct LinkTextPresentationTests {
    private func storage(for source: String) -> NSTextStorage {
        let storage = NSTextStorage(string: source)
        let view = MarkdownTextView(
            frame: NSRect(x: 0, y: 0, width: 720, height: 240), storage: storage
        )
        view.mode = .read
        view.update(document: MarkdownParser.parse(source), dirty: .wholesale)
        view.prepareForDisplay()
        return storage
    }

    @Test func aPathInLinkTextIsNotInlineCode() throws {
        let source = "- [../findings.md](../findings.md) - investigation results\n"
        let storage = storage(for: source)
        let text = (source as NSString).range(of: "../findings.md")

        #expect(storage.attribute(.drLink, at: text.location, effectiveRange: nil) != nil)
        #expect(storage.attribute(.drInlineCode, at: text.location, effectiveRange: nil) == nil,
                "link text must not inherit the inline-code marker from its path shape")
        #expect(storage.attribute(.drInlineCodeLead, at: text.location, effectiveRange: nil) == nil)
    }

    @Test func backtickedLinkTextIsCodeAndLink() throws {
        let source = "[`code`](https://example.com) and prose\n"
        let storage = storage(for: source)
        let code = (source as NSString).range(of: "code")

        #expect(storage.attribute(.drLink, at: code.location, effectiveRange: nil) != nil)
        #expect(storage.attribute(.drInlineCode, at: code.location, effectiveRange: nil) != nil,
                "the author asked for code with backticks")
    }
}
