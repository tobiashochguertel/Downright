import AppKit
import MarkdownCore
import MarkdownRender

/// App-wide settings.  Everything here is a deliberate default, not an accident
/// — the ones that matter are called out in the spec and carry a note here.
enum LastDocumentCloseBehavior: String, Codable, CaseIterable {
    case showStartWindow, quit, doNothing

    var title: String {
        switch self {
        case .showStartWindow: return L10n.tr("Show start window")
        case .quit: return L10n.tr("Quit Downright")
        case .doNothing: return L10n.tr("Do nothing")
        }
    }
}

enum VerticalTabsPosition: String, Codable, CaseIterable, Sendable {
    case left, right
}

/// The app's light/dark appearance decision: follow macOS, always light, or
/// always dark. The light and dark palette choices stay separate preferences.
enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case system
    case light
    case dark

    var symbolName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// Where document tabs live. One value instead of "sidebar on/off" plus a
/// side, so the native tab bar and the sidebar cannot both be on: the strip is
/// only visible for `.horizontal`.
enum TabPlacement: String, Codable, CaseIterable, Sendable {
    case horizontal
    case verticalLeading
    case verticalTrailing

    var isVertical: Bool { self != .horizontal }

    /// The sidebar's own layout only needs the side.
    var sidebarPosition: VerticalTabsPosition {
        self == .verticalTrailing ? .right : .left
    }

    var title: String {
        switch self {
        case .horizontal: L10n.tr("Horizontal (window tabs)")
        case .verticalLeading: L10n.tr("Vertical, left")
        case .verticalTrailing: L10n.tr("Vertical, right")
        }
    }
}

final class Preferences {
    static let shared = Preferences()

    struct Values: Codable, Equatable {
        var themeName: String = "Paper Light"
        var darkThemeName: String = "Warm Dark"
        /// The header appearance switch's three-state mode. System follows
        /// macOS; Light and Dark pin both the palette slot and the appearance.
        var appearanceMode: AppearanceMode = .system
        /// Backwards-compatible projection of `appearanceMode` (System = true).
        var followsSystemAppearance: Bool {
            get { appearanceMode == .system }
            set { appearanceMode = newValue ? .system : .light }
        }
        /// Tracks the one-time repair for settings written before following
        /// macOS appearance became the stable default. Keeping the marker
        /// lets a user opt out again after the repair without losing that
        /// choice on every launch.
        private var appearancePreferenceVersion: Int = 1
        /// Quick Look is a separate sandboxed process. Its default follows
        /// macOS, with an explicit override for readers who want a fixed mode.
        var previewAppearance: PreviewAppearance = .system

        var typography: TypographyConfig = .default
        /// Text size is app-wide rather than per document (§7.1).
        var textSizeAdjustment: CGFloat = 0

        /// Defaults **off**: agents and code hate smart quotes (§6.4).
        var typographicSubstitution: Bool = false
        var showInvisibles: Bool = false
        /// Draw the hairline edge around inline code pills. On by default: the
        /// fill alone is faint on a dark ground. Off leaves the tint only,
        /// which some readers find quieter between the words either side.
        var inlineCodeBorders: Bool = true
        /// Draw the tinted background behind inline code words. On by default;
        /// turning it off leaves the monospace code words without a pill.
        var inlineCodeBackgroundEnabled: Bool = true
        /// Optional `#rrggbb` override for the inline code background. `nil`
        /// uses the active theme's palette colour.
        var inlineCodeBackgroundColor: String?
        /// Source-wrapped prose reads as one paragraph while source bytes stay intact.
        var reflowHardWrappedParagraphs: Bool = true
        /// Single newlines inside a paragraph render as line breaks (the
        /// CommonMark "breaks" option) instead of joining with a space.
        var preserveSoftLineBreaks: Bool = false
        /// Clicking or selecting inside a table leaves it rendered instead of
        /// swapping the block to its Markdown source. Editing in place still
        /// reveals the source. Defaults off so Live mode keeps its full
        /// in-place-editing behaviour.
        var keepTablesRendered: Bool = false
        /// The same opt-out for Mermaid and PlantUML diagrams.
        var keepDiagramsRendered: Bool = false
        /// Opt-in: resolve Pandoc-style `[@key]` citations from a document-local
        /// bibliography named in front matter and draw a reference list at the
        /// end. Off leaves every document's source literal.
        var renderCitations: Bool = false
        var typewriterScrolling: Bool = false
        var focusMode: Bool = false

        /// Auto-collapse code blocks longer than this in Read mode (§5.1).
        var codeBlockCollapseThreshold: Int = 20
        /// The rendered document stays editable; Source is an explicit choice.
        var defaultMode: RenderMode = .live
        var restoreSession: Bool = true
        /// Where document tabs live. Horizontal keeps AppKit's window tab bar;
        /// the vertical placements hide it and show the sidebar instead.
        var tabPlacement: TabPlacement = .horizontal
        /// The icon-only rail is a collapsed sidebar, not a hidden one.
        var verticalTabsCollapsed: Bool = false
        /// Width of the expanded vertical tabs sidebar in points. The rail
        /// stays 46 pt; this is what a pointer drag on the sidebar edge sets.
        var verticalTabsSidebarWidth: CGFloat = 220
        /// Opt-in dual-sidebar layout: a second vertical sidebar opposite the
        /// open-documents sidebar.
        var secondSidebarEnabled: Bool = false
        /// Which side hosts the open-documents sidebar in dual layout.
        var openDocumentsSidebarPosition: VerticalTabsPosition = .left
        var secondarySidebarCollapsed: Bool = false
        var secondarySidebarWidth: CGFloat = 220
        /// Ordered widget configuration for the vertical sidebar(s). Unknown
        /// ids are ignored on load and newly registered widgets are appended
        /// disabled, so upgrading never drops the reader's arrangement.
        var sidebarWidgets: [SidebarWidgetSetting] = SidebarWidgetSetting.defaults
        /// Group open documents under their Git project. Opt-in and vertical
        /// placement only; horizontal tabs and document order stay flat.
        var groupVerticalTabsByProject: Bool = false
        var verticalSidebarProjectSort: ProjectSortOrder = .openedFirst
        var verticalSidebarDocumentSort: DocumentSortOrder = .workspace
        /// Sidebar project/non-project section ids the reader folded. Kept
        /// globally so a project stays folded across document opens, window
        /// rebuilds, crashes and relaunches.
        var verticalSidebarCollapsedSections: [String] = []
        /// Opt-in: show project documents under their nested folder tree.
        var verticalSidebarNestedFolders: Bool = false
        /// Runtime toggle for the nested folder tree (shown when enabled).
        var verticalSidebarFoldersVisible: Bool = true
        /// Folder ids (section + relative path) the reader folded.
        var verticalSidebarCollapsedFolders: [String] = []
        /// Opt-in: when a document opens in a folded project section, unfold
        /// that project instead of keeping it collapsed.
        var verticalSidebarAutoExpandProjectOnOpen: Bool = false
        /// Opt-in: show a red count badge on project headers for new documents
        /// and unread updates.
        var verticalSidebarProjectActivityBadges: Bool = false
        /// Opt-in: looking at an ordered document moves it one step earlier
        /// and re-indexes the opening numbers.
        var compactOpeningOrderAfterViewing: Bool = false
        /// Optional automatic project re-scans beside the manual Refresh button.
        var verticalSidebarRefreshOnFocus: Bool = false
        var verticalSidebarRefreshAfterTimer: Bool = false
        var verticalSidebarRefreshIntervalSeconds: Int = 30
        var verticalSidebarRefreshButtonPosition: SidebarActionPosition = .top
        /// Feedback for the manual Refresh button. Automatic refreshes stay
        /// quiet so a timer cannot chirp at the reader.
        var verticalSidebarRefreshVisualFeedback: Bool = true
        var verticalSidebarRefreshSound: Bool = false
        var lastDocumentCloseBehavior: LastDocumentCloseBehavior = .showStartWindow
        var language: AppLanguage = .system

        var externalEditor: ExternalEditor = .systemDefault
        var resolvePathTokens: Bool = true
        /// Extra directories to scan for siblings, relative to the document (§8.7).
        var siblingScanDirectories: [String] = ["docs", "plans", ".claude", "notes", "specs"]

        var historyMaximumDays: Int = 30
        var historyMaximumMegabytes: Int = 500
        var watchFiles: Bool = true

        var vimKeys: Bool = false
        /// Off by default: autosave writes the document to disk on every change
        /// and during idle, which can interfere with agents also writing the
        /// same file.  Turn it on only when working alone.
        var autosaveEnabled: Bool = false
        /// §14's recommendation: reveal markers at the primary caret only.
        var revealMarkersAtAllCursors: Bool = false
        /// Defaults **off**.  DESIGN.md's "Avoid" list names a permanent status
        /// bar outright, and the two things such a bar would report are already
        /// answered elsewhere: word count and read time live in the density
        /// gutter's hover summary, and an unsaved document is marked in the
        /// window's own close button.  It stays available for anyone who wants
        /// a live line-and-column readout while editing, which nothing else in
        /// the app provides.
        var showStatusBar: Bool = false
        /// Beyond this size Read mode switches to windowed rendering (§15 Q4).
        var largeFileThresholdMegabytes: Int = 5

        /// How many times the app has been launched, counting this one.  The
        /// start window uses it to retire first-run affordances on a schedule
        /// rather than leaving them up forever.
        var launchCount: Int = 0
        /// Set the first time the tour is opened, from anywhere.
        var hasTakenTour: Bool = false
        /// Set once the first-run setup panel has been answered, either way.
        /// "Not now" is an answer: the panel does not come back uninvited.
        var hasAnsweredSetup: Bool = false
        var starPrompt = StarPromptUsage()
        /// Where the bundle was when LaunchServices and `pluginkit` were last
        /// told about it.  Both record an absolute path, so a moved or renamed
        /// app silently loses its Quick Look extensions until it re-registers.
        var lastRegisteredBundlePath: String = ""

        init() {}

        /// Written by versions that had a separate on/off switch and a side.
        /// Read only: the first save rewrites the file with `tabPlacement`.
        private enum LegacyCodingKeys: String, CodingKey {
            case verticalTabsEnabled
            case verticalTabsPosition
        }

        /// The pre-three-mode boolean is still read once when `appearanceMode`
        /// is absent, so older settings files migrate without losing intent.
        private enum LegacyAppearanceCodingKeys: String, CodingKey {
            case followsSystemAppearance
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
                (try? c.decodeIfPresent(T.self, forKey: key)) .flatMap { $0 } ?? fallback
            }
            func legacy<T: Decodable>(_ key: LegacyCodingKeys, _ fallback: T) -> T {
                guard let box = try? decoder.container(keyedBy: LegacyCodingKeys.self),
                      let value: T = try? box.decodeIfPresent(T.self, forKey: key)
                else { return fallback }
                return value
            }
            themeName = get(.themeName, "Paper Light")
            darkThemeName = get(.darkThemeName, "Warm Dark")
            if let mode = try? c.decode(AppearanceMode.self, forKey: .appearanceMode) {
                appearanceMode = mode
            } else {
                let legacyBox = try? decoder.container(keyedBy: LegacyAppearanceCodingKeys.self)
                let legacyFollows = (try? legacyBox?.decodeIfPresent(
                    Bool.self, forKey: .followsSystemAppearance
                )) ?? nil
                appearanceMode = (legacyFollows ?? true) ? .system : .light
            }
            appearancePreferenceVersion = get(.appearancePreferenceVersion, 0)
            if appearancePreferenceVersion < 1 {
                appearanceMode = .system
                appearancePreferenceVersion = 1
            }
            previewAppearance = get(.previewAppearance, .system)
            typography = get(.typography, TypographyConfig.default)
            textSizeAdjustment = get(.textSizeAdjustment, 0)
            typographicSubstitution = get(.typographicSubstitution, false)
            showInvisibles = get(.showInvisibles, false)
            inlineCodeBorders = get(.inlineCodeBorders, true)
            inlineCodeBackgroundEnabled = get(.inlineCodeBackgroundEnabled, true)
            inlineCodeBackgroundColor = try? c.decode(
                String.self, forKey: .inlineCodeBackgroundColor
            )
            reflowHardWrappedParagraphs = get(.reflowHardWrappedParagraphs, true)
            preserveSoftLineBreaks = get(.preserveSoftLineBreaks, false)
            keepTablesRendered = get(.keepTablesRendered, false)
            keepDiagramsRendered = get(.keepDiagramsRendered, false)
            renderCitations = get(.renderCitations, false)
            typewriterScrolling = get(.typewriterScrolling, false)
            focusMode = get(.focusMode, false)
            codeBlockCollapseThreshold = get(.codeBlockCollapseThreshold, 20)
            defaultMode = get(.defaultMode, RenderMode.live).normalizedForEditing
            restoreSession = get(.restoreSession, true)
            if let stored = try? c.decode(TabPlacement.self, forKey: .tabPlacement) {
                tabPlacement = stored
            } else if legacy(.verticalTabsEnabled, false) {
                // A vertical sidebar was on: keep the side it was on.
                tabPlacement = legacy(.verticalTabsPosition, VerticalTabsPosition.left) == .right
                    ? .verticalTrailing
                    : .verticalLeading
            } else {
                tabPlacement = .horizontal
            }
            verticalTabsCollapsed = get(.verticalTabsCollapsed, false)
            verticalTabsSidebarWidth = get(.verticalTabsSidebarWidth, 220)
            secondSidebarEnabled = get(.secondSidebarEnabled, false)
            openDocumentsSidebarPosition = get(.openDocumentsSidebarPosition, .left)
            secondarySidebarCollapsed = get(.secondarySidebarCollapsed, false)
            secondarySidebarWidth = get(.secondarySidebarWidth, 220)
            sidebarWidgets = get(.sidebarWidgets, SidebarWidgetSetting.defaults)
            groupVerticalTabsByProject = get(.groupVerticalTabsByProject, false)
            verticalSidebarProjectSort = get(.verticalSidebarProjectSort, .openedFirst)
            verticalSidebarDocumentSort = get(.verticalSidebarDocumentSort, .workspace)
            verticalSidebarCollapsedSections = get(.verticalSidebarCollapsedSections, [])
            verticalSidebarNestedFolders = get(.verticalSidebarNestedFolders, false)
            verticalSidebarFoldersVisible = get(.verticalSidebarFoldersVisible, true)
            verticalSidebarCollapsedFolders = get(.verticalSidebarCollapsedFolders, [])
            verticalSidebarAutoExpandProjectOnOpen = get(.verticalSidebarAutoExpandProjectOnOpen, false)
            verticalSidebarProjectActivityBadges = get(.verticalSidebarProjectActivityBadges, false)
            compactOpeningOrderAfterViewing = get(.compactOpeningOrderAfterViewing, false)
            verticalSidebarRefreshOnFocus = get(.verticalSidebarRefreshOnFocus, false)
            verticalSidebarRefreshAfterTimer = get(.verticalSidebarRefreshAfterTimer, false)
            verticalSidebarRefreshIntervalSeconds = get(.verticalSidebarRefreshIntervalSeconds, 30)
            verticalSidebarRefreshButtonPosition = get(.verticalSidebarRefreshButtonPosition, .top)
            verticalSidebarRefreshVisualFeedback = get(.verticalSidebarRefreshVisualFeedback, true)
            verticalSidebarRefreshSound = get(.verticalSidebarRefreshSound, false)
            lastDocumentCloseBehavior = get(.lastDocumentCloseBehavior, .showStartWindow)
            language = get(.language, .system)
            externalEditor = get(.externalEditor, ExternalEditor.systemDefault)
            resolvePathTokens = get(.resolvePathTokens, true)
            siblingScanDirectories = get(.siblingScanDirectories, ["docs", "plans", ".claude", "notes", "specs"])
            historyMaximumDays = get(.historyMaximumDays, 30)
            historyMaximumMegabytes = get(.historyMaximumMegabytes, 500)
            watchFiles = get(.watchFiles, true)
            vimKeys = get(.vimKeys, false)
            autosaveEnabled = get(.autosaveEnabled, false)
            revealMarkersAtAllCursors = get(.revealMarkersAtAllCursors, false)
            showStatusBar = get(.showStatusBar, false)
            largeFileThresholdMegabytes = get(.largeFileThresholdMegabytes, 5)
            launchCount = get(.launchCount, 0)
            hasTakenTour = get(.hasTakenTour, false)
            hasAnsweredSetup = get(.hasAnsweredSetup, false)
            starPrompt = get(.starPrompt, StarPromptUsage())
            lastRegisteredBundlePath = get(.lastRegisteredBundlePath, "")
        }
    }

    /// How the settings file was read at launch.  "Missing" and "unreadable"
    /// are different events and must not share a code path: the first is the
    /// ordinary first run, the second is a file that still holds the user's
    /// settings and must never be quietly overwritten by defaults.
    enum Load: Equatable {
        case absent
        case loaded
        /// The file existed but could not be decoded.  The original was moved
        /// aside so the user can inspect or repair it.
        case recovered(backup: URL?)
    }

    private(set) var values: Values {
        didSet {
            guard values != oldValue else { return }
            if values.language != oldValue.language {
                L10n.setPreferredLanguage(values.language, syncAppleLanguages: true)
            }
            persist()
            // Local engagement bookkeeping must not redecorate every document.
            var previousSettings = oldValue
            previousSettings.starPrompt = values.starPrompt
            guard values != previousSettings else { return }
            NotificationCenter.default.post(name: Preferences.didChange, object: self)
        }
    }

    /// What happened when the settings file was read.
    private(set) var load: Load = .absent

    /// True when this launch found no settings file at all — the signal the
    /// app uses to decide whether to offer the welcome document.
    var isFirstRun: Bool { load == .absent }

    /// Set when the settings file existed but could not be decoded.  Installed
    /// by the app so the fault reaches the user; assigning it after the fact
    /// reports immediately, which it must, because loading happens inside the
    /// singleton's initialiser.
    var onLoadFault: ((Load) -> Void)? {
        didSet {
            if case .recovered = load { onLoadFault?(load) }
        }
    }

    /// Last settings write failure, if any.  Settings changes remain available
    /// in memory; callers can surface this without losing the new values.
    private(set) var lastPersistenceError: Error?

    /// Called on the *first* failed write of a run of failures, never again
    /// until a write succeeds.  Dragging a stepper on a full disk is one fault,
    /// not one fault per increment.
    var onPersistenceFailure: ((Error) -> Void)?

    static let didChange = Notification.Name("com.ezzy.downright.preferencesDidChange")

    private init() {
        lastPersistenceError = nil
        let (loaded, load) = Preferences.read(contentsOf: AppPaths.preferencesFile)
        self.load = load
        if let loaded {
            values = loaded
        } else {
            values = Values()
            // No usable settings: adopt whichever editor the user actually has,
            // since "System Default" for a .ts file is rarely what they want
            // (§8.4).
            values.externalEditor = ExternalEditor.bestAvailable
        }
        L10n.setPreferredLanguage(values.language)
        PreviewAppearanceStore.write(
            appearance: values.previewAppearance,
            lightThemeName: values.themeName,
            darkThemeName: values.darkThemeName,
            measureCharacters: values.typography.measureCharacters,
            language: values.language.rawValue
        )
        SnapshotStore.shared.maximumAge = TimeInterval(values.historyMaximumDays) * 86_400
        SnapshotStore.shared.maximumBytes = values.historyMaximumMegabytes * 1024 * 1024
    }

    /// Reads the settings file, preserving a file that exists but cannot be
    /// decoded.  Returning the outcome rather than swallowing it is the whole
    /// point: silently reverting to defaults loses every setting the user has
    /// ever changed, and the next change writes that loss to disk.
    private static func read(contentsOf url: URL) -> (Values?, Load) {
        guard let data = try? Data(contentsOf: url) else { return (nil, .absent) }
        if let decoded = try? JSONDecoder().decode(Values.self, from: data) {
            return (decoded, .loaded)
        }
        return (nil, .recovered(backup: moveAside(url)))
    }

    /// Moves an undecodable settings file to `preferences.json.bad` so the next
    /// write does not destroy it.  Returns where it went, or nil if even that
    /// failed — in which case the caller still reports the fault.
    private static func moveAside(_ url: URL) -> URL? {
        let backup = url.appendingPathExtension("bad")
        let manager = FileManager.default
        try? manager.removeItem(at: backup)
        do {
            try manager.moveItem(at: url, to: backup)
            return backup
        } catch {
            return nil
        }
    }

    /// Single mutation point, so persistence and the change notification can
    /// never be forgotten at a call site.
    func update(_ mutate: (inout Values) -> Void) {
        var copy = values
        mutate(&copy)
        values = copy
        SnapshotStore.shared.maximumAge = TimeInterval(copy.historyMaximumDays) * 86_400
        SnapshotStore.shared.maximumBytes = copy.historyMaximumMegabytes * 1024 * 1024
    }

    private func persist() {
        AppPaths.ensure(AppPaths.supportDirectory)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(values)
            try data.write(to: AppPaths.preferencesFile, options: .atomic)
            PreviewAppearanceStore.write(
                appearance: values.previewAppearance,
                lightThemeName: values.themeName,
                darkThemeName: values.darkThemeName,
                measureCharacters: values.typography.measureCharacters,
                language: values.language.rawValue
            )
            lastPersistenceError = nil
        } catch {
            // Edge-triggered: report the first failure of a run and stay quiet
            // until a write succeeds again.  A stepper drag on a full disk is
            // dozens of writes and must not be dozens of warnings.
            let isFirstOfRun = lastPersistenceError == nil
            lastPersistenceError = error
            if isFirstOfRun { onPersistenceFailure?(error) }
        }
    }

    // MARK: - Derived

    /// Typography with the app-wide text size adjustment folded in (§7.1).
    var effectiveTypography: TypographyConfig {
        var typography = values.typography
        typography.bodySize = max(10, min(28, typography.bodySize + values.textSizeAdjustment))
        return typography
    }

    var largeFileThresholdBytes: Int { values.largeFileThresholdMegabytes * 1024 * 1024 }

    func themeName(for appearance: NSAppearance) -> String {
        switch values.appearanceMode {
        case .system:
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark ? values.darkThemeName : values.themeName
        case .light:
            return values.themeName
        case .dark:
            return values.darkThemeName
        }
    }
}

enum ThemePreferenceSlot: Equatable {
    case light
    case dark
}

extension Preferences.Values {
    /// Theme choice and appearance mode are separate decisions. A palette
    /// selection must never silently stop the app following macOS.
    mutating func selectTheme(named name: String, for slot: ThemePreferenceSlot) {
        switch slot {
        case .light: themeName = name
        case .dark: darkThemeName = name
        }
    }
}
