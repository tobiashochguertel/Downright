import AppKit
import MarkdownCore
import Testing

@testable import MarkdownRender

/// Inline code is set in the face and size that `Code → Monospace family`
/// configures, not in a constant fraction of whatever block it sits in.
///
/// Before this, the decoration applied `blockPointSize * 0.94` to inline code:
/// the monospace *family* was honoured, but `monoSizeAdjust` and the x-height
/// correction were not, so with the default 0.88 the code read about 10% larger
/// than the setting asked for — and changing the body face moved the code with
/// it, which reads as "the code uses the body font".
@MainActor
struct InlineCodeTypographyTests {
    private func sheet(
        bodyFamily: String? = "Avenir",
        monoFamily: String = "JetBrainsMonoNL Nerd Font Mono",
        bodySize: CGFloat = 18,
        monoSizeAdjust: CGFloat = 0.88,
        monoLigatures: Bool = false
    ) -> StyleSheet {
        var theme = Theme.fallback
        theme.typography.bodyFamily = bodyFamily
        theme.typography.monoFamily = monoFamily
        theme.typography.bodySize = bodySize
        theme.typography.monoSizeAdjust = monoSizeAdjust
        theme.typography.monoLigatures = monoLigatures
        return StyleSheet(
            theme: theme,
            appearance: NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing()
        )
    }

    private func decorated(_ source: String, with sheet: StyleSheet) -> NSTextStorage {
        let storage = NSTextStorage(string: source)
        let engine = DecorationEngine(styleSheet: sheet)
        engine.policy = RenderMode.read.policy
        engine.decorate(
            storage,
            document: MarkdownParser.parse(source),
            dirty: DirtySet(ranges: [NSRange(location: 0, length: storage.length)], isWholesale: true)
        )
        return storage
    }

    private func font(_ storage: NSTextStorage, _ text: String) -> NSFont? {
        let range = (storage.string as NSString).range(of: text)
        guard range.location != NSNotFound else { return nil }
        return storage.attributes(at: range.location, effectiveRange: nil)[.font] as? NSFont
    }

    @Test func inlineCodeUsesTheMonospaceFamily() throws {
        let sheet = sheet()
        let storage = decorated("Prose `code-marker` here.\n", with: sheet)
        let codeFont = try #require(font(storage, "code-marker"))
        #expect(codeFont.familyName == sheet.monoFont().familyName)
        #expect(codeFont.familyName != sheet.bodyFont().familyName)
    }

    @Test func inlineCodeUsesTheCalibratedMonoSize() throws {
        let sheet = sheet()
        let storage = decorated("Prose `code-marker` here.\n", with: sheet)
        let codeFont = try #require(font(storage, "code-marker"))

        // The body-size case is exactly the calibrated face: `monoSizeAdjust`
        // applied, then corrected onto SF Mono's x-height.
        #expect(abs(codeFont.pointSize - sheet.monoFont().pointSize) < 0.01)
        #expect(codeFont.pointSize < sheet.bodyFont().pointSize)
    }

    @Test func inlineCodeKeepsTheBlocksScale() throws {
        let sheet = sheet()
        let storage = decorated("## A heading with `heading-marker`\n", with: sheet)
        let codeFont = try #require(font(storage, "heading-marker"))

        // Proportional to the heading, not the body and not 0.94 of the heading.
        #expect(codeFont.pointSize > sheet.monoFont().pointSize)
        let heading = sheet.headingFont(level: 2).pointSize
        let expected = sheet.monoFont().pointSize * (heading / sheet.bodyFont().pointSize)
        #expect(abs(codeFont.pointSize - expected) < 0.01)
    }

    @Test func theMonospaceSizeAdjustIsHonoured() throws {
        let small = sheet(monoSizeAdjust: 0.8)
        let large = sheet(monoSizeAdjust: 0.95)
        let smallFont = try #require(
            font(decorated("Prose `code-marker` here.\n", with: small), "code-marker")
        )
        let largeFont = try #require(
            font(decorated("Prose `code-marker` here.\n", with: large), "code-marker")
        )
        #expect(smallFont.pointSize < largeFont.pointSize)
    }

    @Test func theLigatureSettingReachesInlineCode() throws {
        let off = decorated("Prose `code-marker` here.\n", with: sheet(monoLigatures: false))
        let on = decorated("Prose `code-marker` here.\n", with: sheet(monoLigatures: true))
        let offRange = (off.string as NSString).range(of: "code-marker")
        let onRange = (on.string as NSString).range(of: "code-marker")
        #expect(off.attributes(at: offRange.location, effectiveRange: nil)[.ligature] as? Int == 0)
        #expect(on.attributes(at: onRange.location, effectiveRange: nil)[.ligature] as? Int == 1)
    }

    @Test func changingTheBodyFaceDoesNotChangeTheCodeFace() throws {
        let avenir = try #require(
            font(decorated("Prose `code-marker` here.\n", with: sheet(bodyFamily: "Avenir")), "code-marker")
        )
        let georgia = try #require(
            font(decorated("Prose `code-marker` here.\n", with: sheet(bodyFamily: "Georgia")), "code-marker")
        )
        #expect(avenir.familyName == georgia.familyName)
        #expect(abs(avenir.pointSize - georgia.pointSize) < 0.01)
    }
}
