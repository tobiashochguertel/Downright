import AppKit
import MarkdownCore
import Testing
@testable import MarkdownRender

@Suite("Native safe HTML rendering")
struct SafeHTMLRenderTests {
    private func engine(_ mode: RenderMode) -> DecorationEngine {
        let sheet = StyleSheet(
            theme: .fallback,
            appearance: NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
        )
        let engine = DecorationEngine(styleSheet: sheet)
        engine.policy = mode.policy
        return engine
    }

    @Test func safeTagsCollapseButSourceAndSemanticAttributesRemain() throws {
        let source = #"<p align="center"><strong>Gold</strong> <a href="https://example.com">standard</a></p>"#
        let document = MarkdownParser.parse(source)
        let storage = NSTextStorage(string: source)
        let renderer = engine(.live)
        renderer.decorate(storage, document: document, dirty: .wholesale)

        #expect(storage.string == source)
        let hidden = renderer.hiddenRanges(document: document, caret: nil, selections: [])
        let html = try #require(document.root.children.first?.safeHTML)
        #expect(Set(hidden) == Set(html.tagRanges))

        let gold = (source as NSString).range(of: "Gold")
        let standard = (source as NSString).range(of: "standard")
        let bold = try #require(storage.attribute(.font, at: gold.location, effectiveRange: nil) as? NSFont)
        #expect(bold.fontDescriptor.symbolicTraits.contains(.bold))
        #expect(storage.attribute(.drLink, at: standard.location, effectiveRange: nil) as? String == "https://example.com")
        let paragraph = try #require(storage.attribute(.paragraphStyle, at: gold.location, effectiveRange: nil) as? NSParagraphStyle)
        #expect(paragraph.alignment == .center)
    }

    @Test func caretRevealsSafeTagsForEditingAndSourceModeAlwaysShowsThem() throws {
        let source = "<strong>Text</strong>"
        let document = MarkdownParser.parse(source)
        let live = engine(.live)
        #expect(!live.hiddenRanges(document: document, caret: nil, selections: []).isEmpty)
        #expect(live.hiddenRanges(document: document, caret: 9, selections: []).isEmpty)
        #expect(engine(.source).hiddenRanges(document: document, caret: nil, selections: []).isEmpty)
    }

    @Test func unsafeHTMLReceivesNoLinkFragmentOrHiddenRanges() {
        let source = #"<a href="javascript:alert(1)">Run</a>"#
        let document = MarkdownParser.parse(source)
        let storage = NSTextStorage(string: source)
        let renderer = engine(.live)
        renderer.decorate(storage, document: document, dirty: .wholesale)
        #expect(renderer.hiddenRanges(document: document, caret: nil, selections: []).isEmpty)
        #expect(storage.attribute(.drLink, at: 0, effectiveRange: nil) == nil)
        #expect(storage.string == source)
    }

    @Test func localHTMLImageUsesNativeFragmentWithoutRemoteLoading() throws {
        let source = #"<img src="Docs/demo.png" alt="Demo">"#
        let document = MarkdownParser.parse(source)
        let storage = NSTextStorage(string: source)
        engine(.live).decorate(storage, document: document, dirty: .wholesale)
        let payload = try #require(storage.attribute(.drFragment, at: 0, effectiveRange: nil) as? FragmentPayload)
        #expect(payload.kind == .image)
        #expect(payload.detail == "Docs/demo.png")
        #expect(storage.string == source)
    }

    @Test func remoteHTMLImageStaysInertUnlessTheHostLoadsRemoteImages() throws {
        let source = #"<p align="center"><img src="https://img.example/badge.svg" alt="badge"></p>"#
        let document = MarkdownParser.parse(source)
        let image = (source as NSString).range(of: "<img")

        // The Mac's configuration: no fragment, faint source, nothing fetched.
        let inert = NSTextStorage(string: source)
        engine(.read).decorate(inert, document: document, dirty: .wholesale)
        #expect(inert.attribute(.drFragment, at: image.location, effectiveRange: nil) == nil)

        let opted = NSTextStorage(string: source)
        let renderer = engine(.read)
        renderer.loadsRemoteImages = true
        renderer.decorate(opted, document: document, dirty: .wholesale)
        let payload = try #require(opted.attribute(.drFragment, at: image.location, effectiveRange: nil) as? FragmentPayload)
        #expect(payload.kind == .image)
        #expect(payload.detail == "https://img.example/badge.svg")
        #expect(opted.string == source)
    }

    @Test func detailsAndTableAnnotationsReceiveNativeReadingChrome() throws {
        let source = "<details open><summary>More</summary>Body</details>\n<table><tr><td>A</td><td>B</td></tr></table>"
        let document = MarkdownParser.parse(source)
        let storage = NSTextStorage(string: source)
        engine(.live).decorate(storage, document: document, dirty: .wholesale)

        let details = try #require(document.root.children.first?.safeHTML)
        let summary = try #require(details.annotations.first {
            if case .summary = $0.kind { return true }
            return false
        })
        #expect(storage.attribute(.backgroundColor, at: summary.contentRange.location, effectiveRange: nil) != nil)

        let table = try #require(document.root.children.compactMap(\.safeHTML).first {
            $0.annotations.contains {
                if case .tableCell = $0.kind { return true }
                return false
            }
        })
        let cells = table.annotations.filter {
            if case .tableCell = $0.kind { return true }
            return false
        }
        #expect(cells.count == 2)
        for cell in cells {
            let last = cell.contentRange.upperBound - 1
            #expect((storage.attribute(.kern, at: last, effectiveRange: nil) as? NSNumber)?.doubleValue ?? 0 > 0)
            #expect(storage.attribute(.backgroundColor, at: last, effectiveRange: nil) != nil)
        }
        #expect(storage.string == source)
    }

    @Test func expandedStandardTagsGetNativeStylesAndHiddenTags() throws {
        let source = #"<div><kbd>Cmd</kbd> <mark>New</mark> <del>old</del> <u>under</u> <sup>2</sup> <sub>n</sub> <small>s</small> <big>b</big></div>"#
        let document = MarkdownParser.parse(source)
        let storage = NSTextStorage(string: source)
        let renderer = engine(.live)
        renderer.decorate(storage, document: document, dirty: .wholesale)
        let html = try #require(document.root.children.first?.safeHTML)
        #expect(html.isSafe)
        #expect(Set(renderer.hiddenRanges(document: document, caret: nil, selections: [])) == Set(html.tagRanges))

        let mark = (source as NSString).range(of: "New")
        #expect(storage.attribute(.backgroundColor, at: mark.location, effectiveRange: nil) != nil)
        let struck = (source as NSString).range(of: "old")
        #expect(storage.attribute(.strikethroughStyle, at: struck.location, effectiveRange: nil) != nil)
        let underlined = (source as NSString).range(of: "under")
        #expect(storage.attribute(.underlineStyle, at: underlined.location, effectiveRange: nil) != nil)
        let supTag = (source as NSString).range(of: "<sup>2</sup>")
        let sup = NSRange(location: supTag.location + 5, length: 1)
        #expect((storage.attribute(.baselineOffset, at: sup.location, effectiveRange: nil) as? CGFloat ?? 0) > 0)
        let subTag = (source as NSString).range(of: "<sub>n</sub>")
        let sub = NSRange(location: subTag.location + 5, length: 1)
        #expect((storage.attribute(.baselineOffset, at: sub.location, effectiveRange: nil) as? CGFloat ?? 0) < 0)
        let kbd = (source as NSString).range(of: "Cmd")
        #expect((storage.attribute(.drInlineCode, at: kbd.location, effectiveRange: nil) as? Bool) == true)
        #expect(storage.string == source)
    }

    @Test func markdownInlineFormattingSurvivesAlongsideSafeHTML() throws {
        let source = "**bold** and <em>italic</em> and <u>under</u>"
        let document = MarkdownParser.parse(source)
        let storage = NSTextStorage(string: source)
        let renderer = engine(.live)
        renderer.decorate(storage, document: document, dirty: .wholesale)

        let bold = (source as NSString).range(of: "bold")
        let boldFont = try #require(storage.attribute(.font, at: bold.location, effectiveRange: nil) as? NSFont)
        #expect(boldFont.fontDescriptor.symbolicTraits.contains(.bold))
        let italic = (source as NSString).range(of: "italic")
        let italicFont = try #require(storage.attribute(.font, at: italic.location, effectiveRange: nil) as? NSFont)
        #expect(italicFont.fontDescriptor.symbolicTraits.contains(.italic))
        let underlined = (source as NSString).range(of: "under")
        #expect(storage.attribute(.underlineStyle, at: underlined.location, effectiveRange: nil) != nil)
        #expect(storage.string == source)
    }

    @Test @MainActor func remoteHTMLImageShowsAltFallbackInDocumentViewWithoutConsent() throws {
        let source = """
        <p align="center">
          <a title="Learn more about Project Manager" href="https://github.com/alefragnani/vscode-project-manager"><img src="https://raw.githubusercontent.com/alefragnani/vscode-project-manager/master/images/vscode-project-manager-logo-readme.png" alt="Project Manager Logo" width="70%" /></a>
        </p>
        """
        let storage = NSTextStorage(string: source)
        let view = MarkdownTextView(
            frame: NSRect(x: 0, y: 0, width: 700, height: 400),
            storage: storage,
            styleSheet: StyleSheet(theme: .fallback, appearance: NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing())
        )
        view.update(document: MarkdownParser.parse(source), dirty: .wholesale)
        let shown = try #require(
            view.currentDisplayMap.displayString(
                forSourceRange: NSRange(location: 0, length: storage.length), in: storage
            )?.string
        )
        #expect(shown.contains("Project Manager Logo"))
        #expect(!shown.contains("<img"))
        #expect(!shown.contains("<p"))
        #expect(!shown.contains("</p>"))
        #expect(storage.string == source)
    }
}
