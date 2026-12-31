import AppKit
import Foundation
import MarkdownRender
import NativeUITestSupport
import Testing

@testable import DownrightApp

@Suite("Header appearance switch", .serialized)
@MainActor
struct HeaderAppearanceSwitchTests {
    private func withRestoredPreferences(_ body: () throws -> Void) rethrows {
        let previous = Preferences.shared.values
        let previousTheme = ThemeStore.shared.current.name
        defer {
            Preferences.shared.update { $0 = previous }
            ThemeStore.shared.select(named: previousTheme)
        }
        try body()
    }

    @Test func appearanceModeRoundTripsAndProjectsLegacyFlag() throws {
        var values = Preferences.Values()
        #expect(values.appearanceMode == .system)
        #expect(values.followsSystemAppearance)

        values.appearanceMode = .dark
        #expect(!values.followsSystemAppearance)
        let encoded = try JSONEncoder().encode(values)
        let decoded = try JSONDecoder().decode(Preferences.Values.self, from: encoded)
        #expect(decoded.appearanceMode == .dark)
        #expect(!decoded.followsSystemAppearance)

        let aqua = try #require(NSAppearance(named: .aqua))
        let darkAqua = try #require(NSAppearance(named: .darkAqua))
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.themeName = "Paper Light"
            $0.darkThemeName = "Warm Dark"
            $0.appearanceMode = .light
        }
        #expect(Preferences.shared.themeName(for: darkAqua) == "Paper Light")
        Preferences.shared.update { $0.appearanceMode = .dark }
        #expect(Preferences.shared.themeName(for: aqua) == "Warm Dark")
        Preferences.shared.update { $0.appearanceMode = .system }
        #expect(Preferences.shared.themeName(for: darkAqua) == "Warm Dark")
        #expect(Preferences.shared.themeName(for: aqua) == "Paper Light")
    }

    @Test func legacyFollowSystemPreferenceDecodesAndRepairs() throws {
        let repaired = try JSONDecoder().decode(
            Preferences.Values.self,
            from: Data(#"{"followsSystemAppearance":false}"#.utf8)
        )
        #expect(repaired.appearanceMode == .system, "the one-time repair still defaults to System")

        let explicitLight = try JSONDecoder().decode(
            Preferences.Values.self,
            from: Data(#"{"appearancePreferenceVersion":1,"followsSystemAppearance":false}"#.utf8)
        )
        #expect(explicitLight.appearanceMode == .light)

        let explicitDark = try JSONDecoder().decode(
            Preferences.Values.self,
            from: Data(#"{"appearancePreferenceVersion":1,"appearanceMode":"dark"}"#.utf8)
        )
        #expect(explicitDark.appearanceMode == .dark)
        #expect(!explicitDark.followsSystemAppearance)
    }

    @Test func toolbarButtonAndMenuReflectAndApplyAllThreeModes() throws {
        try withRestoredPreferences {
            Preferences.shared.update {
                $0.themeName = "Paper Light"
                $0.darkThemeName = "Warm Dark"
                $0.appearanceMode = .system
            }
            let app = AppDelegate()
            let controller = DocumentWindowController()
            defer { controller.close() }
            let window = try #require(controller.window)
            window.layoutIfNeeded()

            let button = try #require(controller.toolbarAppearanceButton)
            #expect(button.symbolName == "circle.lefthalf.filled")
            #expect(button.accessibilityLabel() == L10n.tr("Appearance: %@", L10n.appearanceModeTitle(.system)))
            #expect(button.toolTip == L10n.tr("Choose System, Light or Dark appearance"))

            var menu = controller.makeAppearanceMenu()
            #expect(menu.items.map(\.title) == AppearanceMode.allCases.map(L10n.appearanceModeTitle))
            #expect(menu.items.map(\.state) == [.on, .off, .off])

            // Selecting Dark from the menu pins the dark appearance and palette.
            let darkItem = try #require(menu.items.first { $0.representedObject as? String == "dark" })
            controller.selectAppearanceMode(darkItem)
            app.applySelectedTheme()
            window.layoutIfNeeded()
            #expect(Preferences.shared.values.appearanceMode == .dark)
            #expect(controller.activeStyleSheet.appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            #expect(button.symbolName == "moon")
            #expect(button.accessibilityLabel() == L10n.tr("Appearance: %@", L10n.appearanceModeTitle(.dark)))
            #expect(ThemeStore.shared.current.name == "Warm Dark")

            menu = controller.makeAppearanceMenu()
            #expect(menu.items.map(\.state) == [.off, .off, .on])

            // Selecting Light overrides the system and uses the light palette.
            let lightItem = try #require(menu.items.first { $0.representedObject as? String == "light" })
            controller.selectAppearanceMode(lightItem)
            app.applySelectedTheme()
            window.layoutIfNeeded()
            #expect(Preferences.shared.values.appearanceMode == .light)
            #expect(controller.activeStyleSheet.appearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua)
            #expect(button.symbolName == "sun.max")
            #expect(ThemeStore.shared.current.name == "Paper Light")

            // Selecting System restores following macOS and checks that entry.
            let systemItem = try #require(controller.makeAppearanceMenu().items.first {
                $0.representedObject as? String == "system"
            })
            controller.selectAppearanceMode(systemItem)
            app.applySelectedTheme()
            window.layoutIfNeeded()
            #expect(Preferences.shared.values.appearanceMode == .system)
            #expect(window.appearance == nil)
            #expect(controller.makeAppearanceMenu().items.map(\.state) == [.on, .off, .off])
        }
    }

    @Test func headerControlOpensMenuAndSelectsModeInARealWindow() async throws {
        try await UIDriver.withDocument("# Title\n\nBody.\n") { ui in
            let previous = Preferences.shared.values
            let previousTheme = ThemeStore.shared.current.name
            defer {
                Preferences.shared.update { $0 = previous }
                ThemeStore.shared.select(named: previousTheme)
            }
            Preferences.shared.update {
                $0.themeName = "Paper Light"
                $0.darkThemeName = "Warm Dark"
                $0.appearanceMode = .system
            }
            ui.layout()
            let button = try #require(ui.controller.toolbarAppearanceButton)
            var presented: NSMenu?
            var anchor: NSView?
            ui.controller.appearanceMenuPresenter = { menu, view in
                presented = menu
                anchor = view
            }

            // Use the real control. Its point is expressed in window coordinates
            // because the toolbar lives in the frame view, not the content view.
            if let window = button.window {
                let rect = button.convert(button.bounds, to: nil)
                let point = NSPoint(x: rect.midX, y: rect.midY)
                try ui.input.click(at: point)
                if presented == nil {
                    // Some headless hosts do not route synthetic clicks into the
                    // toolbar's private frame hierarchy; exercise the same target
                    // and action directly.
                    button.performClick(nil)
                }
                #expect(window.isKeyWindow == false)
            }
            let menu = try #require(presented)
            #expect(anchor === button)
            #expect(menu.items.map(\.title) == AppearanceMode.allCases.map(L10n.appearanceModeTitle))
            #expect(menu.items.map(\.state) == [.on, .off, .off])

            let dark = try #require(menu.items.first { $0.representedObject as? String == "dark" })
            try ui.input.sendAction(try #require(dark.action), to: dark.target, from: dark)
            ui.layout()
            #expect(Preferences.shared.values.appearanceMode == .dark)
            #expect(button.symbolName == "moon")
            #expect(ui.controller.activeStyleSheet.appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            #expect(ui.controller.verticalTabsSidebar?.styleSheet.appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)

            try ui.input.sendAction(button.action!, to: button.target, from: button)
            let reopened = try #require(presented)
            #expect(reopened.items.map(\.state) == [.off, .off, .on])
        }
    }
}
