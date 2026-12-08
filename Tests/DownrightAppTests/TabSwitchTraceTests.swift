import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// The switch measurement: a click is recorded where the surface sees it, and
/// the same "became key" point finishes it for the sidebar and the native bar.
@Suite("Tab switch trace", .serialized)
@MainActor
struct TabSwitchTraceTests {
    final class Capture {
        var messages: [String] = []
    }

    private func withCapture(
        _ body: (Capture) throws -> Void
    ) throws {
        let suiteName = "tabswitch.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let previousDefaults = AppLog.defaults
        let previousSink = AppLog.writeSink
        let previousStale = TabSwitchTrace.staleAfter
        defer {
            AppLog.defaults = previousDefaults
            AppLog.writeSink = previousSink
            TabSwitchTrace.staleAfter = previousStale
            TabSwitchTrace.reset()
            defaults.removePersistentDomain(forName: suiteName)
        }
        let capture = Capture()
        AppLog.defaults = defaults
        defaults.set("debug", forKey: AppLog.levelKey)
        AppLog.writeSink = { message, _, _ in capture.messages.append(message) }
        TabSwitchTrace.reset()
        try body(capture)
    }

    private func window() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled], backing: .buffered, defer: true
        )
        window.orderBack(nil)
        return window
    }

    @Test func aSidebarClickIsMeasuredFromTheRowToTheKeyWindow() throws {
        let source = window()
        let target = window()
        defer {
            source.orderOut(nil)
            target.orderOut(nil)
        }

        try withCapture { capture in
            // The row is drawn by the window being left, so that is the click.
            TabSwitchTrace.noteVerticalClick(window: source)
            TabSwitchTrace.becameKey(target)

            #expect(capture.messages.count == 2)
            #expect(capture.messages.first == "click source=vertical group=0")
            #expect(capture.messages.last?.hasPrefix("switched source=vertical") == true)
            #expect(capture.messages.last?.contains("same=false") == true)
        }
    }

    @Test func switchingToTheWindowThatWasClickedReportsSame() throws {
        let target = window()
        defer { target.orderOut(nil) }

        try withCapture { capture in
            TabSwitchTrace.noteVerticalClick(window: target)
            TabSwitchTrace.becameKey(target)

            #expect(capture.messages.count == 2)
            #expect(capture.messages.last?.contains("same=true") == true)
        }
    }

    @Test func aNativeBarClickUsesTheSameMeasurement() throws {
        let target = window()
        defer { target.orderOut(nil) }

        try withCapture { capture in
            TabSwitchTrace.note(.horizontal, window: target, groupSize: 2)
            TabSwitchTrace.becameKey(target)

            #expect(capture.messages.count == 2)
            #expect(capture.messages.last?.contains("source=horizontal") == true)
            #expect(capture.messages.last?.contains("group=2") == true)
        }
    }

    @Test func anOldClickIsNotReportedAsASwitch() throws {
        let target = window()
        defer { target.orderOut(nil) }

        try withCapture { capture in
            TabSwitchTrace.staleAfter = .zero
            TabSwitchTrace.noteVerticalClick(window: target)
            TabSwitchTrace.becameKey(target)

            #expect(capture.messages.count == 1, "only the click line; the switch is stale")
            #expect(TabSwitchTrace.pending == nil)
        }
    }

    @Test func aKeyChangeWithoutAClickReportsNothing() throws {
        let target = window()
        defer { target.orderOut(nil) }

        try withCapture { capture in
            TabSwitchTrace.becameKey(target)

            #expect(capture.messages.isEmpty)
        }
    }
}
