import AppKit
import MarkdownCore
import Testing
@testable import MarkdownRender

@Suite("Citation presentation", .serialized)
@MainActor
struct CitationPresentationTests {
    private let item = CSLItem(
        id: "doe2020", type: "article-journal", title: "A Great Study",
        authors: [CitationName(family: "Doe", given: "Jane")],
        containerTitle: "Journal of Tests", issued: CitationDate(year: 2020)
    )

    private func resolution(for source: String) throws -> CitationResolution {
        let library = CitationLibrary(items: ["doe2020": item], style: .builtIn)
        return CitationProcessor.resolve(
            document: MarkdownParser.parse(source), library: library
        )
    }

    @Test func rendersNumberedCitationWithoutChangingSourceAndShowsFooter() throws {
        let source = "See [@doe2020] here.\n"
        let parsed = MarkdownParser.parse(source)
        let resolved = try resolution(for: source)
        let storage = NSTextStorage(string: source)
        let view = MarkdownTextView(frame: NSRect(x: 0, y: 0, width: 700, height: 400), storage: storage)
        view.citationResolution = resolved
        view.mode = .live
        view.update(document: parsed, dirty: .wholesale)
        view.resizeToFitContent()

        #expect(storage.string == source)
        let range = try #require(resolved.groups.first?.range)
        let displayed = view.currentDisplayMap.displayString(
            forParagraphAt: (storage.string as NSString).paragraphRange(for: NSRange(location: 0, length: storage.length)),
            in: storage
        )
        #expect(displayed?.string.hasPrefix("See [1] here.") == true)
        #expect(storage.attribute(.drCitation, at: range.location, effectiveRange: nil) as? String == "doe2020")
        #expect(!view.citationFooterIsHiddenForTesting)
        #expect(view.citationFooterFrameForTesting.height > 0)
        #expect(view.citationFooterFrameForTesting.maxY < view.frame.height)
        #expect(view.frame.height > view.citationFooterFrameForTesting.maxY)
    }

    @Test func offAndSourceModeLeaveSourceLiteralAndHideFooter() throws {
        let source = "See [@doe2020] here.\n"
        let parsed = MarkdownParser.parse(source)
        let resolved = try resolution(for: source)
        let storage = NSTextStorage(string: source)
        let view = MarkdownTextView(frame: NSRect(x: 0, y: 0, width: 700, height: 400), storage: storage)
        view.mode = .live
        view.update(document: parsed, dirty: .wholesale)
        view.resizeToFitContent()
        #expect(view.citationFooterIsHiddenForTesting)
        #expect(view.currentDisplayMap.substitutions.isEmpty)

        view.citationResolution = resolved
        view.resizeToFitContent()
        #expect(!view.citationFooterIsHiddenForTesting)
        view.mode = .source
        #expect(view.citationFooterIsHiddenForTesting)
        #expect(storage.string == source)
    }

    @Test func revealedSourceRangeShowsRawCitation() throws {
        let source = "See [@doe2020] here.\n"
        let parsed = MarkdownParser.parse(source)
        let resolved = try resolution(for: source)
        let storage = NSTextStorage(string: source)
        let view = MarkdownTextView(frame: NSRect(x: 0, y: 0, width: 700, height: 400), storage: storage)
        view.citationResolution = resolved
        view.update(document: parsed, dirty: .wholesale)
        let range = try #require(resolved.groups.first?.range)
        // A scoped source lens (Edit Markdown) reveals the raw bracket syntax.
        view.focusSource(in: range)
        let substitution = view.currentDisplayMap.substitutions(in: range).first
        #expect(substitution == nil)
    }

    @Test func tableCellCitationsAreResolved() throws {
        let source = "| Work | ID |\n|---|---|\n| Study | [@doe2020] |\n"
        let resolved = try resolution(for: source)
        #expect(resolved.groups.count == 1)
        #expect(resolved.groups[0].displayText == "[1]")
    }
}
