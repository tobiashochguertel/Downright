import Foundation
import Testing
@testable import MarkdownCore

@Suite("Safe presentational HTML")
struct SafeHTMLTests {
    @Test func commonReadmeHTMLIsSourceAddressedAndSafe() throws {
        let source = #"<p align="center"><strong>Downright</strong><br><a href="https://example.com">Home</a></p>"#
        let parsed = MarkdownParser.parse(source)
        let html = try #require(parsed.root.children.first?.safeHTML)
        #expect(html.isSafe)
        #expect(html.annotations.contains { if case .paragraph(align: .center) = $0.kind { true } else { false } })
        #expect(html.annotations.contains { if case .strong = $0.kind { true } else { false } })
        #expect(html.annotations.contains { if case .lineBreak = $0.kind { true } else { false } })
        #expect(html.annotations.contains { if case .link(destination: "https://example.com", title: nil) = $0.kind { true } else { false } })
        #expect(html.tagRanges.allSatisfy { $0.location >= 0 && $0.upperBound <= (source as NSString).length })
    }

    @Test func detailsTablesAndLocalImagesStayInTheSubset() throws {
        let source = """
        <details open><summary>More</summary><table><tr><th align="right">A</th><td>B</td></tr></table></details>
        <img src="Docs/demo.png" alt="Demo">
        """
        let parsed = MarkdownParser.parse(source)
        let documents = parsed.root.children.compactMap(\.safeHTML)
        #expect(!documents.isEmpty)
        #expect(documents.allSatisfy { $0.isSafe })
        #expect(documents.flatMap(\.annotations).contains { if case .details(open: true) = $0.kind { true } else { false } })
        #expect(documents.flatMap(\.annotations).contains { if case .tableCell(header: true, align: .right) = $0.kind { true } else { false } })
        #expect(documents.flatMap(\.annotations).contains { if case .image(source: "Docs/demo.png", alt: "Demo") = $0.kind { true } else { false } })
    }

    /// The parser skips the per-block HTML search entirely when the source
    /// holds no `<` at all, which is the common case and 6% of a full parse.
    /// The shortcut is document-wide, so it must not depend on *where* the
    /// angle bracket is: a `<` that only appears in an unrelated block still
    /// has to leave every other block's annotations exactly as they were.
    @Test func theDocumentWideHTMLShortcutDoesNotChangeAnnotations() throws {
        let withoutAngleBrackets = """
        # Title

        A paragraph with **bold**, `code`, and a [link](https://example.com).

        - [ ] a task
        """
        let plain = MarkdownParser.parse(withoutAngleBrackets)
        #expect(plain.root.children.allSatisfy { $0.safeHTML == nil })

        // Same document, plus one unrelated block that does contain `<`.
        let withADistantAngleBracket = withoutAngleBrackets + """


        <p align="center"><strong>Footer</strong></p>
        """
        let mixed = MarkdownParser.parse(withADistantAngleBracket)
        let annotated = mixed.root.children.compactMap(\.safeHTML)
        try #require(annotated.count == 1)
        #expect(annotated[0].isSafe)
        #expect(annotated[0].annotations.contains { if case .strong = $0.kind { true } else { false } })
        // The blocks shared with the first document are unchanged: turning the
        // shortcut off must not start annotating text that has no tags in it.
        let shared = mixed.root.children.prefix(plain.root.children.count)
        #expect(shared.allSatisfy { $0.safeHTML == nil })
    }

    @Test func unsafeOrUnknownHTMLRemainsLiteralAndInert() throws {
        for source in [
            #"<script>alert(1)</script>"#,
            #"<p onclick="steal()">Text</p>"#,
            #"<a href="javascript:alert(1)">Run</a>"#,
            #"<iframe src="https://example.com"></iframe>"#,
        ] {
            let parsed = MarkdownParser.parse(source)
            let html = try #require(parsed.root.children.first?.safeHTML)
            #expect(!html.isSafe)
            #expect(html.annotations.isEmpty)
            #expect(parsed.text == source)
        }
    }

    @Test func unbalancedDetailsWithoutARealDocumentBoundaryStayLiteral() throws {
        for source in ["<details>", "</details>"] {
            let parsed = MarkdownParser.parse(source)
            let html = try #require(parsed.root.children.first?.safeHTML)
            #expect(!html.isSafe)
            #expect(html.annotations.isEmpty)
            #expect(parsed.text == source)
        }
    }

    /// The cross-block accommodation must answer for *parsed tags*, not raw
    /// substrings: a mention of the element inside a code span, or in prose,
    /// must not license hiding a stray literal tag in another block.
    @Test func detailsMentionsInCodeSpansAndProseDoNotSatisfyTheCrossBlockCheck() throws {
        for opener in ["`<details>`", "the <details> element is a container"] {
            let source = """
            \(opener)

            </details>
            """
            let parsed = MarkdownParser.parse(source)
            let documents = parsed.root.children.compactMap(\.safeHTML)
            let closing = try #require(documents.last)
            #expect(!closing.isSafe, "a stray closer with only a textual mention before it stays literal")
            #expect(closing.annotations.isEmpty)
            #expect(parsed.text == source)
        }

        for closer in ["`</details>`", "write </details> to close"] {
            let source = """
            <details open>

            \(closer)
            """
            let parsed = MarkdownParser.parse(source)
            let documents = parsed.root.children.compactMap(\.safeHTML)
            let opening = try #require(documents.first)
            #expect(!opening.isSafe, "an opener whose only partner is textual mention stays literal")
            #expect(opening.annotations.isEmpty)
        }
    }

    /// The genuine README shape — an opening block, a blank line, the body,
    /// another blank line, the closing block — keeps its cross-block pairing.
    @Test func splitDetailsAcrossBlankLinesStillPairsUp() throws {
        let source = """
        <details open>
        <summary>More</summary>

        Body text across the boundary.

        </details>
        """
        let parsed = MarkdownParser.parse(source)
        let documents = parsed.root.children.compactMap(\.safeHTML)
        let annotations = documents.flatMap(\.annotations)
        #expect(annotations.contains { if case .details = $0.kind { true } else { false } })
        #expect(annotations.contains { if case .detailsClosing = $0.kind { true } else { false } })
    }

    @Test func remoteImagesAreMarkedRemoteNotFetchedInsideSafeParents() throws {
        let source = #"<p align="center"><img src="https://tracker.example/pixel.png" alt="remote"></p>"#
        let parsed = MarkdownParser.parse(source)
        let html = try #require(parsed.root.children.first?.safeHTML)
        #expect(html.isSafe)
        #expect(html.annotations.contains {
            $0.kind == .remoteImage(source: "https://tracker.example/pixel.png", alt: "remote")
        })
    }

    @Test func cleartextAndProtocolRelativeImagesStayInert() throws {
        for src in ["http://tracker.example/pixel.png", "//tracker.example/pixel.png", "https://"] {
            let parsed = MarkdownParser.parse(#"<p><img src="\#(src)" alt="x"></p>"#)
            let html = try #require(parsed.root.children.first?.safeHTML, "\(src)")
            #expect(html.isSafe, "\(src)")
            #expect(html.annotations.contains { $0.kind == .inert }, "\(src)")
        }
    }

    @Test func inlineHTMLImageInsideMarkdownHeadingIsAnnotated() throws {
        let source = #"# <img src="docs/specs/logo.svg" width="40" align="top" alt="logo" /> shop-inventory"# + "\n"
        let parsed = MarkdownParser.parse(source)
        let heading = try #require(parsed.root.children.first)
        let html = try #require(heading.safeHTML)
        #expect(html.isSafe)
        let tag = (source as NSString).range(of: #"<img src="docs/specs/logo.svg" width="40" align="top" alt="logo" />"#)
        #expect(html.annotations.contains {
            $0.kind == .image(source: "docs/specs/logo.svg", alt: "logo") && $0.range == tag
        })
        #expect(parsed.text == source)
    }

    @Test func setextHeadingInlineHTMLImageIsAnnotated() throws {
        let source = #"<img src="docs/logo.png" alt="Logo" />"# + "\n---\n"
        let parsed = MarkdownParser.parse(source)
        let heading = try #require(parsed.root.children.first)
        #expect(heading.safeHTML?.annotations.contains {
            $0.kind == .image(source: "docs/logo.png", alt: "Logo")
        } == true)
    }

    @Test func presentationalAttributesAreDroppedNotRejected() throws {
        let source = #"<p align="center" class="hero"><a href="https://downright.cc/" target="_blank" rel="noopener"><img src="Resources/AppIcon.png" width="128" height=128 style="border:0" alt="icon"></a></p>"#
        let parsed = MarkdownParser.parse(source)
        let html = try #require(parsed.root.children.first?.safeHTML)
        #expect(html.isSafe)
        #expect(html.annotations.contains { $0.kind == .image(source: "Resources/AppIcon.png", alt: "icon") })
        #expect(html.annotations.contains { $0.kind == .paragraph(align: .center) })
    }

    @Test func handlersUnsafeURLsAndMalformedAttributesStillRejectTheBlock() throws {
        for source in [
            #"<p><img src="a.png" width=10 onerror="alert(1)"></p>"#,
            #"<p><a href=javascript:alert(1)>x</a></p>"#,
            #"<p><img src="a.png" width=1"0"></p>"#,
            #"<p><img src="javascript:alert(1)"></p>"#,
            #"<p><a href="data:text/html,hi">x</a></p>"#,
        ] {
            let parsed = MarkdownParser.parse(source)
            let html = parsed.root.children.first?.safeHTML
            #expect(html?.isSafe != true, "\(source)")
        }
    }

    @Test func benignUnknownTagsAttributesAndPresentationalMarkupAreAccepted() throws {
        let source = #"""
        <div class="hero" data-track="1" aria-label="Intro"><span><kbd>Cmd</kbd> <mark>new</mark> <sup>2</sup> <sub>n</sub> <u>under</u> <del>old</del></span><ul><li>One</li><li>Two</li></ul><blockquote>Quote</blockquote><pre>code</pre><hr><my-widget>Custom</my-widget></div>
        """#
        let parsed = MarkdownParser.parse(source)
        let html = try #require(parsed.root.children.first?.safeHTML)
        #expect(html.isSafe)
        let kinds = html.annotations.map(\.kind)
        #expect(kinds.contains { if case .paragraph = $0 { true } else { false } })
        #expect(kinds.contains(.code))
        #expect(kinds.contains(.highlight))
        #expect(kinds.contains(.superscriptText))
        #expect(kinds.contains(.subscriptText))
        #expect(kinds.contains(.underline))
        #expect(kinds.contains(.strikethrough))
        #expect(kinds.contains(.list(ordered: false)))
        #expect(kinds.contains(.blockQuote))
        #expect(kinds.contains(.preformatted))
        #expect(kinds.contains(.horizontalRule))
        #expect(kinds.filter { if case .transparent = $0 { true } else { false } }.count >= 2)
        #expect(kinds.filter { if case .listItem = $0 { true } else { false } }.count == 2)
        #expect(parsed.text == source)
    }

    @Test func orderedAndNestedListsCarryTheirOrdinalsAndDepth() throws {
        let source = #"<ol start="3"><li>Three</li><li>Four</li></ol><ul><li>Outer<ul><li>Inner</li></ul></li></ul>"#
        let parsed = MarkdownParser.parse(source)
        let html = try #require(parsed.root.children.first?.safeHTML)
        #expect(html.isSafe)
        let items: [(ordered: Bool, ordinal: Int?, depth: Int)] = html.annotations.compactMap {
            guard case .listItem(let ordered, let ordinal, let depth) = $0.kind else { return nil }
            return (ordered, ordinal, depth)
        }
        #expect(items.count == 4)
        #expect(items[0].ordered && items[0].ordinal == 3 && items[0].depth == 1)
        #expect(items[1].ordered && items[1].ordinal == 4 && items[1].depth == 1)
        #expect(!items[2].ordered && items[2].ordinal == nil && items[2].depth == 1)
        #expect(!items[3].ordered && items[3].ordinal == nil && items[3].depth == 2)
    }

    @Test func vscodeProjectManagerLogoBlockIsSafeAndAnnotated() throws {
        let source = """
        <p align="center">
          <br />
          <a title="Learn more about Project Manager" href="https://github.com/alefragnani/vscode-project-manager"><img src="https://raw.githubusercontent.com/alefragnani/vscode-project-manager/master/images/vscode-project-manager-logo-readme.png" alt="Project Manager Logo" width="70%" /></a>
        </p>
        """
        let parsed = MarkdownParser.parse(source)
        let html = try #require(parsed.root.children.first?.safeHTML)
        #expect(html.isSafe)
        #expect(html.annotations.contains { if case .paragraph(align: .center) = $0.kind { true } else { false } })
        #expect(html.annotations.contains { if case .lineBreak = $0.kind { true } else { false } })
        #expect(html.annotations.contains {
            if case .link(destination: "https://github.com/alefragnani/vscode-project-manager", _) = $0.kind { true } else { false }
        })
        #expect(html.annotations.contains {
            if case .remoteImage(let src, let alt) = $0.kind {
                src.hasSuffix("vscode-project-manager-logo-readme.png") && alt == "Project Manager Logo"
            } else { false }
        })
        #expect(parsed.text == source)
    }

    @Test func tagsInsideMarkdownCodeSpansStayMarkdownLiteral() throws {
        let source = "Use `<div>` and <kbd>Cmd</kbd>, then `<br>`."
        let parsed = MarkdownParser.parse(source)
        let html = try #require(parsed.root.children.first?.safeHTML)
        #expect(html.isSafe)
        #expect(html.annotations.contains { $0.kind == .code })
        let visibleTags = html.tagRanges.map { (source as NSString).substring(with: $0) }
        #expect(!visibleTags.contains("<div>"))
        #expect(!visibleTags.contains("<br>"))
        #expect(visibleTags.contains("<kbd>"))
        #expect(parsed.text == source)
    }

    @Test func executableElementsRemainLiteralInertSource() throws {
        for source in [
            "<style>body { color: red }</style>",
            "<form action=\"https://example.com\"><input name=\"q\"></form>",
            "<svg><path d=\"M0 0\"/></svg>",
            "<video src=\"https://example.com/a.mp4\"></video>",
        ] {
            let parsed = MarkdownParser.parse(source)
            let html = parsed.root.children.first?.safeHTML
            #expect(html?.isSafe != true, "\(source)")
            #expect(parsed.text == source)
        }
    }

    @Test func githubProfileContinuesToDescribeRawHTMLAsTargetCompatibility() {
        let parsed = MarkdownParser.parse("<strong>Text</strong>")
        let github = MarkdownCompatibility.diagnose(parsed, for: .gitHub)
        let noHTML = MarkdownCompatibility.diagnose(
            parsed,
            for: .custom(name: "No raw HTML", capabilities: [])
        )
        #expect(!github.diagnostics.contains { $0.capability == .rawHTML })
        #expect(noHTML.diagnostics.contains { $0.capability == .rawHTML })
    }

    @Test func downrightReadmeCorpusClassifiesSafeAndRemoteRiskHTML() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let readme = try String(contentsOf: repository.appendingPathComponent("README.md"), encoding: .utf8)
        let parsed = MarkdownParser.parse(readme)
        var documents: [SafeHTMLDocument] = []
        parsed.root.walk { block in
            if let html = block.safeHTML { documents.append(html) }
        }
        #expect(!documents.isEmpty)
        #expect(documents.contains { html in
            html.annotations.contains { if case .remoteImage = $0.kind { true } else { false } }
        })
        #expect(parsed.text == readme)
    }
}
