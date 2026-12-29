//
//  AppDebugLog.swift
//
//  Unified-log mirror plus an opt-in rotating file.
//
//  The file is written only when `downright.debugLoggingEnabled` is true. The
//  unified log always receives the event, which is how `SLOW` entries stay
//  visible in a Release build without creating a log file for someone who
//  never asked for one.
//

import AppKit
import Foundation
import OSLog

enum DebugLogging {
    static let enabledKey = "downright.debugLoggingEnabled"

    /// Test seam: the settings toggle writes through this too.
    static var defaults: UserDefaults = .standard

    static var isEnabled: Bool {
        get { defaults.bool(forKey: enabledKey) }
        set { defaults.set(newValue, forKey: enabledKey) }
    }
}

final class AppDebugLog {
    static let shared = AppDebugLog()

    private static let loggerLock = NSLock()
    nonisolated(unsafe) private static var loggers: [String: Logger] = [:]

    /// One OSLog category per component path lets Console and `log` filter to
    /// the component being investigated.
    private static func logger(for category: String) -> Logger {
        let key = category.isEmpty ? "Debug" : category
        loggerLock.lock()
        defer { loggerLock.unlock() }
        if let existing = loggers[key] { return existing }
        let created = Logger(subsystem: AppPaths.bundleIdentifier, category: key)
        loggers[key] = created
        return created
    }

    /// Rotation size. A test shrinks this instead of writing megabytes.
    static var maxLogBytes: UInt64 = 5 * 1024 * 1024

    /// Test seam: point the sink at a throwaway file.
    static var logFileURLProvider: () -> URL = { AppPaths.logFile }

    private let queue = DispatchQueue(label: "com.ezzy.downright.debug-log", qos: .utility)

    private init() {}

    var logFileURL: URL { Self.logFileURLProvider() }

    /// Explicit call: no-op unless debug logging is enabled.
    func log(_ message: String, category: String = "debug") {
        guard DebugLogging.isEnabled else { return }
        record(message, category: category)
    }

    /// Used by `AppLog`, which already applied its level check.
    func record(_ message: String, category: String, type: OSLogType = .debug) {
        // Only the line that goes to the file carries a timestamp; the unified
        // log adds its own and rejects embedded privacy-sensitive strings.
        Self.logger(for: category).log(level: type, "\(message, privacy: .public)")
        guard DebugLogging.isEnabled else { return }
        let line = "\(Self.timestamp()) [\(category)] \(message)\n"
        let url = logFileURL
        queue.async { Self.append(line: line, to: url) }
    }

    func clear() {
        queue.sync { try? FileManager.default.removeItem(at: logFileURL) }
    }

    /// Test seam: the file append is asynchronous, so a test that reads the
    /// file waits for the queue to drain instead of sleeping.
    func flushForTesting() {
        queue.sync {}
    }

    func revealInFinder() {
        let directory = logFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: logFileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([logFileURL])
        } else {
            NSWorkspace.shared.open(directory)
        }
    }

    // MARK: - Private

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter.string(from: Date())
    }

    private static func append(line: String, to url: URL) {
        let manager = FileManager.default
        try? manager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        rotateIfNeeded(url: url, manager: manager)
        guard let data = line.data(using: .utf8) else { return }
        if manager.fileExists(atPath: url.path) {
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func rotateIfNeeded(url: URL, manager: FileManager) {
        guard let size = (try? manager.attributesOfItem(atPath: url.path)[.size]) as? UInt64,
              size > maxLogBytes
        else { return }
        let backup = url.appendingPathExtension("1")
        try? manager.removeItem(at: backup)
        try? manager.moveItem(at: url, to: backup)
    }
}
