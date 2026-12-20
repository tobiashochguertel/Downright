import AppKit
import Foundation
import MarkdownCore
import Testing

@testable import MarkdownRender
@testable import DownrightApp

/// Reading typography: prose weight, heading weight, and a heading scale that
/// stops shouting.
///
/// The concept is in `Docs/READING-TYPOGRAPHY.md`. The two settings exist
/// because a family's Light or Medium face is part of choosing that family, and
/// the scale because a type ratio is not a licence to a 42 pt H1.
@Suite("Reading typography", .serialized)
@MainActor
struct ReadingTypographyTests {
    private func sheet(
        family: String? = "Avenir",
        bodySize: CGFloat = 18,
        ratio: CGFloat = 1.333,
        bodyWeight: TypographyConfig.ProseWeight = .regular,
        headingWeight: TypographyConfig.HeadingWeight? = nil
    ) -> StyleSheet {
        var theme = Theme.fallback
        theme.typography = TypographyConfig(
            preset: .reading,
            bodyFamily: family,
            bodySize: bodySize,
            bodyWeight: bodyWeight,
            headingWeight: headingWeight,
            scaleRatio: ratio
        )
        return StyleSheet(
            theme: theme,
            appearance: NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing()
        )
    }

    // MARK: - Weights

    @Test func proseWeightIsHonouredAndStaysInTheFamily() throws {
        let light = sheet(bodyWeight: .light)
        let medium = sheet(bodyWeight: .medium)

        #expect(light.bodyFont().familyName == "Avenir")
        #expect(medium.bodyFont().familyName == "Avenir")
        #expect(light.bodyFont().fontName != medium.bodyFont().fontName)
    }

    @Test func theDefaultBodyWeightKeepsTheDesignedPage() {
        #expect(TypographyConfig.default.bodyWeight == .regular)
        #expect(TypographyConfig.default.headingWeight == nil)
    }

    @Test func aHeadingWeightReplacesTheDesignedHierarchy() throws {
        let designed = sheet()
        let regular = sheet(headingWeight: .regular)
        let bold = sheet(headingWeight: .bold)

        // Designed: bold to H3, semibold H4–H5.
        #expect(designed.headingFont(level: 1).fontDescriptor.symbolicTraits.contains(.bold))
        // The preference wins for levels 1–5.
        #expect(!regular.headingFont(level: 1).fontDescriptor.symbolicTraits.contains(.bold))
        #expect(bold.headingFont(level: 4).fontDescriptor.symbolicTraits.contains(.bold))
        // H6 stays the italic note, whatever the preference says.
        #expect(bold.headingFont(level: 6).fontDescriptor.symbolicTraits.contains(.italic))
    }

    @Test func everyHeadingWeightKeepsTheFamily() {
        for weight in TypographyConfig.HeadingWeight.allCases {
            let style = sheet(family: "Georgia", headingWeight: weight)
            #expect(style.headingFont(level: 1).familyName == "Georgia")
        }
    }

    // MARK: - Custom pages

    @Test func aSavedCustomPageResolvesToAnUprightRegularFace() {
        // The reported saved page: SF Pro at 18 pt, regular weight, no heading
        // weight, 1.333 scale, 1.8 leading, 120 characters.
        let style = sheet(
            family: "SF Pro", bodySize: 18, ratio: 1.333,
            bodyWeight: .regular, headingWeight: nil
        )
        let body = style.bodyFont()
        #expect(body.pointSize == 18)
        #expect(!body.fontDescriptor.symbolicTraits.contains(.bold))
        #expect(!body.fontDescriptor.symbolicTraits.contains(.italic))
        #expect(!NSFontManager.shared.traits(of: body).contains(.boldFontMask))
        // No heading weight keeps the designed hierarchy instead of flattening it.
        #expect(style.headingFont(level: 1).fontDescriptor.symbolicTraits.contains(.bold))
    }

    @Test func regularWeightPicksTheRegularFaceOfAnInstalledFamily() {
        let style = sheet(family: "Avenir", bodyWeight: .regular)
        let body = style.bodyFont()
        #expect(body.familyName == "Avenir")
        #expect(!NSFontManager.shared.traits(of: body).contains(.boldFontMask))
        #expect(!NSFontManager.shared.traits(of: body).contains(.italicFontMask))
    }

    @Test func aHeavyCustomPageIsRecognised() {
        var typography = TypographyConfig.default
        typography.bodySize = 18
        typography.measureCharacters = 120
        typography.scaleRatio = 1.333
        typography.lineHeightMultiple = 1.8
        #expect(typography.pagePreset == nil)
        #expect(typography.readsHeavy)
    }

    @Test func presetsAndModestCustomPagesStayComfortable() {
        #expect(!TypographyConfig.default.readsHeavy)
        for preset in TypographyConfig.PagePreset.allCases {
            var typography = TypographyConfig.default
            typography.apply(preset)
            #expect(!typography.readsHeavy, "\(preset) must not be reported as heavy")
        }
        var modest = TypographyConfig.default
        modest.bodySize = 17
        modest.measureCharacters = 80
        modest.lineHeightMultiple = 1.65
        #expect(!modest.readsHeavy)
    }

    @Test func settingsOnlyGuideAHeavyPageBackToBookOrWorking() {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }

        func hasGuidanceNote() -> Bool {
            PreferencesForms.typography().contains {
                if case .note(let text) = $0 { return text.contains("Book") }
                return false
            }
        }

        Preferences.shared.update { $0.typography = .default }
        #expect(!hasGuidanceNote())

        Preferences.shared.update {
            $0.typography.bodySize = 18
            $0.typography.measureCharacters = 120
            $0.typography.scaleRatio = 1.333
            $0.typography.lineHeightMultiple = 1.8
        }
        #expect(hasGuidanceNote())
    }

    // MARK: - Scale

    @Test func anH1StopsAtAReasonableSize() {
        // The reported configuration: 18 pt body at ratio 1.333 used to give a
        // 42.7 pt H1. The flatter scale puts it near 34 pt.
        let style = sheet(bodySize: 18, ratio: 1.333)
        let h1 = style.headingFont(level: 1).pointSize
        #expect(h1 < 36, "an H1 at \(h1) pt is a poster, not a title")
        #expect(h1 > 30, "an H1 at \(h1) pt has stopped being a heading")
    }

    @Test func theScaleStaysMonotonicAtEveryRatio() {
        for ratio in [CGFloat(1.2), 1.25, 1.333] {
            let style = sheet(bodySize: 16, ratio: ratio)
            let sizes = (1...6).map { style.headingFont(level: $0).pointSize }
            for level in 1..<6 {
                #expect(sizes[level - 1] > sizes[level], "ratio \(ratio): H\(level) not larger than H\(level + 1)")
            }
        }
    }

    // MARK: - Persistence

    @Test func theNewFieldsRoundTripAndOlderFilesKeepTheirChoices() throws {
        var values = Preferences.Values()
        values.typography.bodyWeight = .light
        values.typography.headingWeight = .semibold
        let decoded = try JSONDecoder().decode(
            Preferences.Values.self, from: JSONEncoder().encode(values)
        )
        #expect(decoded.typography.bodyWeight == .light)
        #expect(decoded.typography.headingWeight == .semibold)

        // A typography object written before these fields existed keeps every
        // choice it does have instead of failing whole and resetting.
        let old = Data("""
        {"preset":"reading","bodySize":19,"scaleRatio":1.333,"lineHeightMultiple":1.8,
         "measureCharacters":120,"monoFamily":"SF Mono","monoSizeAdjust":0.88,
         "monoLigatures":false,"opticalMargins":true,"mathScale":1.0}
        """.utf8)
        let typography = try JSONDecoder().decode(TypographyConfig.self, from: old)
        #expect(typography.bodySize == 19)
        #expect(typography.measureCharacters == 120)
        #expect(typography.bodyWeight == .regular)
        #expect(typography.headingWeight == nil)
    }

    @Test func theStyleSheetFollowsTheStoredPreferences() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }

        Preferences.shared.update {
            $0.typography.bodyWeight = .medium
            $0.typography.headingWeight = .regular
        }
        let style = DocumentWindowController.baseStyleSheet(
            theme: .fallback,
            appearance: NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing()
        )
        #expect(!style.headingFont(level: 1).fontDescriptor.symbolicTraits.contains(.bold))
    }
}
