import AppKit
import MarkdownRender
import Testing

@testable import DownrightApp

/// GitHub Light and Dark are bundled themes and pair through the existing
/// Follow system appearance setting.
@Suite("GitHub themes", .serialized)
@MainActor
struct GitHubThemeTests {
    @Test func githubThemesAreBundledAndPairWithFollowSystemAppearance() throws {
        let names = Set(ThemeStore.shared.themes.map(\.name))
        #expect(names.contains("GitHub Light"))
        #expect(names.contains("GitHub Dark"))
        let light = try #require(ThemeStore.shared.themes.first { $0.name == "GitHub Light" })
        let dark = try #require(ThemeStore.shared.themes.first { $0.name == "GitHub Dark" })
        #expect(light.appearance == .light)
        #expect(dark.appearance == .dark)

        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.themeName = "GitHub Light"
            $0.darkThemeName = "GitHub Dark"
            $0.followsSystemAppearance = true
        }
        let aqua = try #require(NSAppearance(named: .aqua))
        let darkAqua = try #require(NSAppearance(named: .darkAqua))
        #expect(Preferences.shared.themeName(for: aqua) == "GitHub Light")
        #expect(Preferences.shared.themeName(for: darkAqua) == "GitHub Dark")

        Preferences.shared.update { $0.followsSystemAppearance = false }
        #expect(Preferences.shared.themeName(for: darkAqua) == "GitHub Light",
                "turning off Follow keeps the chosen explicit light theme")
    }

    @Test func bundledThemesStillPassContrastValidation() {
        for name in ["GitHub Light", "GitHub Dark"] {
            let theme = ThemeStore.shared.themes.first { $0.name == name }
            #expect(theme != nil)
            #expect(theme?.semanticContrastFailures() == [], "\(name) has low-contrast essential text")
        }
    }
}
