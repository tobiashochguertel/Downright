import Foundation
import Testing

@testable import DownrightApp

/// Crash reporting reads what macOS already wrote; it never uploads anything.
@Suite("Crash reports", .serialized)
struct CrashReportTests {
    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("crash-reports-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func jsonLine(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return try #require(String(data: data, encoding: .utf8))
    }

    @discardableResult
    private func writeReport(
        in directory: URL,
        name: String,
        timestamp: String,
        exception: String = "EXC_BREAKPOINT",
        stack: [String] = ["containerTextView.getter", "commandContext.getter"]
    ) throws -> URL {
        let header: [String: Any] = [
            "app_name": "Downright",
            "timestamp": timestamp,
            "app_version": "2.10.0",
            "build_version": "712",
            "os_version": "macOS 27.2.1 (26B131)",
        ]
        let frames = stack.map { ["imageIndex": 0, "symbol": $0] }
        let body: [String: Any] = [
            "exception": ["type": exception],
            "termination": ["indicator": "Trace/BPT trap: 5"],
            "faultingThread": 0,
            "threads": [["frames": frames]],
            "usedImages": [["name": "Downright"]],
        ]
        let url = directory.appendingPathComponent(name)
        try (try jsonLine(header) + "\n" + jsonLine(body)).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func parsesNewestFirstAndSkipsMalformedFiles() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeReport(
            in: directory, name: "Downright-old.ips", timestamp: "2026-12-20 10:00:00.00 +0100",
            exception: "EXC_BAD_ACCESS", stack: ["oldFrame"]
        )
        try writeReport(
            in: directory, name: "Downright-new.ips", timestamp: "2026-12-21 20:29:28.00 +0100"
        )
        try "not an ips file".write(
            to: directory.appendingPathComponent("Downright-broken.ips"), atomically: true, encoding: .utf8
        )

        let reports = CrashReportStore(directory: directory).reports()

        #expect(reports.map(\.id) == ["Downright-new.ips", "Downright-old.ips"])
        let newest = try #require(reports.first)
        #expect(newest.appVersion == "2.10.0")
        #expect(newest.buildVersion == "712")
        #expect(newest.exceptionType == "EXC_BREAKPOINT")
        #expect(newest.stack.first == "Downright: containerTextView.getter")
        #expect(newest.issueBody.contains("2.10.0 (712)"))
        #expect(newest.issueBody.contains("containerTextView.getter"))
    }

    @Test func aReportIsOfferedOnlyOnce() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "crash-tests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try writeReport(in: directory, name: "Downright-one.ips", timestamp: "2026-12-21 20:29:28.00 +0100")
        let store = CrashReportStore(directory: directory, defaults: defaults)

        let report = try #require(store.unacknowledgedReport())
        store.acknowledge(report)

        #expect(store.unacknowledgedReport() == nil)
    }

    @Test func theIssueURLCarriesTheTitleAndStack() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeReport(in: directory, name: "Downright-one.ips", timestamp: "2026-12-21 20:29:28.00 +0100")
        let report = try #require(CrashReportStore(directory: directory).reports().first)

        let url = try #require(report.issueURL())
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let title = components.queryItems?.first { $0.name == "title" }?.value
        let body = components.queryItems?.first { $0.name == "body" }?.value
        #expect(title?.contains("EXC_BREAKPOINT") == true)
        #expect(body?.contains("commandContext.getter") == true)
    }
}
