import Foundation
import Testing

@testable import DownrightApp

/// The file sink has its own gate: a Release build with logging off must not
/// create a file, and a full file rotates in place instead of growing forever.
@Suite("Diagnostic log file", .serialized)
struct AppDebugLogTests {
    /// A throwaway file plus an isolated preferences suite for the gate.
    private func withLog(
        rotateAt maxBytes: UInt64 = 5 * 1024 * 1024,
        _ body: (URL) throws -> Void
    ) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("downright-log-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("downright.log")
        let suiteName = "debuglog.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))

        let previousProvider = AppDebugLog.logFileURLProvider
        let previousBytes = AppDebugLog.maxLogBytes
        let previousDefaults = DebugLogging.defaults
        let previousEnabled = DebugLogging.isEnabled
        defer {
            DebugLogging.defaults = previousDefaults
            DebugLogging.isEnabled = previousEnabled
            AppDebugLog.logFileURLProvider = previousProvider
            AppDebugLog.maxLogBytes = previousBytes
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: root)
        }

        DebugLogging.defaults = defaults
        AppDebugLog.logFileURLProvider = { file }
        AppDebugLog.maxLogBytes = maxBytes
        try body(file)
    }

    @Test func nothingIsWrittenWhileFileLoggingIsOff() throws {
        try withLog { file in
            DebugLogging.isEnabled = false

            AppDebugLog.shared.record("hidden", category: "test")
            AppDebugLog.shared.flushForTesting()

            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    @Test func enabledWritesATimestampedLinePerEvent() throws {
        try withLog { file in
            DebugLogging.isEnabled = true

            AppDebugLog.shared.record("terminate windows=2", category: "app")
            AppDebugLog.shared.flushForTesting()

            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(text.hasSuffix("[app] terminate windows=2\n"))
            #expect(text.hasPrefix("20"))
        }
    }

    @Test func aFullFileRotatesInsteadOfGrowingForever() throws {
        try withLog(rotateAt: 40) { file in
            DebugLogging.isEnabled = true
            let body = String(repeating: "x", count: 60)

            AppDebugLog.shared.record(body, category: "app")
            AppDebugLog.shared.flushForTesting()
            AppDebugLog.shared.record(body, category: "app")
            AppDebugLog.shared.flushForTesting()

            let backup = file.appendingPathExtension("1")
            #expect(FileManager.default.fileExists(atPath: backup.path))
            let current = try String(contentsOf: file, encoding: .utf8)
            #expect(current.contains(body))
            #expect(current.split(separator: "\n").count == 1)
        }
    }

    @Test func theLogFollowsTheSupportDirectoryOverride() throws {
        let support = try #require(ProcessInfo.processInfo.environment["DOWNRIGHT_SUPPORT_DIRECTORY"])
        let supportPath = URL(fileURLWithPath: support).standardizedFileURL.path

        #expect(AppPaths.logFile.path.hasPrefix(supportPath + "/"))
        #expect(AppPaths.logsDirectory.deletingLastPathComponent().path == supportPath)
    }
}
