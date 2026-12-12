import AppKit
import Foundation
@testable import MarkdownRender
import Testing

@testable import DownrightApp

/// The "Borders around inline code" preference is one persisted switch that
/// reaches the style sheet every surface renders from.
@Suite("Inline code borders setting", .serialized)
@MainActor
struct InlineCodeBordersSettingTests {
    @Test func thePreferenceDefaultsOnAndRoundTrips() throws {
        let defaults = try JSONDecoder().decode(
            Preferences.Values.self,
            from: Data("{}".utf8)
        )
        #expect(defaults.inlineCodeBorders, "the hairline edge is the documented default")

        var values = Preferences.Values()
        values.inlineCodeBorders = false
        let decoded = try JSONDecoder().decode(
            Preferences.Values.self,
            from: JSONEncoder().encode(values)
        )
        #expect(!decoded.inlineCodeBorders)
    }

    @Test func theSettingReachesTheStyleSheetAndAppliesLive() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }

        Preferences.shared.update { $0.inlineCodeBorders = true }
        let on = DocumentWindowController.baseStyleSheet(
            theme: .fallback,
            appearance: NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing()
        )
        #expect(on.inlineCodeBorders)

        Preferences.shared.update { $0.inlineCodeBorders = false }
        let off = DocumentWindowController.baseStyleSheet(
            theme: .fallback,
            appearance: NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing()
        )
        #expect(!off.inlineCodeBorders)
    }

    @Test func aReaderProfileKeepsTheSetting() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }

        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("inline-code-borders-\(ProcessInfo.processInfo.processIdentifier)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? try FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("code.md")
        try "A paragraph with `code` in it.\n"
            .write(to: file, atomically: true, encoding: .utf8)

        Preferences.shared.update { $0.inlineCodeBorders = false }
        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(file, mode: .read)

        // The reader-profile overlay rebuilds the sheet from the theme; the
        // border choice is not part of a profile, so it must survive.
        #expect(!controller.primaryContainer.textView.styleSheet.inlineCodeBorders)
    }
}
