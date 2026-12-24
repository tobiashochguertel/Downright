import Foundation

/// Where Downright keeps its state.  Unsandboxed (§3.4), so these are real
/// paths in Application Support rather than a container.
enum AppPaths {
    static let bundleIdentifier = "com.ezzy.downright"

    static var supportDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["DOWNRIGHT_SUPPORT_DIRECTORY"],
           !override.isEmpty
        {
            return URL(fileURLWithPath: override, isDirectory: true).standardizedFileURL
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Downright", isDirectory: true)
    }

    /// Content-addressed snapshot store for local time-travel (§8.3).
    static var historyDirectory: URL {
        supportDirectory.appendingPathComponent("history", isDirectory: true)
    }

    /// Per-document reading state: scroll position, mode, zoom, folds (§8.2).
    static var stateDirectory: URL {
        supportDirectory.appendingPathComponent("state", isDirectory: true)
    }

    /// Named session YAML files (see Docs/NAMED-SESSIONS.md).
    static var sessionsDirectory: URL {
        supportDirectory.appendingPathComponent("Sessions", isDirectory: true)
    }

    /// Crash-safe unsaved-buffer journals. Each dirty document writes its
    /// current text here so SIGKILL cannot lose edits that never reached the
    /// source file; records clear when the document is saved or discarded.
    static var recoveryDirectory: URL {
        supportDirectory.appendingPathComponent("recovery", isDirectory: true)
    }

    static var themesDirectory: URL {
        supportDirectory.appendingPathComponent("Themes", isDirectory: true)
    }

    static var preferencesFile: URL {
        supportDirectory.appendingPathComponent("preferences.json")
    }

    static var keybindingsFile: URL {
        supportDirectory.appendingPathComponent("keybindings.json")
    }

    static var sessionFile: URL {
        supportDirectory.appendingPathComponent("session.json")
    }

    /// Present while a run owns the support directory. A clean quit removes
    /// it; a crash or SIGKILL leaves it so the next launch can restore the
    /// session that was open at the crash.
    static var activeRunMarkerFile: URL {
        supportDirectory.appendingPathComponent("active-run")
    }

    /// Where the opt-in diagnostic log lives. `~/Library/Logs/Downright` is the
    /// place Console and `tail -f` look; an overridden support directory (tests,
    /// scripted runs) keeps its log next to the rest of its disposable state.
    static var logsDirectory: URL {
        if ProcessInfo.processInfo.environment["DOWNRIGHT_SUPPORT_DIRECTORY"]?.isEmpty == false {
            return supportDirectory.appendingPathComponent("Logs", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Downright", isDirectory: true)
    }

    static var logFile: URL {
        logsDirectory.appendingPathComponent("downright.log", isDirectory: false)
    }

    /// What a support directory is for, in the words the user would use.  When
    /// the directory cannot be created the warning has to name the feature that
    /// stops working, not the path that failed.
    enum Purpose: CaseIterable {
        case support, history, state, recovery, sessions, themes

        var directory: URL {
            switch self {
            case .support: return supportDirectory
            case .history: return historyDirectory
            case .state: return stateDirectory
            case .recovery: return recoveryDirectory
            case .sessions: return sessionsDirectory
            case .themes: return themesDirectory
            }
        }

        /// Reads as the tail of "Downright can't save …".
        var featureDescription: String {
            switch self {
            case .support: return "your settings, keyboard shortcuts, or the last session"
            case .history: return "version history, so change review has nothing to compare against"
            case .state: return "reading positions, folds, or the recent files list"
            case .recovery: return "unsaved changes if Downright closes unexpectedly"
            case .sessions: return "named session files"
            case .themes: return "imported themes"
            }
        }
    }

    /// A directory Downright could not create, and what that costs the user.
    struct PreparationFailure {
        var purpose: Purpose
        var error: Error
    }

    static func create(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Best-effort creation for call sites that are about to write anyway and
    /// will report their own write failure.  Callers that need to know use
    /// `create(_:)`.
    @discardableResult
    static func ensure(_ directory: URL) -> URL {
        try? create(directory)
        return directory
    }

    /// Creates every directory the app needs and reports the ones it could not.
    /// A failure here disables a whole feature for the rest of the session, so
    /// the caller is expected to say so rather than let it fail silently.
    static func prepareAll() -> [PreparationFailure] {
        Purpose.allCases.compactMap { purpose in
            do {
                try create(purpose.directory)
                return nil
            } catch {
                return PreparationFailure(purpose: purpose, error: error)
            }
        }
    }
}
