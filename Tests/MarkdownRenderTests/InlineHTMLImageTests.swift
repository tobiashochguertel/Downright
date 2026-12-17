import AppKit
import MarkdownCore
import Testing

@testable import MarkdownRender

@Suite("Inline HTML images", .serialized)
@MainActor
struct InlineHTMLImageTests {
    final class Images: RemoteImageLoading {
        let image = NSImage(size: CGSize(width: 80, height: 40), flipped: false) { _ in true }
        func cachedImage(for url: URL, maxPixelDimension: Int) -> NSImage? { image }
        func hasFailed(_ url: URL) -> Bool { false }
        func loadImage(for url: URL, maxPixelDimension: Int, completion: @escaping @MainActor (NSImage?) -> Void) {}
    }

    private let headingSource = "# <img src=\"docs/specs/logo.svg\" width=\"40\" align=\"top\" alt=\"logo\" /> shop-inventory\n"
    private let remoteHeadingSource = "# <img src=\"https://img.example/logo.svg\" width=\"40\" height=\"20\" align=\"top\" alt=\"logo\" /> shop-inventory\n"

    private func sheet() -> StyleSheet {
        StyleSheet(
            theme: .fallback,
            appearance: NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing()
        )
    }

    @Test func headingInlineHTMLImageBecomesAnInlineImageItem() throws {
        let document = MarkdownParser.parse(headingSource)
        let tag = (headingSource as NSString).range(of: "<img src=\"docs/specs/logo.svg\" width=\"40\" align=\"top\" alt=\"logo\" />")
        let items = InlineImageDisplay.items(in: document, includesRemoteHTML: false)
        let item = try #require(items.first)
        #expect(item.range == tag)
        #expect(item.source == "docs/specs/logo.svg")
        #expect(item.alt == "logo")
        #expect(item.width == 40)
        #expect(item.verticalAlignment == .top)
    }

    @Test func liveDecorationKeepsHeadingTextAndExposesOnlyTheImageFragment() throws {
        let document = MarkdownParser.parse(headingSource)
        let storage = NSTextStorage(string: headingSource)
        let style = sheet()
        let engine = DecorationEngine(styleSheet: style)
        engine.policy = RenderMode.live.policy
        engine.decorate(storage, document: document, dirty: .wholesale)

        #expect(storage.string == headingSource)
        let tag = (headingSource as NSString).range(of: "<img src=\"docs/specs/logo.svg\" width=\"40\" align=\"top\" alt=\"logo\" />")
        let payload = try #require(storage.attribute(.drFragment, at: tag.location, effectiveRange: nil) as? FragmentPayload)
        #expect(payload.kind == .image)
        #expect(payload.detail == "docs/specs/logo.svg")
        let title = (headingSource as NSString).range(of: "shop-inventory")
        let font = try #require(storage.attribute(.font, at: title.location, effectiveRange: nil) as? NSFont)
        #expect(font.fontName == style.headingFont(level: 1).fontName)
    }

    @Test func headingInlineHTMLImageSubstitutesTheRenderedAttachment() throws {
        let document = MarkdownParser.parse(remoteHeadingSource)
        let items = InlineImageDisplay.items(in: document, includesRemoteHTML: true)
        let item = try #require(items.first)
        let context = InlineImageContext()
        context.remoteImageLoader = Images()
        let style = sheet()
        let replacement = try #require(
            InlineImageDisplay.substitutions(for: items, context: context, styleSheet: style).first?.replacement
        )
        let attachment = try #require(replacement.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)
        #expect(attachment.bounds.size == CGSize(width: 40, height: 20))
        let body = style.bodyFont()
        #expect(abs(attachment.bounds.minY - (body.ascender - 20)) < 0.01,
                "align=top puts the image top on the text ascender")
        #expect(replacement.string == "\u{fffc}")
    }

    @Test func liveViewReplacesTheTagInItsDisplayMapWithoutChangingSource() throws {
        let storage = NSTextStorage(string: remoteHeadingSource)
        let view = MarkdownTextView(
            frame: NSRect(x: 0, y: 0, width: 720, height: 400),
            storage: storage,
            styleSheet: sheet()
        )
        view.mode = .live
        view.remoteImageLoader = Images()
        view.update(
            document: MarkdownParser.parse(remoteHeadingSource),
            dirty: DirtySet(ranges: [NSRange(location: 0, length: storage.length)], isWholesale: true)
        )
        let shown = try #require(
            view.currentDisplayMap.displayString(
                forSourceRange: NSRange(location: 0, length: storage.length),
                in: storage
            )?.string
        )
        #expect(shown.contains("\u{fffc}"))
        #expect(!shown.contains("<img"))
        #expect(shown.contains("shop-inventory"))
        #expect(storage.string == remoteHeadingSource)
    }

    @Test func missingLocalImageFallsBackToAltTextInline() throws {
        let document = MarkdownParser.parse(headingSource)
        let items = InlineImageDisplay.items(in: document, includesRemoteHTML: false)
        let context = InlineImageContext()
        let style = sheet()
        let replacement = try #require(
            InlineImageDisplay.substitutions(for: items, context: context, styleSheet: style).first?.replacement
        )
        #expect(replacement.string == "logo")
        #expect(replacement.attribute(.drReference, at: 0, effectiveRange: nil) as? String == "logo")
        #expect(replacement.attribute(.attachment, at: 0, effectiveRange: nil) == nil)
    }
}
