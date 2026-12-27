import Foundation
import Testing
@testable import drdownright

private final class BuildInfoTestBundleAnchor {}

struct BuildInfoTests {
    private let fullCommit = "5c4a170" + String(repeating: "a", count: 33)

    @Test func readsEmbeddedBuildAndGitInformation() {
        let info = BuildInfo(infoDictionary: [
            "CFBundleShortVersionString": "2.10.0",
            "CFBundleVersion": "877",
            "DownrightGitCommit": fullCommit,
            "DownrightGitBranch": "main",
            "DownrightGitDate": "2026-12-27T15:02:25+01:00",
            "DownrightGitDirty": true,
        ])
        #expect(info.version == "2.10.0")
        #expect(info.build == "877")
        #expect(info.versionLine == "2.10.0 (877)")
        #expect(info.gitCommit == fullCommit)
        #expect(info.shortCommit == "5c4a170")
        #expect(info.gitBranch == "main")
        #expect(info.gitDate == "2026-12-27")
        #expect(info.gitDirty)
        #expect(info.gitSummary() == "5c4a170 · main · 2026-12-27 · modified")
        #expect(info.gitSummary(dirtyLabel: "Modified") == "5c4a170 · main · 2026-12-27 · Modified")
    }

    @Test func olderBundleWithoutGitKeysDegradesCleanly() {
        let info = BuildInfo(infoDictionary: [
            "CFBundleShortVersionString": "2.9.0",
            "CFBundleVersion": "700",
        ])
        #expect(info.gitCommit == nil)
        #expect(info.shortCommit == nil)
        #expect(info.gitDirty == false)
        #expect(info.gitSummary() == nil)
        #expect(AboutReport.text(appPath: "/Applications/Downright.app", info: info) == """
        Downright 2.9.0 (700)
        App: /Applications/Downright.app
        Git: not recorded in this build
        """)
    }

    @Test func detachedHeadAndWhitespaceNormalize() {
        let info = BuildInfo(infoDictionary: [
            "CFBundleShortVersionString": " 2.10.0 ",
            "CFBundleVersion": " ",
            "DownrightGitCommit": " abcdef1234567890 ",
            "DownrightGitBranch": "HEAD",
            "DownrightGitDate": "2026-12-27",
            "DownrightGitDirty": false,
        ])
        #expect(info.version == "2.10.0")
        #expect(info.build == nil)
        #expect(info.versionLine == "2.10.0")
        #expect(info.gitBranch == nil)
        #expect(info.shortCommit == "abcdef1")
        #expect(info.gitSummary() == "abcdef1 · 2026-12-27")
    }

    @Test func aboutReportShowsVersionBuildAndGitDetails() {
        let info = BuildInfo(
            version: "2.10.0",
            build: "877",
            gitCommit: fullCommit,
            gitBranch: "main",
            gitDate: "2026-12-27T15:02:25+01:00",
            gitDirty: false
        )
        #expect(AboutReport.text(appPath: "/Applications/Downright.app", info: info) == """
        Downright 2.10.0 (877)
        App: /Applications/Downright.app
        Git: 5c4a170 · main · 2026-12-27
        """)
    }

    @Test func aboutOptionsParse() throws {
        #expect(try MarkdownCLI.parse(["--about"]) == .about(appPath: nil))
        #expect(try MarkdownCLI.parse(["--about", "--app", "/tmp/Downright.app"])
            == .about(appPath: "/tmp/Downright.app"))
        #expect(try MarkdownCLI.parse(["about"]) == .about(appPath: nil))
        #expect(try MarkdownCLI.parse(["about", "--app", "/tmp/Downright.app"])
            == .about(appPath: "/tmp/Downright.app"))
        #expect(throws: MarkdownCLI.ParseError.missingValue("--app")) {
            try MarkdownCLI.parse(["--about", "--app"])
        }
        #expect(throws: MarkdownCLI.ParseError.unknownOption("--wat")) {
            try MarkdownCLI.parse(["about", "--wat"])
        }
    }

    @Test func usageDocumentsAbout() {
        let usage = MarkdownCLI.usage()
        #expect(usage.contains("--about"))
        #expect(usage.contains("about      Show the installed app's version"))
    }

    @Test func readsPlistFromAnAppBundle() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("downright-buildinfo-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = directory.appendingPathComponent("Downright.app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleShortVersionString": "2.10.0",
            "CFBundleVersion": "900",
            "DownrightGitCommit": fullCommit,
            "DownrightGitBranch": "main",
            "DownrightGitDate": "2026-12-27T15:02:25+01:00",
            "DownrightGitDirty": false,
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))

        let info = try #require(DownrightInstallation.buildInfo(for: app))
        #expect(info.versionLine == "2.10.0 (900)")
        #expect(info.gitSummary() == "5c4a170 · main · 2026-12-27")
    }

    @Test func builtCLIAboutReadsTheRequestedBundle() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("downright-cli-about-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = directory.appendingPathComponent("Downright.app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleShortVersionString": "2.10.0",
            "CFBundleVersion": "900",
            "DownrightGitCommit": fullCommit,
            "DownrightGitBranch": "main",
            "DownrightGitDate": "2026-12-27T15:02:25+01:00",
            "DownrightGitDirty": true,
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))

        let builtCLI = ProcessInfo.processInfo.environment["DOWNRIGHT_TEST_CLI_EXECUTABLE"].map {
            URL(fileURLWithPath: $0)
        } ?? Bundle(for: BuildInfoTestBundleAnchor.self).bundleURL
            .deletingLastPathComponent().appendingPathComponent("down")
        let process = Process()
        process.executableURL = builtCLI
        process.arguments = ["--about", "--app", app.path]
        let stdout = Pipe()
        process.standardOutput = stdout
        try process.run()
        let output = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()

        #expect(process.terminationReason == .exit)
        #expect(process.terminationStatus == 0)
        #expect(output == """
        Downright 2.10.0 (900)
        App: \(app.path)
        Git: 5c4a170 · main · 2026-12-27 · modified
        """ + "\n")
    }
}
