import AppKit
import Foundation
import Testing

@testable import MarkdownRender

/// A reading preset sets a coherent page in one choice, and the measure row
/// says when a line is too long to read comfortably.
///
/// The concept is in `Docs/READING-TYPOGRAPHY.md`: "A reader should not have to
/// find four rows to get a comfortable page", and "past ~90 characters the
/// return sweep misses".
@MainActor
struct PagePresetTests {
    @Test func eachPresetSetsItsOwnCoherentPage() {
        for preset in TypographyConfig.PagePreset.allCases {
            var typography = TypographyConfig(bodySize: 22, lineHeightMultiple: 1.9, measureCharacters: 100)
            typography.apply(preset)

            let wanted = preset.values
            #expect(typography.bodySize == wanted.bodySize)
            #expect(typography.measureCharacters == wanted.measureCharacters)
            #expect(typography.lineHeightMultiple == wanted.lineHeightMultiple)
            #expect(typography.bodyWeight == wanted.bodyWeight)
            #expect(typography.headingWeight == wanted.headingWeight)
            #expect(typography.pagePreset == preset)
        }
    }

    @Test func aPresetLeavesFamilyAndCodeAlone() {
        var typography = TypographyConfig(
            bodyFamily: "Avenir",
            monoFamily: "JetBrainsMonoNL Nerd Font Mono",
            monoSizeAdjust: 0.92
        )
        typography.apply(.book)

        #expect(typography.bodyFamily == "Avenir")
        #expect(typography.monoFamily == "JetBrainsMonoNL Nerd Font Mono")
        #expect(typography.monoSizeAdjust == 0.92)
    }

    @Test func changingOneTokenMakesItCustom() {
        var typography = TypographyConfig()
        typography.apply(.book)
        #expect(typography.pagePreset == .book)

        typography.lineHeightMultiple = 1.9
        #expect(typography.pagePreset == nil, "an edited page is Custom, not the preset it started from")
    }

    @Test func thePresetsDifferWhereItMatters() {
        let book = TypographyConfig.PagePreset.book.values
        let working = TypographyConfig.PagePreset.working.values
        let dense = TypographyConfig.PagePreset.dense.values

        #expect(book.measureCharacters < working.measureCharacters)
        #expect(working.measureCharacters < dense.measureCharacters)
        #expect(book.bodySize > working.bodySize)
        #expect(working.bodySize > dense.bodySize)
        #expect(book.lineHeightMultiple > dense.lineHeightMultiple)
        #expect(dense.headingWeight == .regular, "dense pages do not want bold headings")
    }

    @Test func aLongMeasureIsLabelledWide() {
        #expect(TypographyConfig.measureTitle(70) == "70 characters")
        #expect(TypographyConfig.measureTitle(TypographyConfig.wideMeasureThreshold) == "90 characters")
        #expect(TypographyConfig.measureTitle(115) == "115 characters — wide")
        #expect(TypographyConfig.measureTitle(TypographyConfig.fullWidthMeasure) == "Full width")
    }

    @Test func aPresetSurvivesEncoding() throws {
        var typography = TypographyConfig()
        typography.apply(.dense)
        let decoded = try JSONDecoder().decode(
            TypographyConfig.self, from: JSONEncoder().encode(typography)
        )
        #expect(decoded.pagePreset == .dense)
    }
}
