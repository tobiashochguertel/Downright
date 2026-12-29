//
//  PerformanceTrace.swift
//
//  Explicit scoped performance spans on top of the component-path logger
//  (ADR 0003) and Apple's OSSignposter (ADR 0004).
//
//  A disabled span still measures with ContinuousClock so a slow call can be
//  promoted at level `off`, matching AppLog.timing's contract. It creates no
//  signpost interval and emits no fast-path record.
//

import Foundation
import OSLog

nonisolated enum PerformanceOutcome: String, Sendable {
    case success
    case failure
}

nonisolated struct PerformanceSpanID: Hashable, Sendable {
    let rawValue: UInt64
}

nonisolated struct PerformanceRecord: Sendable, Equatable {
    let component: LogComponent
    let name: String
    let duration: Duration
    let count: Int
    let outcome: PerformanceOutcome
    let parentID: PerformanceSpanID?
    let spanID: PerformanceSpanID
    let metadata: [String: String]
    let level: AppLogLevel

    var isSlow: Bool { duration >= AppLog.slowThreshold }
}

private enum PerformanceTraceContext {
    @TaskLocal static var parentSpanID: PerformanceSpanID?
}

/// Nonisolated: spans may wrap background work and must not hop to the main
/// actor just to record a duration.
nonisolated enum PerformanceTrace {
    /// Test seam: replace with a deterministic clock.
    static var now: @Sendable () -> ContinuousClock.Instant = { .now }

    /// Test seam: observe or intercept emitted records. The default forwards to
    /// AppLog with slow-call promotion.
    static var recordSink: (PerformanceRecord) -> Void = { record in
        AppLog.timing(
            record.component,
            record.logLabel,
            record.duration,
            level: record.level
        )
    }

    /// Test seam: disable os_signpost emission when tests do not need it.
    static var emitSignposts = true

    private static let idLock = NSLock()
    nonisolated(unsafe) private static var nextRawID: UInt64 = 1

    private static let signposterLock = NSLock()
    nonisolated(unsafe) private static var signposters: [String: OSSignposter] = [:]

    private static func allocateSpanID() -> PerformanceSpanID {
        idLock.lock()
        defer { idLock.unlock() }
        let id = nextRawID
        nextRawID &+= 1
        return PerformanceSpanID(rawValue: id)
    }

    private static func signposter(for component: LogComponent) -> OSSignposter {
        let key = component.path.isEmpty ? "Performance" : component.path
        signposterLock.lock()
        defer { signposterLock.unlock() }
        if let existing = signposters[key] { return existing }
        let poster = OSSignposter(subsystem: AppPaths.bundleIdentifier, category: key)
        signposters[key] = poster
        return poster
    }

    /// Times `body` under a component path and operation name. Returns the
    /// body's value or rethrows its error unchanged; a failed span is still
    /// recorded with `.failure`.
    @discardableResult
    static func span<T>(
        _ component: LogComponent,
        _ name: String,
        metadata: [String: String] = [:],
        level: AppLogLevel = .debug,
        count: Int = 1,
        _ body: () throws -> T
    ) rethrows -> T {
        let enabled = AppLog.isEnabled(level, for: component)
        let spanID = allocateSpanID()
        let parentID = PerformanceTraceContext.parentSpanID
        let start = now()

        let signpostState: OSSignpostIntervalState?
        if enabled && emitSignposts {
            let poster = signposter(for: component)
            signpostState = poster.beginInterval(
                "DownrightSpan",
                id: OSSignpostID(spanID.rawValue),
                "\(name, privacy: .public)"
            )
        } else {
            signpostState = nil
        }

        do {
            let result = try PerformanceTraceContext.$parentSpanID.withValue(spanID) {
                try body()
            }
            finish(
                component: component,
                name: name,
                spanID: spanID,
                parentID: parentID,
                start: start,
                outcome: .success,
                metadata: metadata,
                level: level,
                count: count,
                enabled: enabled,
                signpostState: signpostState
            )
            return result
        } catch {
            finish(
                component: component,
                name: name,
                spanID: spanID,
                parentID: parentID,
                start: start,
                outcome: .failure,
                metadata: metadata,
                level: level,
                count: count,
                enabled: enabled,
                signpostState: signpostState
            )
            throw error
        }
    }

    /// Records an externally started/finished measurement (for example a
    /// click-to-visible trace whose start predates the scope).
    static func measure(
        _ component: LogComponent,
        _ name: String,
        duration: Duration,
        outcome: PerformanceOutcome = .success,
        metadata: [String: String] = [:],
        level: AppLogLevel = .debug,
        count: Int = 1
    ) {
        let enabled = AppLog.isEnabled(level, for: component)
        guard enabled || duration >= AppLog.slowThreshold else { return }
        let record = PerformanceRecord(
            component: component,
            name: name,
            duration: duration,
            count: count,
            outcome: outcome,
            parentID: PerformanceTraceContext.parentSpanID,
            spanID: allocateSpanID(),
            metadata: metadata,
            level: level
        )
        recordSink(record)
    }

    private static func finish(
        component: LogComponent,
        name: String,
        spanID: PerformanceSpanID,
        parentID: PerformanceSpanID?,
        start: ContinuousClock.Instant,
        outcome: PerformanceOutcome,
        metadata: [String: String],
        level: AppLogLevel,
        count: Int,
        enabled: Bool,
        signpostState: OSSignpostIntervalState?
    ) {
        let duration = start.duration(to: now())
        if let signpostState {
            let poster = signposter(for: component)
            poster.endInterval(
                "DownrightSpan",
                signpostState,
                "\(outcome.rawValue, privacy: .public)"
            )
            if outcome == .failure {
                poster.emitEvent(
                    "DownrightSpanFailed",
                    id: OSSignpostID(spanID.rawValue),
                    "\(name, privacy: .public)"
                )
            }
        }
        guard enabled || duration >= AppLog.slowThreshold else { return }
        let record = PerformanceRecord(
            component: component,
            name: name,
            duration: duration,
            count: count,
            outcome: outcome,
            parentID: parentID,
            spanID: spanID,
            metadata: metadata,
            level: level
        )
        recordSink(record)
    }

    /// The current span's id, for tests or callers that need to attach a
    /// manual record to the active parent.
    static var currentSpanID: PerformanceSpanID? {
        PerformanceTraceContext.parentSpanID
    }
}

extension PerformanceRecord {
    /// Stable log text: operation, outcome, count and sorted metadata. Duration
    /// and the SLOW prefix are added by AppLog.timing.
    var logLabel: String {
        var parts = ["status=\(outcome.rawValue)", "count=\(count)"]
        for key in metadata.keys.sorted() {
            if let value = metadata[key] {
                parts.append("\(key)=\(value)")
            }
        }
        return "\(name) \(parts.joined(separator: " "))"
    }
}
