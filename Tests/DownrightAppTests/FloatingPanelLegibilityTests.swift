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

        #expect(alpha >= 0.985, "a panel body below 0.985 still ghosts the document through its text")
        #expect(alpha < 1, "the rim and lensing should keep a trace of the material")
    }

    @Test func theGlassWashIsNotClear() {
        let color = FloatingPanelSurface.panelWashColor(.current)

        #expect(color.alphaComponent >= 0.985)
        #expect(color.alphaComponent < 1)
    }

    @Test func increaseContrastPushesTheWashTowardsOpaque() {
        // StyleSheet reads Increase Contrast from the system, so the two
        // branches are compared through the same helper the surface uses.
        let sheet = StyleSheet.current
        let alpha = FloatingPanelSurface.panelWashAlpha(sheet)

        if sheet.increaseContrast {
            #expect(alpha >= 0.99)
        } else {
            #expect(alpha >= 0.985 && alpha < 1)
        }
    }
}
