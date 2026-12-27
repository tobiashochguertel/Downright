import Foundation

/// Build identity embedded in a Downright app bundle's Info.plist.
///
/// The build scripts write the four `DownrightGit*` keys, so a deployed bundle
/// can state which commit, branch and date it was built from without asking the
/// source checkout. Older bundles without those keys still decode; the Git
/// fields simply stay `nil`.
public struct BuildInfo: Equatable, Sendable {
    public let version: String?
    public let build: String?
    public let gitCommit: String?
    public let gitBranch: String?
    public let gitDate: String?
    public let gitDirty: Bool

    public init(
        version: String? = nil,
        build: String? = nil,
        gitCommit: String? = nil,
        gitBranch: String? = nil,
        gitDate: String? = nil,
        gitDirty: Bool = false
    ) {
        self.version = Self.nonEmpty(version)
        self.build = Self.nonEmpty(build)
        self.gitCommit = Self.nonEmpty(gitCommit)
        let branch = Self.nonEmpty(gitBranch)
        self.gitBranch = branch == "HEAD" ? nil : branch
        if let date = Self.nonEmpty(gitDate) {
            self.gitDate = date.count >= 10 ? String(date.prefix(10)) : date
        } else {
            self.gitDate = nil
        }
        self.gitDirty = gitDirty
    }

    public init(infoDictionary: [String: Any]) {
        let dirty: Bool
        if let value = infoDictionary["DownrightGitDirty"] as? Bool {
            dirty = value
        } else if let number = infoDictionary["DownrightGitDirty"] as? NSNumber {
            dirty = number.boolValue
        } else {
            dirty = false
        }
        self.init(
            version: infoDictionary["CFBundleShortVersionString"] as? String,
            build: infoDictionary["CFBundleVersion"] as? String,
            gitCommit: infoDictionary["DownrightGitCommit"] as? String,
            gitBranch: infoDictionary["DownrightGitBranch"] as? String,
            gitDate: infoDictionary["DownrightGitDate"] as? String,
            gitDirty: dirty
        )
    }

    /// Short commit as shown in `git log --oneline` and the About window.
    public var shortCommit: String? {
        gitCommit.map { String($0.prefix(7)) }
    }

    /// "2.10.0 (877)" or whichever pieces the bundle records.
    public var versionLine: String? {
        switch (version, build) {
        case let (version?, build?): return "\(version) (\(build))"
        case let (version?, nil): return version
        case let (nil, build?): return "(\(build))"
        case (nil, nil): return nil
        }
    }

    /// The Git parts in display order: commit, branch, date and an optional
    /// dirty marker supplied by the caller so the app can localize it.
    public func gitSummary(dirtyLabel: String = "modified") -> String? {
        guard let shortCommit else { return nil }
        var parts = [shortCommit]
        if let gitBranch { parts.append(gitBranch) }
        if let gitDate { parts.append(gitDate) }
        if gitDirty { parts.append(dirtyLabel) }
        return parts.joined(separator: " · ")
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// Resolves an installed Downright.app and reads its Info.plist. Shared by
/// `down doctor`, `down --about`, and the app's About panel.
public enum DownrightInstallation {
    public static let appName = "Downright.app"

    public static func resolveApp(explicitPath: String? = nil) -> URL? {
        let currentBundle = URL(fileURLWithPath: CommandLine.arguments.first ?? "")
            .standardizedFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let candidates = [
            explicitPath.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) },
            URL(fileURLWithPath: "/Applications/\(appName)"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/\(appName)"),
            currentBundle.pathExtension == "app" ? currentBundle : nil,
        ].compactMap { $0 }
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    public static func infoDictionary(for app: URL) -> [String: Any]? {
        let infoURL = app.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let info = object as? [String: Any] else {
            return nil
        }
        return info
    }

    public static func buildInfo(for app: URL) -> BuildInfo? {
        infoDictionary(for: app).map(BuildInfo.init(infoDictionary:))
    }
}

/// Plain-text report for `down --about`.
public enum AboutReport {
    public static func text(appPath: String?, info: BuildInfo) -> String {
        var lines = ["Downright" + (info.versionLine.map { " \($0)" } ?? "")]
        if let appPath { lines.append("App: \(appPath)") }
        if let git = info.gitSummary() {
            lines.append("Git: \(git)")
        } else {
            lines.append("Git: not recorded in this build")
        }
        return lines.joined(separator: "\n")
    }
}
