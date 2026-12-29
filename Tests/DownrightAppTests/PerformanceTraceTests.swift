import Foundation
import Testing

@testable import DownrightApp

/// Explicit performance spans: component gating, success/failure outcomes,
/// parent/child attribution, slow promotion and deterministic clocks.
@Suite("Performance trace", .serialized)
struct PerformanceTraceTests {
    private enum TestError: Error, Equatable { case boom }

    final class Capture: @unchecked Sendable {
        var records: [PerformanceRecord] = []
        var messages: [String] = []
        var categories: [String] = []
    }

    private func withIsolatedTrace(
        _ body: (UserDefaults, Capture) throws -> Void
    ) throws {
        let suiteName = "performancetrace.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let previousDefaults = AppLog.defaults
        let previousSink = AppLog.writeSink
        let previousThreshold = AppLog.slowThreshold
        let previousNow = PerformanceTrace.now
        let previousRecordSink = PerformanceTrace.recordSink
        let previousSignposts = PerformanceTrace.emitSignposts
        defer {
            AppLog.defaults = previousDefaults
            AppLog.writeSink = previousSink
            AppLog.slowThreshold = previousThreshold
            PerformanceTrace.now = previousNow
            PerformanceTrace.recordSink = previousRecordSink
            PerformanceTrace.emitSignposts = previousSignposts
            defaults.removePersistentDomain(forName: suiteName)
        }
        let capture = Capture()
        AppLog.defaults = defaults
        AppLog.slowThreshold = .milliseconds(50)
        AppLog.writeSink = { message, category, _ in
            capture.messages.append(message)
            capture.categories.append(category)
        }
        PerformanceTrace.emitSignposts = false
        PerformanceTrace.recordSink = { record in
            capture.records.append(record)
        }
        try body(defaults, capture)
    }

    @Test func aSpanRecordsDurationOutcomeCountAndMetadata() throws {
        try withIsolatedTrace { defaults, capture in
            defaults.set("trace", forKey: AppLog.levelKey)
            let base = ContinuousClock.now
            var ticks = 0
            PerformanceTrace.now = {
                defer { ticks += 1 }
                return base.advanced(by: .milliseconds(ticks * 10))
            }

            let value = PerformanceTrace.span(
                "ui.sidebar",
                "fold",
                metadata: ["section": "alpha", "rows": "12"]
            ) { 42 }

            #expect(value == 42)
            let record = try #require(capture.records.first)
            #expect(record.component == LogComponent("ui.sidebar"))
            #expect(record.name == "fold")
            #expect(record.duration == .milliseconds(10))
            #expect(record.outcome == .success)
            #expect(record.count == 1)
            #expect(record.parentID == nil)
            #expect(record.metadata == ["section": "alpha", "rows": "12"])
            #expect(record.logLabel.contains("status=success"))
            #expect(record.logLabel.contains("rows=12"))
            #expect(record.logLabel.contains("section=alpha"))
        }
    }

    @Test func aThrowingSpanRecordsFailureAndRethrows() throws {
        try withIsolatedTrace { defaults, capture in
            defaults.set("trace", forKey: AppLog.levelKey)
            #expect(throws: TestError.boom) {
                try PerformanceTrace.span("ui.search", "open") {
                    throw TestError.boom
                }
            }
            let record = try #require(capture.records.first)
            #expect(record.outcome == .failure)
            #expect(record.name == "open")
        }
    }

    @Test func nestedSpansCarryTheParentSpanID() throws {
        try withIsolatedTrace { defaults, capture in
            defaults.set("trace", forKey: AppLog.levelKey)

            PerformanceTrace.span("ui.sidebar", "outer") {
                PerformanceTrace.span("ui.sidebar.tree", "inner") { () }
            }

            #expect(capture.records.count == 2)
            let inner = try #require(capture.records.first)
            let outer = try #require(capture.records.last)
            #expect(inner.name == "inner")
            #expect(outer.name == "outer")
            #expect(inner.parentID == outer.spanID)
            #expect(outer.parentID == nil)
            #expect(PerformanceTrace.currentSpanID == nil)
        }
    }

    @Test func disabledFastSpansEmitNothingAndSlowSpansPromote() throws {
        try withIsolatedTrace { defaults, capture in
            defaults.set("off", forKey: AppLog.levelKey)

            let value = PerformanceTrace.span("ui.sidebar", "fast") { 7 }
            #expect(value == 7)
            #expect(capture.records.isEmpty)

            let base = ContinuousClock.now
            var ticks = 0
            PerformanceTrace.now = {
                defer { ticks += 1 }
                return base.advanced(by: .milliseconds(ticks * 80))
            }
            PerformanceTrace.span("ui.sidebar", "slow") { () }
            let slow = try #require(capture.records.first)
            #expect(slow.isSlow)
            #expect(slow.outcome == .success)
        }
    }

    @Test func perComponentOverrideEnablesOnlyThatComponentsSpans() throws {
        try withIsolatedTrace { defaults, capture in
            defaults.set("off", forKey: AppLog.levelKey)
            AppLog.setLevel(.debug, for: LogComponent("ui.sidebar"))

            PerformanceTrace.span("ui.sidebar", "fold") { () }
            PerformanceTrace.span("ui.toolbar", "click") { () }

            #expect(capture.records.map(\.component) == [LogComponent("ui.sidebar")])
            #expect(capture.records.map(\.name) == ["fold"])
        }
    }

    @Test func defaultSinkWritesThroughAppLogWithTheComponentCategory() throws {
        try withIsolatedTrace { defaults, capture in
            defaults.set("debug", forKey: AppLog.levelKey)
            let defaultSink: (PerformanceRecord) -> Void = { record in
                AppLog.timing(record.component, record.logLabel, record.duration, level: record.level)
            }
            PerformanceTrace.recordSink = defaultSink

            PerformanceTrace.span("ui.sidebar", "toggle", metadata: ["on": "true"]) { () }

            #expect(capture.messages.count == 1)
            #expect(capture.messages.first?.hasPrefix("toggle status=success count=1 on=true") == true)
            #expect(capture.categories == ["ui.sidebar"])
        }
    }

    @Test func anExternalMeasurementUsesTheSameGateAndSlowPromotion() throws {
        try withIsolatedTrace { defaults, capture in
            defaults.set("off", forKey: AppLog.levelKey)

            PerformanceTrace.measure("tabs", "switched", duration: .milliseconds(2))
            #expect(capture.records.isEmpty)

            PerformanceTrace.measure(
                "tabs", "switched", duration: .milliseconds(60),
                outcome: .failure, metadata: ["same": "false"], count: 2
            )
            let record = try #require(capture.records.first)
            #expect(record.isSlow)
            #expect(record.outcome == .failure)
            #expect(record.metadata == ["same": "false"])
            #expect(record.count == 2)
        }
    }
}
