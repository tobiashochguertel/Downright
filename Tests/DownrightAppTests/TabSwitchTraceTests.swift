import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// The switch measurement: the surface records the click on the row, and the
/// activation that follows reports click → document visible.
@Suite("Tab switch trace", .serialized)
@MainActor
struct TabSwitchTraceTests {
    final class Capture {
        var messages: [String] = []
    }

    private func withCapture(_ body: (Capture) throws -> Void) throws {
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

    @Test func aVerticalClickIsMeasuredToTheDocumentThatAppears() throws {
        let clicked = ObjectIdentifier(NSObject())
        try withCapture { capture in
            TabSwitchTrace.noteVerticalClick(document: clicked)
            TabSwitchTrace.finish(activated: clicked)

            #expect(capture.messages.count == 2)
            #expect(capture.messages.first == "click source=vertical")
            #expect(capture.messages.last?.hasPrefix("switched source=vertical") == true)
            #expect(capture.messages.last?.contains("same=true") == true)
        }
    }

    @Test func switchingToADifferentDocumentReportsSameFalse() throws {
        let clicked = NSObject()
        let activated = NSObject()
        try withCapture { capture in
            TabSwitchTrace.noteVerticalClick(document: ObjectIdentifier(clicked))
            TabSwitchTrace.finish(activated: ObjectIdentifier(activated))

            #expect(capture.messages.last?.contains("same=false") == true)
        }
    }

    @Test func aHorizontalBarClickUsesTheSameMeasurement() throws {
        let clicked = ObjectIdentifier(NSObject())
        try withCapture { capture in
            TabSwitchTrace.noteHorizontalClick(document: clicked)
            TabSwitchTrace.finish(activated: clicked)

            #expect(capture.messages.last?.contains("source=horizontal") == true)
        }
    }

    @Test func anOldClickIsNotReportedAsASwitch() throws {
        let clicked = ObjectIdentifier(NSObject())
        try withCapture { capture in
            TabSwitchTrace.staleAfter = .zero
            TabSwitchTrace.noteVerticalClick(document: clicked)
            TabSwitchTrace.finish(activated: clicked)

            #expect(capture.messages.count == 1, "only the click line; the switch is stale")
            #expect(TabSwitchTrace.pending == nil)
        }
    }

    @Test func anActivationWithoutAClickReportsNothing() throws {
        try withCapture { capture in
            TabSwitchTrace.finish(activated: ObjectIdentifier(NSObject()))

            #expect(capture.messages.isEmpty)
        }
    }
}
