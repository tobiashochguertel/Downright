import AppKit
import Foundation

/// One macOS crash report written for Downright.
///
/// macOS owns collection: the `.ips` files already land in
/// `~/Library/Logs/DiagnosticReports`. This type only reads them so the reader
/// can decide to copy, reveal or report one - nothing is uploaded.
struct CrashReport: Identifiable, Equatable {
    /// The file name, which is stable across launches.
    let id: String
    let fileURL: URL
    let capturedAt: Date
    let appVersion: String
    let buildVersion: String
    let osVersion: String
    let exceptionType: String
    let terminationReason: String?
    /// Faulting-thread frames, innermost first, as "Image: symbol".
    let stack: [String]

    var title: String {
        "Downright \(appVersion) (\(buildVersion)) crashed: \(exceptionType)"
    }

    var summary: String {
        [title, osVersion, terminationReason].compactMap { $0 }.joined(separator: "\n")
    }

    /// The body of a prefilled GitHub issue: the facts a maintainer needs and
    /// the faulting stack, with no document contents or secrets.
    var issueBody: String {
        var lines = [
            "Downright crashed.",
            "",
            "- Version: \(appVersion) (\(buildVersion))",
            "- macOS: \(osVersion)",
            "- Exception: \(exceptionType)",
        ]
        if let terminationReason { lines.append("- Termination: \(terminationReason)") }
        lines += ["", "Faulting thread:", "", "```"]
        lines += stack
        lines += ["```", "", "Report: \(id)"]
        return lines.joined(separator: "\n")
    }

    func issueURL(repository: String = "ezzy1630/Downright") -> URL? {
        var components = URLComponents(string: "https://github.com/\(repository)/issues/new")
        components?.queryItems = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "body", value: issueBody),
        ]
        return components?.url
    }
}

/// Reads the newest Downright `.ips` reports and remembers which one the
/// reader has already seen. Pure file/defaults access, so it is testable in a
/// temporary directory.
final class CrashReportStore {
    static let shared = CrashReportStore()

    let directory: URL
    private let defaults: UserDefaults
    private let acknowledgedKey = "downright.lastAcknowledgedCrashReport"

    init(
        directory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/DiagnosticReports"),
        defaults: UserDefaults = .standard
    ) {
        self.directory = directory
        self.defaults = defaults
    }

    /// Newest first, malformed files skipped.
    func reports(limit: Int = 20) -> [CrashReport] {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { return [] }
        let reports = names
            .filter { $0.hasPrefix("Downright-") && $0.hasSuffix(".ips") }
            .compactMap { name -> CrashReport? in
                let url = directory.appendingPathComponent(name)
                return CrashReportStore.parse(fileURL: url)
            }
            .sorted {
                $0.capturedAt == $1.capturedAt ? $0.id > $1.id : $0.capturedAt > $1.capturedAt
            }
        return Array(reports.prefix(limit))
    }

    /// The newest report the reader has not acknowledged, if any.
    func unacknowledgedReport() -> CrashReport? {
        guard let newest = reports(limit: 1).first else { return nil }
        return defaults.string(forKey: acknowledgedKey) == newest.id ? nil : newest
    }

    func acknowledge(_ report: CrashReport) {
        defaults.set(report.id, forKey: acknowledgedKey)
    }

    /// `.ips` is one header JSON line followed by one payload JSON line.
    static func parse(fileURL: URL) -> CrashReport? {
        guard let raw = try? String(contentsOf: fileURL, encoding: .utf8) else { return nil }
        let parts = raw.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let header = jsonObject(String(parts[0])),
              let body = jsonObject(String(parts[1]))
        else { return nil }

        let capturedAt = (header["timestamp"] as? String).flatMap(timestampFormatter.date(from:))
            ?? ((try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date)
            ?? Date.distantPast
        let exception = body["exception"] as? [String: Any]
        let termination = body["termination"] as? [String: Any]
        let threads = body["threads"] as? [[String: Any]] ?? []
        let images = body["usedImages"] as? [[String: Any]] ?? []
        let faulting = body["faultingThread"] as? Int ?? 0
        let frames = threads.indices.contains(faulting)
            ? threads[faulting]["frames"] as? [[String: Any]] ?? []
            : []

        return CrashReport(
            id: fileURL.lastPathComponent,
            fileURL: fileURL,
            capturedAt: capturedAt,
            appVersion: header["app_version"] as? String ?? "?",
            buildVersion: header["build_version"] as? String ?? "?",
            osVersion: header["os_version"] as? String ?? "?",
            exceptionType: exception?["type"] as? String ?? "Unknown",
            terminationReason: termination?["indicator"] as? String,
            stack: frames.prefix(20).map { frame in
                let index = frame["imageIndex"] as? Int ?? 0
                let image = images.indices.contains(index)
                    ? images[index]["name"] as? String ?? "?"
                    : "?"
                let symbol = frame["symbol"] as? String ?? "?"
                return "\(image): \(symbol)"
            }
        )
    }

    private static func jsonObject(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return value
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SS Z"
        return formatter
    }()
}

/// The one alert for a crash report: copy it, find it, or open a prefilled issue.
@MainActor
enum CrashReportPresenter {
    static func present(_ report: CrashReport, store: CrashReportStore = .shared) {
        store.acknowledge(report)
        let alert = NSAlert()
        alert.messageText = L10n.tr("Downright crashed")
        alert.informativeText = report.summary
        alert.addButton(withTitle: L10n.tr("Copy Report"))
        alert.addButton(withTitle: L10n.tr("Reveal in Finder"))
        alert.addButton(withTitle: L10n.tr("Report on GitHub"))
        alert.addButton(withTitle: L10n.tr("Not Now"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report.issueBody, forType: .string)
        case .alertSecondButtonReturn:
            NSWorkspace.shared.activateFileViewerSelecting([report.fileURL])
        case .alertThirdButtonReturn:
            if let url = report.issueURL() { NSWorkspace.shared.open(url) }
        default:
            break
        }
    }
}
