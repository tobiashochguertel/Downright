import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// Theme and appearance are one central value. A document must not re-apply
/// the appearance it was created under when it becomes active.
@Suite(.serialized)
@MainActor
struct ThemeResolutionTests {
    @Test func activatingDocumentsResolvesTheSameCentralTheme() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update { $0.followsSystemAppearance = true }

        let first = DocumentWindowController()
        let second = DocumentWindowController()
        defer {
            first.close()
            second.close()
        }
        let firstWindow = try #require(first.window)
        let secondWindow = try #require(second.window)

        // What each document carried from the appearance it was opened under.
        first.activeStyleSheet = AppTheme.styleSheet(appearance: NSAppearance(named: .aqua))
        second.activeStyleSheet = AppTheme.styleSheet(appearance: NSAppearance(named: .darkAqua))

        for (controller, window) in [(first, firstWindow), (second, secondWindow)] {
            controller.windowDidBecomeKey(
                Notification(name: NSWindow.didBecomeKeyNotification, object: window)
            )
        }

        #expect(first.activeStyleSheet.appearance.name == second.activeStyleSheet.appearance.name,
                "two documents kept different appearances")
        #expect(first.activeStyleSheet.background.isEqual(second.activeStyleSheet.background))
        #expect(first.activeStyleSheet.text.isEqual(second.activeStyleSheet.text))
    }
}
