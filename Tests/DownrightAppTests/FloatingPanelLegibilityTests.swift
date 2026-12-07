import AppKit
import MarkdownRender
import Testing

@testable import DownrightApp

/// Floating panels must stay readable over body text. The regression was a
/// fully clear material with no wash: the document showed through at text
/// contrast, so the panel's own labels competed with the prose behind it.
@Suite("Floating panel legibility")
@MainActor
struct FloatingPanelLegibilityTests {
    @Test func thePanelBodyCarriesAReadableWash() {
        let sheet = StyleSheet.current
        let alpha = FloatingPanelSurface.panelWashAlpha(sheet)

        #expect(alpha >= 0.8, "a wash below 0.8 leaves body text legible through the panel")
        #expect(alpha < 1, "the panel should keep some glass character, not become a flat card")
    }

    @Test func theGlassWashIsNotClear() {
        let color = FloatingPanelSurface.panelWashColor(.current)

        #expect(color.alphaComponent >= 0.8)
        #expect(color.alphaComponent < 1)
    }

    @Test func increaseContrastPushesTheWashTowardsOpaque() {
        // StyleSheet reads Increase Contrast from the system, so the two
        // branches are compared through the same helper the surface uses.
        let sheet = StyleSheet.current
        let alpha = FloatingPanelSurface.panelWashAlpha(sheet)

        if sheet.increaseContrast {
            #expect(alpha >= 0.95)
        } else {
            #expect(alpha <= 0.9)
        }
    }
}
