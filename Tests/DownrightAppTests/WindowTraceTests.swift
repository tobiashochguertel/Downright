import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// A window open is measured once: the first visible or key moment after the
/// request. Later key changes are ordinary tab switches, not opens.
@Suite("Window trace", .serialized)
@MainActor
struct WindowTraceTests {
    @Test func anOpenIsMeasuredOnceAndOnlyOnce() throws {
        let suiteName = "windowtrace.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let previousDefaults = AppLog.defaults
        let previousSink = AppLog.writeSink
        var messages: [String] = []
        defer {
            AppLog.defaults = previousDefaults
            AppLog.writeSink = previousSink
            defaults.removePersistentDomain(forName: suiteName)
        }
        AppLog.defaults = defaults
        defaults.set("trace", forKey: AppLog.levelKey)
        AppLog.writeSink = { message, _, _ in messages.append(message) }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled], backing: .buffered, defer: true
        )
        defer { window.orderOut(nil) }
        WindowTrace.cancel(window)

        WindowTrace.openRequested(window)
        #expect(WindowTrace.pendingCountForTesting == 1)

        WindowTrace.shown(window)
        #expect(WindowTrace.pendingCountForTesting == 0)

        WindowTrace.shown(window)
        #expect(WindowTrace.pendingCountForTesting == 0)

        #expect(messages.count == 2)
        #expect(messages.first?.hasPrefix("open requested") == true)
        #expect(messages.last?.hasPrefix("window usable") == true)
    }

    @Test func closingWithoutShowingDropsTheRequest() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled], backing: .buffered, defer: true
        )
        WindowTrace.cancel(window)
        WindowTrace.openRequested(window)
        WindowTrace.closed(window)

        #expect(WindowTrace.pendingCountForTesting == 0)
    }
}
