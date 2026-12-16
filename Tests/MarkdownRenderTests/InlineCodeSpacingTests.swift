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

    private func layoutSource(_ source: String, sheet: StyleSheet) throws -> (
        view: MarkdownTextView, line: NSTextLineFragment, band: CGRect?
    ) {
        let text = source as NSString
        let storage = NSTextStorage(string: source)
        let view = MarkdownTextView(
            frame: NSRect(x: 0, y: 0, width: 620, height: 400),
            storage: storage,
            styleSheet: sheet
        )
        view.mode = .read
        view.update(
            document: MarkdownParser.parse(source),
            dirty: DirtySet(ranges: [NSRange(location: 0, length: text.length)], isWholesale: true)
        )
        view.prepareForDisplay()
        let layout = try #require(view.textLayoutManager)
        layout.ensureLayout(for: layout.documentRange)
        var foundLine: NSTextLineFragment?
        var foundBand: CGRect?
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { fragment in
            let bands = fragment.inlineCodePillBands(
                at: .zero, padX: sheet.inlineCodePadding
            )
            guard let band = bands.first else { return true }
            foundBand = band
            foundLine = fragment.textLineFragments.first {
                $0.typographicBounds.intersects(band)
            }
            return false
        }
        return (view, try #require(foundLine), foundBand)
    }

    private func firstCodePosition(in line: NSTextLineFragment) throws -> (start: CGFloat, end: CGFloat) {
        let string = line.attributedString
        var range = NSRange(location: NSNotFound, length: 0)
        string.enumerateAttribute(
            .drInlineCode, in: NSRange(location: 0, length: string.length)
        ) { value, candidate, stop in
            guard value != nil else { return }
            range = candidate
            stop.pointee = true
        }
        #expect(range.location != NSNotFound, "the source has an inline code span")
        let start = line.locationForCharacter(at: range.location).x
        let end = line.locationForCharacter(at: range.upperBound - 1).x
            + (line.locationForCharacter(at: range.upperBound).x - line.locationForCharacter(at: range.location).x) / CGFloat(range.length)
        return (start, end)
    }

    private func position(of substring: String, in line: NSTextLineFragment) throws -> CGFloat {
        let string = line.attributedString.string as NSString
        let range = string.range(of: substring)
        try #require(range.location != NSNotFound, "the line contains \(substring)")
        return line.locationForCharacter(at: range.location).x
    }

    @Test func inlineCodeKeepsTheBodyBaselineAndLineHeight() throws {
        let sheet = sheet()
        let source = "AA `code` BB\n"
        let result = try layoutSource(source, sheet: sheet)
        let line = result.line
        let band = try #require(result.band)
        let object = try firstCodePosition(in: line)
        let codeFont = sheet.inlineCodeFont(blockPointSize: sheet.bodyFont().pointSize)

        // Baseline: code and prose share the same line baseline.
        let baseline = line.locationForCharacter(at: 0).y
        #expect(abs(line.locationForCharacter(at: 5).y - baseline) < 0.01)

        // Line box height is unchanged by inline code (the sheet fixes 26pt).
        #expect(abs(line.typographicBounds.height - sheet.lineHeight) < 0.01)

        // Pill hugs the code glyphs, stays inside the line box, and is centred
        // on the code font's ascent/descent rather than the whole line.
        #expect(band.minY >= line.typographicBounds.minY - 0.01)
        #expect(band.maxY <= line.typographicBounds.maxY + 0.01)
        #expect(band.height < line.typographicBounds.height)
        #expect(band.minY > line.typographicBounds.minY + 1)
        let expectedTop = line.typographicBounds.minY + baseline - codeFont.ascender
            - RenderMetrics.inlineCodePillPadY
        #expect(abs(band.minY - max(line.typographicBounds.minY, expectedTop)) < 0.1)
        // TextKit reports the first glyph after our kerned neighbour half a
        // kern early, so the true glyph start is start + pad/2 and the band
        // starts one pad before that: start - pad/2 in reported coordinates.
        #expect(abs(band.minX - (object.start - sheet.inlineCodePadding / 2)) < 0.1)
    }

    @Test func inlineCodeSpacingReservesLayoutAirOnBothSides() throws {
        let zero = try layoutSource("AA `code` BB\n", sheet: sheet(padding: 0))
        let padded = try layoutSource("AA `code` BB\n", sheet: sheet(padding: 5))
        let wide = try layoutSource("AA `code` BB\n", sheet: sheet(padding: 12))
        let zeroCode = try firstCodePosition(in: zero.line)
        let paddedCode = try firstCodePosition(in: padded.line)
        let wideCode = try firstCodePosition(in: wide.line)
        // TextKit reports the first glyph after a kerned neighbour half a
        // kern early; the physical shift is the full padding.
        #expect(abs((paddedCode.start - zeroCode.start) - 2.5) < 0.1)
        #expect(abs((wideCode.start - zeroCode.start) - 6) < 0.1)

        let zeroBand = try #require(zero.band)
        let paddedBand = try #require(padded.band)
        let wideBand = try #require(wide.band)
        #expect(abs((paddedBand.width - zeroBand.width) - 10) < 0.1)
        #expect(abs((wideBand.width - zeroBand.width) - 24) < 0.1)
        #expect(abs(paddedBand.minX - zeroBand.minX) < 0.1, "pill left stays at the original code edge")
        #expect(abs(wideBand.minX - zeroBand.minX) < 0.1)
        #expect(abs((paddedBand.maxX - zeroBand.maxX) - 10) < 0.1)
        #expect(abs((wideBand.maxX - zeroBand.maxX) - 24) < 0.1)

        // The trailing source space moves by both sides' reserved air, while
        // the pill ends exactly at that space: it cannot overlap the next word.
        let zeroNext = try position(of: "BB", in: zero.line)
        let paddedNext = try position(of: "BB", in: padded.line)
        let wideNext = try position(of: "BB", in: wide.line)
        #expect(abs((paddedNext - zeroNext) - 10) < 0.1)
        #expect(abs((wideNext - zeroNext) - 24) < 0.1)
        #expect(paddedBand.maxX <= paddedNext + 0.1)
        #expect(wideBand.maxX <= wideNext + 0.1)
    }

    @Test func inlineCodeSpacingAroundBoldItalicAndLinksDoesNotChangeLineHeight() throws {
        let sheet = sheet()
        let source = "Plain **bold** `code` *italic* [link](https://example.com)\n"
        let result = try layoutSource(source, sheet: sheet)
        let line = result.line
        let band = try #require(result.band)
        #expect(abs(line.typographicBounds.height - sheet.lineHeight) < 0.01)
        #expect(band.minX >= line.typographicBounds.minX - 0.01)
        #expect(band.maxX <= line.typographicBounds.maxX + 0.01)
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
