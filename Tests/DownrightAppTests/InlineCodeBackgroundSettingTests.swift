import AppKit
import MarkdownRender
import Testing

@testable import DownrightApp

/// The inline-code background toggle and colour picker persist in Preferences
/// and reach every live document style sheet.
@Suite("Inline code background setting", .serialized)
@MainActor
struct InlineCodeBackgroundSettingTests {
    @Test func thePreferencesDefaultOnAndRoundTrip() throws {
        let defaults = try JSONDecoder().decode(
            Preferences.Values.self,
            from: Data("{}".utf8)
        )
        #expect(defaults.inlineCodeBackgroundEnabled, "the tinted background is the default")
        #expect(defaults.inlineCodeBackgroundColor == nil)

        var values = Preferences.Values()
        values.inlineCodeBackgroundEnabled = false
        values.inlineCodeBackgroundColor = "#123456"
        let decoded = try JSONDecoder().decode(
            Preferences.Values.self,
            from: JSONEncoder().encode(values)
        )
        #expect(!decoded.inlineCodeBackgroundEnabled)
        #expect(decoded.inlineCodeBackgroundColor == "#123456")
    }

    @Test func baseStyleSheetCarriesTheToggleAndColourOverride() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        let appearance = NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing()

        Preferences.shared.update {
            $0.inlineCodeBackgroundEnabled = false
            $0.inlineCodeBackgroundColor = "#123456"
        }
        let off = DocumentWindowController.baseStyleSheet(theme: .fallback, appearance: appearance)
        #expect(!off.inlineCodeBackgroundEnabled)
        #expect(off.inlineCodeBackground.themeColorHex.lowercased().hasPrefix("#123456"))

        Preferences.shared.update {
            $0.inlineCodeBackgroundEnabled = true
            $0.inlineCodeBackgroundColor = nil
        }
        let themeDefault = DocumentWindowController.baseStyleSheet(
            theme: .fallback, appearance: appearance
        )
        #expect(themeDefault.inlineCodeBackgroundEnabled)
        #expect(themeDefault.inlineCodeBackgroundOverride == nil)

        Preferences.shared.update { $0.inlineCodeBackgroundColor = "not-a-colour" }
        let invalid = DocumentWindowController.baseStyleSheet(theme: .fallback, appearance: appearance)
        #expect(invalid.inlineCodeBackgroundOverride == nil, "an invalid override falls back to the theme")
    }

    @Test func changingTheSettingAppliesToAnOpenDocument() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("inline-code-background-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("doc.md")
        try "Prose with `inline code` here.\n".write(to: file, atomically: true, encoding: .utf8)

        Preferences.shared.update {
            $0.inlineCodeBackgroundEnabled = true
            $0.inlineCodeBackgroundColor = nil
        }
        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(file, mode: .read)
        #expect(controller.primaryContainer.textView.styleSheet.inlineCodeBackgroundEnabled)

        Preferences.shared.update {
            $0.inlineCodeBackgroundEnabled = false
            $0.inlineCodeBackgroundColor = "#0a0b0c"
        }
        let sheet = controller.primaryContainer.textView.styleSheet
        #expect(!sheet.inlineCodeBackgroundEnabled)
        #expect(sheet.inlineCodeBackground.themeColorHex.lowercased().hasPrefix("#0a0b0c"))
    }

    @Test func settingsRowsExposeTheToggleAndColourPicker() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.inlineCodeBackgroundEnabled = true
            $0.inlineCodeBackgroundColor = nil
        }
        let rows = PreferencesForms.typography()
        var toggle: (get: () -> Bool, set: (Bool) -> Void)?
        var color: (get: () -> String, set: (String) -> Void)?
        for row in rows {
            switch row {
            case .toggle(let title, _, let get, let set)
                where title == L10n.tr("Show inline code background"):
                toggle = (get, set)
            case .color(let title, _, let get, let set)
                where title == L10n.tr("Inline code background color"):
                color = (get, set)
            default:
                break
            }
        }
        let toggleRow = try #require(toggle, "Typography must expose the background toggle")
        let colorRow = try #require(color, "Typography must expose a colour well")
        #expect(toggleRow.get())
        toggleRow.set(false)
        #expect(!Preferences.shared.values.inlineCodeBackgroundEnabled)
        #expect(!toggleRow.get())

        let themeHex = colorRow.get()
        #expect(NSColor(hexString: themeHex) != nil, "the default well shows the theme colour")
        colorRow.set("#445566")
        #expect(Preferences.shared.values.inlineCodeBackgroundColor == "#445566")
        #expect(colorRow.get().lowercased().hasPrefix("#445566"))
    }

    @Test func theSettingsTypographySampleReflectsTheBackground() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.inlineCodeBackgroundEnabled = true
            $0.inlineCodeBackgroundColor = "#335577"
        }
        let on = TypographyPreviewView()
        let onColor = try #require(on.inlineCodeSampleBackgroundForTesting)
        #expect(onColor.themeColorHex.lowercased().hasPrefix("#335577"))

        Preferences.shared.update { $0.inlineCodeBackgroundEnabled = false }
        let off = TypographyPreviewView()
        #expect(off.inlineCodeSampleBackgroundForTesting == nil)
    }
}
