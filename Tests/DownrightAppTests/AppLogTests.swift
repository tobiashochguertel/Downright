import Foundation
import OSLog
import Testing

@testable import DownrightApp

/// The logger's contract: the level gate suppresses, the slow branch does not,
/// and a suppressed call never builds its message.
@Suite("App log", .serialized)
struct AppLogTests {
    final class Capture: @unchecked Sendable {
        var entries: [(message: String, category: String, type: OSLogType)] = []
        var messages: [String] { entries.map(\.message) }
        var categories: [String] { entries.map(\.category) }
        var types: [OSLogType] { entries.map(\.type) }
    }

    /// Runs `body` with a throwaway defaults suite and restores every seam.
    private func withIsolatedLog(
        _ body: (UserDefaults, Capture) throws -> Void
    ) throws {
        let suiteName = "applog.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let previousDefaults = AppLog.defaults
        let previousSink = AppLog.writeSink
        let previousThreshold = AppLog.slowThreshold
        defer {
            AppLog.defaults = previousDefaults
            AppLog.writeSink = previousSink
            AppLog.slowThreshold = previousThreshold
            defaults.removePersistentDomain(forName: suiteName)
        }
        let capture = Capture()
        AppLog.defaults = defaults
        AppLog.writeSink = { message, category, type in
            capture.entries.append((message, category, type))
        }
        try body(defaults, capture)
    }

    @Test func eventsBelowTheConfiguredLevelAreNotWritten() throws {
        try withIsolatedLog { defaults, capture in
            defaults.set("debug", forKey: AppLog.levelKey)

            AppLog.write(.info, "document", "open")
            AppLog.write(.debug, "document", "parse")
            AppLog.write(.trace, "document", "decoration")

            #expect(capture.messages == ["open", "parse"])
            #expect(capture.categories == ["document", "document"])
        }
    }

    @Test func aSuppressedMessageIsNeverBuilt() throws {
        try withIsolatedLog { defaults, _ in
            defaults.set("off", forKey: AppLog.levelKey)
            var built = 0

            AppLog.write(.error, "app", Self.countedMessage(&built))

            #expect(built == 0)
        }
    }

    @Test func slowMeasurementsSurviveLevelOff() throws {
        try withIsolatedLog { defaults, capture in
            defaults.set("off", forKey: AppLog.levelKey)
            AppLog.slowThreshold = .milliseconds(50)

            AppLog.timing("document", "window usable", .milliseconds(120))
            AppLog.timing("document", "window usable", .milliseconds(4))

            #expect(capture.messages == ["SLOW window usable 120.00 ms"])
            #expect(capture.types == [.info])
            #expect(capture.categories == ["document"])
        }
    }

    @Test func fastMeasurementsFollowTheLevel() throws {
        try withIsolatedLog { defaults, capture in
            AppLog.slowThreshold = .milliseconds(50)

            defaults.set("debug", forKey: AppLog.levelKey)
            AppLog.timing("document", "window usable", .milliseconds(4))
            #expect(capture.messages == ["window usable 4.00 ms"])

            capture.entries.removeAll()
            defaults.set("info", forKey: AppLog.levelKey)
            AppLog.timing("document", "window usable", .milliseconds(4))
            #expect(capture.messages.isEmpty)
        }
    }

    @Test func timeReportsTheBodyAndReturnsItsValue() throws {
        try withIsolatedLog { defaults, capture in
            defaults.set("trace", forKey: AppLog.levelKey)

            let value = AppLog.time("tabs", "activate") { 42 }

            #expect(value == 42)
            #expect(capture.messages.count == 1)
            #expect(capture.messages.first?.hasPrefix("activate ") == true)
        }
    }

    @Test func durationFormattingKeepsSubMillisecondPrecision() {
        #expect(AppLog.milliseconds(.milliseconds(1500)) == "1500.00 ms")
        #expect(AppLog.milliseconds(.microseconds(250)) == "0.25 ms")
        #expect(Duration.milliseconds(2.5).inMilliseconds == 2.5)
    }

    private static func countedMessage(_ counter: inout Int) -> String {
        counter += 1
        return "built"
    }
}
