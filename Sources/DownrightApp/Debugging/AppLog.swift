//
//  AppLog.swift
//
//  Leveled logging and timing with component paths, live toggles and test seams.
//
//  Levels: off < error < info < debug < trace
//  Build default: info in Debug, off in Release.
//  Runtime override: UserDefaults key `downright.logLevel`, read on every call,
//  so turning it up needs no restart and no observation.
//
//  Components address the code by a dot-separated path (for example
//  `ui.sidebar.projects`). A component inherits its effective level from the
//  nearest configured ancestor and finally from `downright.logLevel`. Per-
//  component overrides live in the `downright.logComponentLevels` dictionary:
//
//    defaults write com.ezzy.downright downright.logComponentLevels \
//      -dict ui.sidebar debug render.textview trace
//
//  `writeSink` mirrors to the unified log (categorised by component path) and
//  appends to the opt-in file. Keep file names, paths and document content out
//  of the message: the mirror uses `privacy: .public`. Counts, durations,
//  booleans and byte sizes are enough to explain a stall.
//

import Foundation
import OSLog

nonisolated enum AppLogLevel: String, CaseIterable, Comparable, Sendable {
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

/// A dot-separated logging component path. Literals keep the old call-site
/// spelling (`AppLog.write(.info, "document", …)`), while new code can use
/// deeper paths such as `ui.sidebar.projects` and configure them separately.
nonisolated struct LogComponent: Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible, Comparable {
    let path: String

    init(_ raw: String) {
        let parts = raw
            .split(separator: ".", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        path = parts.joined(separator: ".")
    }

    init(stringLiteral value: String) {
        self.init(value)
    }

    static let root = LogComponent("")

    var description: String { path }
    var isRoot: Bool { path.isEmpty }

    /// Prefix components from nearest ancestor to the root, excluding self.
    var ancestors: [LogComponent] {
        guard !isRoot else { return [] }
        let parts = path.split(separator: ".").map(String.init)
        guard parts.count > 1 else { return [.root] }
        return (1..<parts.count).reversed().map {
            LogComponent(parts.prefix($0).joined(separator: "."))
        } + [.root]
    }

    static func < (lhs: LogComponent, rhs: LogComponent) -> Bool {
        lhs.path < rhs.path
    }
}

/// Nonisolated: callers include background work, and a log line must not hop
/// to the main actor just to record that it happened.
nonisolated enum AppLog {
    static let levelKey = "downright.logLevel"
    static let componentLevelsKey = "downright.logComponentLevels"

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

    /// Global fallback level when no component override matches.
    static var level: AppLogLevel {
        defaults.string(forKey: levelKey).flatMap(AppLogLevel.init(rawValue:)) ?? buildDefault
    }

    /// Raw per-component overrides from defaults, normalised to component paths.
    static var componentLevels: [String: AppLogLevel] {
        guard let raw = defaults.dictionary(forKey: componentLevelsKey) as? [String: String] else {
            return [:]
        }
        var levels: [String: AppLogLevel] = [:]
        for (key, value) in raw {
            let component = LogComponent(key)
            if let level = AppLogLevel(rawValue: value.lowercased()) {
                levels[component.isRoot ? LogComponent.root.path : component.path] = level
            }
        }
        return levels
    }

    /// Effective level for a component: exact override, then nearest ancestor
    /// override, then the global level.
    static func level(for component: LogComponent) -> AppLogLevel {
        let overrides = componentLevels
        if let exact = overrides[component.path] { return exact }
        for ancestor in component.ancestors {
            if let inherited = overrides[ancestor.path] { return inherited }
        }
        return level
    }

    /// Sets a runtime override for one component path. Children inherit it.
    static func setLevel(_ level: AppLogLevel, for component: LogComponent) {
        var raw = defaults.dictionary(forKey: componentLevelsKey) as? [String: String] ?? [:]
        raw[component.path] = level.rawValue
        defaults.set(raw, forKey: componentLevelsKey)
    }

    /// Removes the override for one component path (children re-inherit).
    static func clearLevel(for component: LogComponent) {
        var raw = defaults.dictionary(forKey: componentLevelsKey) as? [String: String] ?? [:]
        raw.removeValue(forKey: component.path)
        if raw.isEmpty {
            defaults.removeObject(forKey: componentLevelsKey)
        } else {
            defaults.set(raw, forKey: componentLevelsKey)
        }
    }

    static func isEnabled(_ messageLevel: AppLogLevel) -> Bool {
        isEnabled(messageLevel, for: .root)
    }

    static func isEnabled(_ messageLevel: AppLogLevel, for component: LogComponent) -> Bool {
        messageLevel != .off && messageLevel <= level(for: component)
    }

    /// A scoped logger for a component path; all calls resolve that component's
    /// effective level at runtime.
    static func logger(_ component: LogComponent) -> ComponentLogger {
        ComponentLogger(component)
    }

    static func write(
        _ messageLevel: AppLogLevel,
        _ category: LogComponent,
        _ message: @autoclosure () -> String
    ) {
        guard isEnabled(messageLevel, for: category) else { return }
        writeSink(message(), category.path, messageLevel.osLogType)
    }

    /// Reports one measurement. The slow branch bypasses the level gate on
    /// purpose: write(.info, …) would be suppressed exactly when a Release
    /// build most needs the number.
    static func timing(
        _ category: LogComponent,
        _ name: @autoclosure () -> String,
        _ duration: Duration,
        level: AppLogLevel = .debug
    ) {
        if duration >= slowThreshold {
            writeSink("SLOW \(name()) \(milliseconds(duration))", category.path, .info)
        } else if isEnabled(level, for: category) {
            writeSink("\(name()) \(milliseconds(duration))", category.path, level.osLogType)
        }
    }

    /// Times `body` and reports it with the same slow-promotion rules.
    @discardableResult
    static func time<T>(
        _ category: LogComponent,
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

/// Ergonomic scoped logger bound to one component path.
nonisolated struct ComponentLogger: Sendable {
    let component: LogComponent

    init(_ component: LogComponent) {
        self.component = component
    }

    init(_ path: String) {
        self.component = LogComponent(path)
    }

    func isEnabled(_ level: AppLogLevel) -> Bool {
        AppLog.isEnabled(level, for: component)
    }

    var effectiveLevel: AppLogLevel {
        AppLog.level(for: component)
    }

    func write(_ level: AppLogLevel, _ message: @autoclosure () -> String) {
        AppLog.write(level, component, message())
    }

    func error(_ message: @autoclosure () -> String) {
        write(.error, message())
    }

    func info(_ message: @autoclosure () -> String) {
        write(.info, message())
    }

    func debug(_ message: @autoclosure () -> String) {
        write(.debug, message())
    }

    func trace(_ message: @autoclosure () -> String) {
        write(.trace, message())
    }

    func timing(_ name: @autoclosure () -> String, _ duration: Duration, level: AppLogLevel = .debug) {
        AppLog.timing(component, name(), duration, level: level)
    }

    @discardableResult
    func time<T>(_ name: @autoclosure () -> String, level: AppLogLevel = .debug, _ body: () throws -> T) rethrows -> T {
        try AppLog.time(component, name(), level: level, body)
    }
}

extension Duration {
    /// Milliseconds as a plain number, for arithmetic in tests and reports.
    var inMilliseconds: Double {
        Double(components.seconds) * 1_000
            + Double(components.attoseconds) / 1_000_000_000_000_000
    }
}
