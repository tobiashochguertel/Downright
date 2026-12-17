import AppKit
import MarkdownRender
import Testing

@testable import DownrightApp

/// The app-level sheet factory is the single place theme tokens and app-only
/// display preferences meet; document surfaces delegate to it.
@Suite("App theme resolver", .serialized)
@MainActor
struct AppThemeTests {
    @Test func appThemeAppliesReaderPreferencesAndThemeTokens() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.typography.bodySize = 19
            $0.inlineCodeBorders = false
            $0.inlineCodeBackgroundEnabled = false
            $0.inlineCodeBackgroundColor = "#123456"
        }
        let aqua = try #require(NSAppearance(named: .aqua))
        let theme = try #require(ThemeStore.shared.themes.first { $0.name == "Paper Light" })
        let sheet = AppTheme.styleSheet(theme: theme, appearance: aqua)

        #expect(sheet.bodyFont().pointSize == 19)
        #expect(!sheet.inlineCodeBorders)
        #expect(!sheet.inlineCodeBackgroundEnabled)
        #expect(sheet.inlineCodeBackground.themeColorHex.lowercased().hasPrefix("#123456"))
        let base = DocumentWindowController.baseStyleSheet(theme: theme, appearance: aqua)
        #expect(base.bodyFont().pointSize == sheet.bodyFont().pointSize)
        #expect(base.inlineCodeBorders == sheet.inlineCodeBorders)
        #expect(base.inlineCodeBackgroundEnabled == sheet.inlineCodeBackgroundEnabled)
        #expect(base.inlineCodeBackground.themeColorHex == sheet.inlineCodeBackground.themeColorHex)
    }

    @Test func appThemePreservesExplicitTypographyAndMotionOverrides() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update { $0.inlineCodeBackgroundEnabled = true }

        var typography = TypographyConfig.default
        typography.bodySize = 15
        let sheet = AppTheme.styleSheet(
            theme: .fallback,
            appearance: try #require(NSAppearance(named: .darkAqua)),
            typography: typography,
            reduceMotionOverride: true
        )
        #expect(sheet.bodyFont().pointSize == 15)
        #expect(sheet.reduceMotion)
        #expect(sheet.inlineCodeBackgroundEnabled)
        #expect(sheet.inlineCodeBackgroundOverride == nil)
    }

    @Test func distinctThemesResolveDistinctPaletteTokensThroughTheSameFactory() throws {
        let light = try #require(ThemeStore.shared.themes.first { $0.name == "Paper Light" })
        let dark = try #require(ThemeStore.shared.themes.first { $0.name == "Warm Dark" })
        let aqua = try #require(NSAppearance(named: .aqua))
        let darkAqua = try #require(NSAppearance(named: .darkAqua))
        let lightSheet = AppTheme.styleSheet(theme: light, appearance: aqua)
        let darkSheet = AppTheme.styleSheet(theme: dark, appearance: darkAqua)
        #expect(lightSheet.background.themeColorHex != darkSheet.background.themeColorHex)
        #expect(lightSheet.text.themeColorHex != darkSheet.text.themeColorHex)
        // Palette resolution still goes through StyleSheet, with the app-level
        // sheet only adding preferences on top of the same token values.
        let rawLight = StyleSheet(theme: light, appearance: aqua)
        #expect(lightSheet.background.themeColorHex == rawLight.background.themeColorHex)
        #expect(lightSheet.text.themeColorHex == rawLight.text.themeColorHex)
    }
}
