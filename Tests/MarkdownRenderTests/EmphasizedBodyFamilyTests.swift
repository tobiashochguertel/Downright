import AppKit
import MarkdownCore
import Testing

@testable import MarkdownRender

/// Every piece of text in a document follows the reader's `Font family`, not
/// just the prose.
///
/// The callout title, the callout label, the metadata header and the narrow
/// table's column labels were `NSFont.systemFont(weight: .semibold)`: SF Pro
/// SemiBold regardless of the chosen family. The effect reported was that the
/// parts of a document that announce something looked identical — and heavy —
/// across every family, while the prose around them changed.
@MainActor
struct EmphasizedBodyFamilyTests {
    private func sheet(family: String?) -> StyleSheet {
        var theme = Theme.fallback
        theme.typography.bodyFamily = family
        theme.typography.bodySize = 18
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

    private func fontIn(_ storage: NSTextStorage, _ text: String) -> NSFont? {
        let range = (storage.string as NSString).range(of: text)
        guard range.location != NSNotFound else { return nil }
        return storage.attributes(at: range.location, effectiveRange: nil)[.font] as? NSFont
    }

    @Test func theHelperKeepsTheChosenFamily() {
        for family in ["Avenir", "Georgia", "Helvetica Neue"] {
            let sheet = sheet(family: family)
            let emphasized = sheet.emphasizedBodyFont()
            #expect(emphasized.familyName == family)
            // Heavier than the prose, still that family's own bold or semibold.
            #expect(emphasized.fontName != sheet.bodyFont().fontName)
        }
    }

    @Test func theHelperFallsBackToThePreset() {
        let preset = sheet(family: nil)
        // No installed family: the preset's own face, still not system semibold.
        #expect(preset.emphasizedBodyFont().familyName == preset.bodyFont().familyName)
    }

    @Test func aCalloutTitleUsesTheChosenFamily() throws {
        let sheet = sheet(family: "Avenir")
        let storage = decorated("> [!NOTE] A short note\n> Body of the note.\n", with: sheet)
        let titleFont = try #require(fontIn(storage, "A short note"))
        #expect(titleFont.familyName == "Avenir")
        #expect(titleFont.familyName != "SF Pro")
    }

    @Test func aCalloutTitleInAnotherFamilyFollowsItToo() throws {
        let sheet = sheet(family: "Georgia")
        let storage = decorated("> [!NOTE] A short note\n> Body of the note.\n", with: sheet)
        let titleFont = try #require(fontIn(storage, "A short note"))
        #expect(titleFont.familyName == "Georgia")
    }
}
