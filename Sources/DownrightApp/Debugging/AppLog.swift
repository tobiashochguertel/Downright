//
//  AppLog.swift
//
//  Leveled logging and timing with live toggles and test seams.
//
//  Levels: off < error < info < debug < trace
//  Build default: info in Debug, off in Release.
//  Runtime override: UserDefaults key `downright.logLevel`, read on every call,
//  so turning it up needs no restart and no observation.
//
//  `writeSink` mirrors to the unified log and appends to the opt-in file. Keep
//  file names, paths and document content out of the message: the mirror uses
//  `privacy: .public`. Counts, durations, booleans and byte sizes are enough to
//  explain a stall.
//

import Foundation
import OSLog

nonisolated enum AppLogLevel: String, CaseIterable, Comparable {
    case off, error, info, debug, trace

    static func < (lhs: AppLogLevel, rhs: AppLogLevel) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }

    fileprivate var osLogType: OSLogType {
        switch self {
        case .off, .error: .error
        case .info: .info
        case .debug, .trace: .debug
        }
    }
}

/// Nonisolated: callers include background work, and a log line must not hop
/// to the main actor just to record that it happened.
nonisolated enum AppLog {
    static let levelKey = "downright.logLevel"

    #if DEBUG
    static let buildDefault: AppLogLevel = .info
    #else
    static let buildDefault: AppLogLevel = .off
    #endif

    /// Measurements at or above this are emitted as `SLOW` even at level `off`.
    /// A Release build therefore reports stalls in the unified log without
    /// anyone having enabled the file first.
    static var slowThreshold: Duration = .milliseconds(50)

    /// Test seam: point this at an isolated suite.
    static var defaults: UserDefaults = .standard

    /// Test seam: capture messages instead of writing them.
    static var writeSink: (String, String, OSLogType) -> Void = {
        AppDebugLog.shared.record($0, category: $1, type: $2)
    }

    static var level: AppLogLevel {
        defaults.string(forKey: levelKey).flatMap(AppLogLevel.init(rawValue:)) ?? buildDefault
    }

    static func isEnabled(_ messageLevel: AppLogLevel) -> Bool {
        messageLevel != .off && messageLevel <= level
    }

    static func write(
        _ messageLevel: AppLogLevel,
        _ category: String,
        _ message: @autoclosure () -> String
    ) {
        guard isEnabled(messageLevel) else { return }
        writeSink(message(), category, messageLevel.osLogType)
    }

    /// Reports one measurement. The slow branch bypasses the level gate on
    /// purpose: write(.info, …) would be suppressed exactly when a Release
    /// build most needs the number.
    static func timing(
        _ category: String,
        _ name: @autoclosure () -> String,
        _ duration: Duration,
        level: AppLogLevel = .debug
    ) {
        if duration >= slowThreshold {
            writeSink("SLOW \(name()) \(milliseconds(duration))", category, .info)
        } else if isEnabled(level) {
            writeSink("\(name()) \(milliseconds(duration))", category, level.osLogType)
        }
    }

    /// Times `body` and reports it with the same slow-promotion rules.
    @discardableResult
    static func time<T>(
        _ category: String,
        _ name: @autoclosure () -> String,
        level: AppLogLevel = .debug,
        _ body: () throws -> T
    ) rethrows -> T {
        let start = ContinuousClock.now
        defer { timing(category, name(), start.duration(to: .now), level: level) }
        return try body()
    }

    static func milliseconds(_ duration: Duration) -> String {
        String(
            format: "%.2f ms",
            Double(duration.components.seconds) * 1_000
                + Double(duration.components.attoseconds) / 1_000_000_000_000_000
        )
    }
}

extension Duration {
    /// Milliseconds as a plain number, for arithmetic in tests and reports.
    var inMilliseconds: Double {
        Double(components.seconds) * 1_000
            + Double(components.attoseconds) / 1_000_000_000_000_000
    }
}
