import AppKit
import MarkdownCore
import Testing

@testable import MarkdownRender

/// Inline code may name its own family, and its pill padding is a preference
/// rather than the constant it used to be.
@MainActor
struct InlineCodeSpacingTests {
    private func sheet(
        monoFamily: String = "SF Mono Powerline",
        inlineFamily: String? = nil,
        padding: CGFloat = 5
    ) -> StyleSheet {
        var theme = Theme.fallback
        theme.typography = TypographyConfig(
            preset: .reading,
            bodyFamily: "Avenir",
            bodySize: 18,
            monoFamily: monoFamily,
            inlineCodeFamily: inlineFamily,
            inlineCodePadding: padding
        )
        return StyleSheet(
            theme: theme,
            appearance: NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing()
        )
    }

    private func bands(_ sheet: StyleSheet, padding: CGFloat? = nil) -> [CGRect] {
        let source = "Prose with `code-marker` inside it.\n"
        let storage = NSTextStorage(string: source)
        let view = MarkdownTextView(
            frame: NSRect(x: 0, y: 0, width: 620, height: 200),
            storage: storage,
            styleSheet: sheet
        )
        view.mode = .read
        view.update(
            document: MarkdownParser.parse(source),
            dirty: DirtySet(ranges: [NSRange(location: 0, length: storage.length)], isWholesale: true)
        )
        view.prepareForDisplay()
        let layout = view.textLayoutManager
        layout?.ensureLayout(for: layout!.documentRange)
        var found: [CGRect] = []
        layout?.enumerateTextLayoutFragments(from: layout!.documentRange.location, options: []) { fragment in
            let bands = padding.map { fragment.inlineCodePillBands(at: .zero, padX: $0) }
                ?? fragment.inlineCodePillBands(at: .zero)
            if !bands.isEmpty { found = bands; return false }
            return true
        }
        return found
    }

    @Test func thePaddingSettingWidensThePill() throws {
        let tight = try #require(bands(sheet(), padding: 0).first)
        let wide = try #require(bands(sheet(), padding: 12).first)
        #expect(abs((wide.width - tight.width) - 24) < 0.01, "12 pt each side adds 24 to the band")
        #expect(tight.minX > wide.minX)
    }

    @Test func theSheetExposesTheClampedPadding() {
        #expect(sheet(padding: 5).inlineCodePadding == 5)
        #expect(sheet(padding: 40).inlineCodePadding == 12)
        #expect(sheet(padding: -3).inlineCodePadding == 0)
    }

    @Test func inlineCodeCanUseItsOwnFamily() throws {
        let shared = sheet(monoFamily: "SF Mono Powerline", inlineFamily: nil)
        #expect(shared.inlineCodeFont(blockPointSize: 18).familyName == shared.monoFont().familyName)

        let own = sheet(monoFamily: "SF Mono Powerline", inlineFamily: "Menlo")
        #expect(own.inlineCodeFont(blockPointSize: 18).familyName == "Menlo")
        #expect(own.monoFont().familyName != "Menlo", "code blocks keep their own face")
    }

    @Test func aFamilyEqualToTheCodeFaceIsNotResolvedTwice() {
        let same = sheet(monoFamily: "Menlo", inlineFamily: "Menlo")
        #expect(same.inlineCodeFont(blockPointSize: 18).fontName == same.monoFont().fontName)
    }

    @Test func inlineCodeStillScalesWithTheBlock() {
        let style = sheet(inlineFamily: "Menlo")
        let body = style.inlineCodeFont(blockPointSize: 18).pointSize
        let heading = style.inlineCodeFont(blockPointSize: 27).pointSize
        #expect(abs(heading / body - 1.5) < 0.02)
    }

    @Test func theNewFieldsRoundTrip() throws {
        var values = Preferences_Values()
        values.typography.inlineCodeFamily = "Menlo"
        values.typography.inlineCodePadding = 9
        let decoded = try JSONDecoder().decode(
            TypographyConfig.self, from: JSONEncoder().encode(values.typography)
        )
        #expect(decoded.inlineCodeFamily == "Menlo")
        #expect(decoded.inlineCodePadding == 9)
    }

    @Test func olderTypographyKeepsItsChoicesAndGetsTheDefaults() throws {
        let old = Data(#"{"preset":"reading","bodySize":19,"scaleRatio":1.333,"lineHeightMultiple":1.8,"measureCharacters":120,"monoFamily":"SF Mono","monoSizeAdjust":0.88,"monoLigatures":false,"opticalMargins":true,"mathScale":1.0}"#.utf8)
        let typography = try JSONDecoder().decode(TypographyConfig.self, from: old)
        #expect(typography.bodySize == 19)
        #expect(typography.inlineCodeFamily == nil)
        #expect(typography.inlineCodePadding == 5)
    }
}

/// A tiny stand-in so the round-trip test does not need the app module.
private struct Preferences_Values {
    var typography = TypographyConfig()
}
