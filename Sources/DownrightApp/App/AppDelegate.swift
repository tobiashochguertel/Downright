import AppKit
import UniformTypeIdentifiers
import drdownright
import MarkdownCore
import MarkdownRender

enum DocumentOpenDisposition {
    /// Join the active document window's native tab group when one exists.
    case tab
    /// Keep the document in a separate window.
    case window
}

/// Whether two URLs name the same file.
///
/// A case-sensitive path comparison is wrong on the case-insensitive volumes
/// most Macs use: `README.md` and `readme.md` are one file, and opening both
/// gives two buffers writing over each other.  Ask the file system for identity
/// when it can answer, and fold case when it cannot.
enum FileIdentity {
    static func sameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        let left = lhs.resolvingSymlinksInPath().standardizedFileURL
        let right = rhs.resolvingSymlinksInPath().standardizedFileURL
        if let a = identifier(of: left), let b = identifier(of: right) {
            return a.isEqual(b)
        }
        return left.path.compare(right.path, options: .caseInsensitive) == .orderedSame
    }

    /// Inode identity, available only for a file that exists right now.
    private static func identifier(of url: URL) -> (any NSObjectProtocol)? {
        try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
    }
}

/// The bundled tour.
///
/// Opening it must not touch the reader's own files, so the bundle copy is
/// materialised in a temporary folder and opened from there: the tour stays
/// editable — poking at it is half the point — and nothing lands on disk that
/// the reader has to clean up.
enum WelcomeDocument {
    static var materializedURL: URL {
        URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("Downright Tour", isDirectory: true)
            .appendingPathComponent("Welcome to Downright.md")
    }

    static func isTour(_ url: URL) -> Bool { FileIdentity.sameFile(url, materializedURL) }

    static var bundled: URL? {
        L10n.localizedWelcomeTourURL()
    }

    static var isAvailable: Bool { bundled != nil }

    static func materialize() throws -> URL {
        guard let bundled else {
            throw CocoaError(.fileNoSuchFile)
        }
        let manager = FileManager.default
        let copy = materializedURL
        let folder = copy.deletingLastPathComponent()
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        // A fresh copy every time: the tour should read the same on the second
        // visit as on the first, whatever the reader typed into it. Render
        // shortcut tokens at open time so customized bindings stay truthful.
        try? manager.removeItem(at: copy)
        let source = try String(contentsOf: bundled, encoding: .utf8)
        let rendered = try WelcomeTour.render(source)
        try rendered.write(to: copy, atomically: true, encoding: .utf8)
        return copy
    }
}

/// A test-owned seam for app-level document lookup. Production leaves
/// `documentProvider` nil and only looks at live workspaces; tests that keep
/// offscreen fixtures supply their own registry instead of AppDelegate owning
/// a collection the app never writes to.
@MainActor
protocol OpenDocumentProviding: AnyObject {
    var openDocuments: [DocumentWindowController] { get }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var workspaces: [DocumentWorkspace] = []
    private var isReplacingSession = false
    private var isRestoringSession = false
    /// True when the previous process left the active-run marker behind: the
    /// last launch ended with a crash or SIGKILL, not a clean quit.
    private(set) var launchedAfterCrash = false
    private var hasCompletedInitialSessionRestore = false
    private var pendingSessionRequests: [CommandLineSessionRequest] = []

    /// Non-nil only in tests that own offscreen document fixtures.
    var documentProvider: (any OpenDocumentProviding)?

    /// A session this large is worth saying out loud in the log: the restore is
    /// lazy, so only the active document is built, but the reader does open a
    /// window full of tabs. The number is the point where the tab surfaces, not
    /// the documents, become the cost.
    static let largeSessionDocumentCount = 50

    /// Every warning the app raised, whether or not a window was there to show
    /// it. The session tests count these: a warning that is presented is no
    /// longer in the queue.
    private(set) var warningsRaised = 0
    private(set) var lastWarningRaised: (title: String, message: String)?
    var warningsRaisedForTesting: Int { warningsRaised }
    var lastWarningForTesting: (title: String, message: String)? { lastWarningRaised }

    /// Warnings queued for presentation, for the session-report tests.
    var pendingWarningsForTesting: [(title: String, message: String)] {
        pendingWarnings.map { ($0.title, $0.message) }
    }

    /// How many windows the app holds, for the New Window regression tests.
    var workspaceCountForTesting: Int { workspaces.count }

    /// The workspaces the app holds, for teardown in the session tests.
    var workspacesForTesting: [DocumentWorkspace] { workspaces }

    /// Open documents across every workspace, in workspace order, followed by
    /// fixtures from a test-provided provider when one is installed.
    var documentControllers: [DocumentWindowController] {
        workspaces.flatMap(\.documents) + (documentProvider?.openDocuments ?? [])
    }

    /// The workspace a new document, a menu command or `down` should use: the
    /// one whose window is key (or whose floating panel is), else the front
    /// visible one, else the last.
    var activeWorkspace: DocumentWorkspace? {
        if let key = NSApp.keyWindow,
           let workspace = workspaces.first(where: {
               $0.window === key || $0.window === key.parent
           }) {
            return workspace
        }
        return workspaces.last(where: { $0.window?.isVisible == true }) ?? workspaces.last
    }

    /// Build identity for the diagnostic log. A test process has no app bundle.
    static var runningVersion: String {
        let bundle = Bundle.main
        guard let short = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        else { return "dev" }
        return "\(short) (\(build))"
    }
    private var preferencesWindow: NSWindowController?
    private var startWindow: StartWindowController?
    private var setupWindow: SetupWindowController?
    private lazy var starPrompt = StarPromptCoordinator(
        usage: Preferences.shared.values.starPrompt,
        save: { usage in Preferences.shared.update { $0.starPrompt = usage } },
        document: { [weak self] in self?.activeWorkspace?.active },
        openRepository: { [weak self] in self?.openProjectPage(nil) }
    )
    private let servicesProvider = DownrightServicesProvider()
    /// Set by `down --edit`; applies to the documents opened in this launch only.
    private var launchMode: RenderMode?
    /// Set by `down --line`; applies to command-line documents in this launch only.
    private var launchLine: Int?
    /// Set by `down --review`; applies to command-line documents in this launch only.
    private var launchReview = false
    /// Debug-only `--downright-demo-update`: show the "Update Now" pill with
    /// synthetic metadata so the update surface can be worked on directly.
    private var launchDemoUpdate = false
    /// Launch Services can deliver an open request between NSApplication's
    /// will-finish and did-finish callbacks. Keep that request alive until the
    /// app has installed its menus, preferences, and first-run surfaces rather
    /// than letting a cold "Open With" silently fall through.
    private var hasFinishedLaunching = false
    private var pendingOpenURLs: [URL] = []
    private var appearanceObservation: NSKeyValueObservation?
    private var warningWindowObserver: NSObjectProtocol?
    private var lastAppliedLanguage: AppLanguage = Preferences.shared.values.language
    private static let systemThemeChanged = Notification.Name("AppleInterfaceThemeChangedNotification")

    // MARK: - Lifecycle

    func applicationWillFinishLaunching(_ notification: Notification) {
        hasFinishedLaunching = false
        installTerminationSignalHandler()
        reportUnavailableStorage(AppPaths.prepareAll())
        markRunStarted()
        // Counted before anything can read it, so first-run affordances all
        // agree about which launch this is.
        Preferences.shared.update { $0.launchCount += 1 }
        parseLaunchArguments()
        NSApp.mainMenu = MainMenu.build()
        applySelectedTheme()
        IntegrationRegistry.shared.openHandler = { [weak self] url in
            _ = self?.open(url)
        }
        NSRegisterServicesProvider(servicesProvider, "Downright")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // First line of the diagnostic log: which build is running, and
        // whether the file sink is on. Logging is read live from defaults, so
        // this is the only place that has to state the starting point.
        AppLog.write(
            .info,
            "app",
            "launch version=\(Self.runningVersion) logging=\(AppLog.level.rawValue)"
                + " fileLog=\(DebugLogging.isEnabled) uncleanExit=\(launchedAfterCrash)"
        )
        // Start the Sparkle updater after launch, as the spec requires.  Dev
        // bundles without the Sparkle Info.plist block make this a no-op.
        UpdateCoordinator.shared.start()
#if DEBUG
        if launchDemoUpdate {
            // Deliberately after the first window is up: the pill's arrival
            // emphasis is defined as "landed while the reader was here", so
            // firing it before there is a window to land in would only ever
            // exercise the silent path.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                MainActor.assumeIsolated {
                    UpdateCoordinator.shared.presentDemoUpdateForDebugging()
                }
            }
        }
#endif
        NotificationCenter.default.addObserver(
            self, selector: #selector(preferencesDidChange),
            name: Preferences.didChange, object: nil
        )
        // "Follow system appearance" has to mean *while running*, not "at the
        // next launch".  Nothing else watches the system flipping to Dark.
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.applySelectedTheme() }
        }
        // `NSApp.effectiveAppearance` can lag while a document window still
        // carries the old explicit appearance. The distributed system event is
        // the authoritative edge when macOS changes Light/Dark mode.
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(systemAppearanceDidChange(_:)),
            name: Self.systemThemeChanged,
            object: nil
        )
        Preferences.shared.onLoadFault = { [weak self] load in
            guard case .recovered(let backup) = load else { return }
            self?.reportSettingsRecovery(backup: backup)
        }
        Preferences.shared.onPersistenceFailure = { [weak self] error in
            DispatchQueue.main.async {
                self?.reportSettingsWriteFailure(error)
            }
        }
        // A launch-time fault can be queued before any application window is
        // visible. Retry when the first window appears instead of leaving the
        // warning stranded in memory.
        warningWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.flushWarnings() }
        }
        // The store refuses to overwrite a file it could not read, so the user
        // is the only one who can fix it — which means they have to be told.
        KeybindingStore.shared.onLoadFailure = { [weak self] error in
            self?.reportKeybindingsLoadFailure(error)
        }
        // History pruning at launch rather than on a timer: it touches the disk
        // and there is no reason to do it while the user is reading (§8.3).
        SnapshotStore.shared.schedulePrune()

        hasFinishedLaunching = true
        starPrompt.start()

        // The one-time setup panel: where the download-and-drag user gets their
        // file association, their Quick Look extensions, and `down`.  It never
        // appears when there is nothing left to do.
        let showingSetup = presentSetupIfNeeded()

        defer {
            AppLog.write(
                .debug,
                "tabs",
                "layout placement=\(Preferences.shared.values.tabPlacement.rawValue)"
                    + " workspaces=\(workspaces.count) documents=\(documentControllers.count)"
            )
            hasCompletedInitialSessionRestore = true
            drainPendingSessionRequests()
            flushWarnings()
            offerCrashReportIfNeeded()
            // Restored documents and the start window each order themselves
            // front as they appear, so the panel is re-raised once the rest of
            // the launch has settled rather than when it was created.
            if showingSetup { setupWindow?.window?.makeKeyAndOrderFront(nil) }
        }
        if openInitialSession() { return }
        showStartWindow()
    }

    /// The launch-time open decision. After an unclean exit the saved session
    /// takes priority even when macOS or the command line also delivered a
    /// file; that file then opens into the restored workspace instead of
    /// replacing it. Without a crash the old precedence is unchanged: pending
    /// URLs, then command-line paths, then the saved session, then start.
    ///
    /// `commandLineFiles` is injectable so tests exercise the same decision
    /// without reading the test runner's own arguments.
    @discardableResult
    func openInitialSession(commandLineFiles: [URL]? = nil) -> Bool {
        let commandLineFiles = commandLineFiles ?? commandLineFileURLs()
        if launchedAfterCrash,
           Preferences.shared.values.restoreSession,
           restoreSession() {
            if drainPendingOpenURLs() { return true }
            _ = openURLsFromCommandLine(commandLineFiles)
            AppLog.write(.info, "session", "unclean previous run restored")
            return true
        }
        if drainPendingOpenURLs() { return true }
        guard documentControllers.isEmpty else { return true }
        if openURLsFromCommandLine(commandLineFiles) { return true }
        if Preferences.shared.values.restoreSession, restoreSession() { return true }
        return false
    }

    /// Paths on the command line, for running straight out of `.build`
    /// during development. Launch Services never routes these through
    /// `application(_:open:)`, so without this the binary silently falls
    /// through to the open panel.
    private func commandLineFileURLs() -> [URL] {
        let arguments = Array(ProcessInfo.processInfo.arguments.dropFirst())
        var urls: [URL] = []
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            // `-NSDocumentRevisionsDebugMode YES` and friends arrive here too.
            if argument.hasPrefix("-") {
                if argument == "--mode" || argument == "--downright-line" {
                    index += 2
                } else {
                    index += 1
                }
                continue
            }
            let url = URL(fileURLWithPath: argument).standardizedFileURL
            if FileManager.default.fileExists(atPath: url.path) { urls.append(url) }
            index += 1
        }
        return urls
    }

    @discardableResult
    private func openURLsFromCommandLine(_ urls: [URL]) -> Bool {
        var opened = 0
        for url in urls {
            if open(url, mode: launchMode, line: launchLine, review: launchReview) != nil { opened += 1 }
        }
        return opened > 0
    }

    // Window menu: document cycling that works for both tab surfaces.
    @objc func showNextDocument(_ sender: Any?) {
        DocumentActivationService.shared.activateNextDocument()
    }

    @objc func showPreviousDocument(_ sender: Any?) {
        DocumentActivationService.shared.activatePreviousDocument()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows && documentControllers.isEmpty { showStartWindow() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLog.write(
            .info,
            "app",
            "terminate workspaces=\(workspaces.count) documents=\(documentControllers.count)"
        )
        starPrompt.stop()
        if let warningWindowObserver {
            NotificationCenter.default.removeObserver(warningWindowObserver)
            self.warningWindowObserver = nil
        }
        DistributedNotificationCenter.default().removeObserver(
            self, name: Self.systemThemeChanged, object: nil
        )
        NSUnregisterServicesProvider("Downright")
        saveSession()
        for controller in documentControllers { _ = controller.documentWillClose() }
        markRunEndedCleanly()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // One policy for unsaved work: ask.  Quitting used to write every dirty
        // buffer to disk without a word while closing a window offered
        // Save / Discard / Cancel — the same intent with opposite consequences,
        // and the silent one commits edits to a file an agent may also be
        // writing.  A failed save still cancels termination, or macOS tears the
        // process down after the alert and the buffer is lost.
        for controller in documentControllers where controller.markdownDocument.isDirty {
            controller.workspace?.activate(controller)
            controller.workspace?.window?.makeKeyAndOrderFront(nil)
            guard controller.confirmPendingChangesBeforeClose(markDiscardForWindowClose: true) else {
                // A Discard answered during this cancelled attempt keeps
                // holding: the buffer it refused is still on screen, and only
                // fresh work (the next edit) re-arms implicit saves.
                return .terminateCancel
            }
        }
        return .terminateNow
    }

    private func parseLaunchArguments() {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--mode"), index + 1 < arguments.count {
            launchMode = RenderMode(rawValue: arguments[index + 1])
        }
        if let index = arguments.firstIndex(of: "--downright-line"), index + 1 < arguments.count {
            launchLine = Int(arguments[index + 1])
        }
        launchReview = arguments.contains("--downright-review")
        launchDemoUpdate = arguments.contains("--downright-demo-update")
    }

    // MARK: - Opening

    private func openDeliveredURL(_ url: URL) {
        if url.isFileURL {
            open(url)
        } else if let request = CommandLineSessionRequest.receive(url) {
            if hasCompletedInitialSessionRestore {
                handleCommandLineSession(request)
            } else {
                pendingSessionRequests.append(request)
            }
        } else if let request = CommandLineOpenRequest.receive(url) {
            openFromCommandLine(request)
        }
    }

    private func openFromCommandLine(_ request: CommandLineOpenRequest) {
        for url in request.urls {
            guard (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]))?
                .isRegularFile == true else { continue }
            let mode: RenderMode? = request.edit ? .live : nil
            guard let destination = open(url, mode: mode) else { continue }
            if let mode, destination.mode != mode { destination.applyMode(mode) }
            destination.applyCommandLineOpen(line: request.line, review: request.review)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard hasFinishedLaunching else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        for url in urls { openDeliveredURL(url) }
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        guard hasFinishedLaunching else {
            pendingOpenURLs.append(URL(fileURLWithPath: filename))
            return true
        }
        return open(URL(fileURLWithPath: filename)) != nil
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        let urls = filenames.map(URL.init(fileURLWithPath:))
        guard hasFinishedLaunching else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        for url in urls { open(url) }
    }

    @discardableResult
    private func drainPendingOpenURLs() -> Bool {
        guard !pendingOpenURLs.isEmpty else { return false }
        let urls = pendingOpenURLs
        pendingOpenURLs.removeAll(keepingCapacity: true)
        for url in urls { openDeliveredURL(url) }
        return urls.contains(where: \.isFileURL) || !workspaces.isEmpty
    }

    @discardableResult
    func open(
        _ url: URL,
        mode: RenderMode? = nil,
        line: Int? = nil,
        review: Bool = false,
        disposition: DocumentOpenDisposition = .tab,
        tabbingWith explicitHost: NSWindow? = nil,
        origin: StarPromptUsage.OpenOrigin = .user
    ) -> DocumentWindowController? {
        // One buffer per file: reopening a file you already have open should
        // raise it, not give you two documents over the same bytes.
        if let existing = focusOpenDocument(at: url) {
            existing.applyCommandLineOpen(line: line, review: review)
            return existing
        }

        let workspace: DocumentWorkspace
        switch disposition {
        case .tab:
            if let explicitHost,
               let host = workspaces.first(where: { $0.window === explicitHost }) {
                workspace = host
            } else {
                workspace = activeWorkspace ?? makeWorkspace()
            }
        case .window:
            workspace = makeWorkspace()
        }

        let controller = DocumentWindowController(workspace: workspace)
        do {
            try controller.open(url, mode: mode ?? launchMode ?? Preferences.shared.values.defaultMode)
        } catch {
            presentOpenFailure(error, url: url)
            // Keep or restore the start window when nothing else is open, including
            // race-deleted recent files clicked while the start window was still up.
            if documentControllers.isEmpty { showStartWindow() }
            return nil
        }
        wire(controller)
        workspace.add(controller, activate: true)

        let parsed = controller.markdownDocument.parsed
        // Keep the importer's bounded large-file path. Ordinary documents can
        // index the same immutable snapshot the editor just opened.
        let openedURL = controller.markdownDocument.url ?? url
        let byteCount = try? openedURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let canReuse = SpotlightMetadataImporter.accepts(url)
            && byteCount.map { $0 <= 2 * 1024 * 1024 } == true
        let metadata = canReuse ? SpotlightMetadataImporter.metadata(for: parsed, url: url) : nil
        SpotlightIndexer.indexOpenedDocument(at: url, metadata: metadata)

        dismissStartWindow()
        workspace.showWindow(nil)
        workspace.window?.makeKeyAndOrderFront(nil)
        if let window = workspace.window { WindowTrace.shown(window) }
        controller.applyCommandLineOpen(line: line, review: review)
        starPrompt.recordOpen(origin: WelcomeDocument.isTour(openedURL) ? .tour : origin)
        return controller
    }

    private func focusOpenDocument(at url: URL) -> DocumentWindowController? {
        guard let existing = documentControllers.first(where: {
            guard let open = $0.documentURL else { return false }
            return FileIdentity.sameFile(open, url)
        }) else { return nil }
        if let workspace = existing.workspace {
            workspace.showWindow(nil)
            DocumentActivationService.shared.activate(document: existing, origin: .existingDocument)
            workspace.window?.makeKeyAndOrderFront(nil)
        } else {
            // An offscreen document (tests, previews) owns its own window.
            existing.showWindow(nil)
        }
        dismissStartWindow()
        return existing
    }

    /// A second workspace. It starts empty — the empty surface is where a
    /// document gets opened into it — and it is its own window from the first
    /// moment, so native macOS window tabs have something to group.
    @discardableResult
    func newWorkspace() -> DocumentWorkspace {
        let workspace = makeWorkspace()
        workspace.onEmptySurfaceOpen = { [weak self, weak workspace] in
            self?.showOpenPanel(hosting: workspace)
        }
        workspace.onEmptySurfaceOpenRecent = { [weak self, weak workspace] url in
            _ = try? self?.open(url, disposition: .tab, tabbingWith: workspace?.window)
        }
        workspace.showEmptySurface()
        workspace.showWindow(nil)
        workspace.window?.makeKeyAndOrderFront(nil)
        if let window = workspace.window { WindowTrace.shown(window) }
        dismissStartWindow()
        scheduleSessionSave()
        AppLog.write(.info, "workspace", "new window workspaces=\(workspaces.count)")
        return workspace
    }

    /// One window and the documents it shows. The workspace owns the window;
    /// documents are installed into it instead of each owning one.
    private func makeWorkspace(
        frame: NSRect = NSRect(x: 0, y: 0, width: 1020, height: 780)
    ) -> DocumentWorkspace {
        let workspace = DocumentWorkspace(frame: frame)
        workspace.ordinal = workspaces.count + 1
        adopt(workspace)
        return workspace
    }

    /// Registers a workspace with the app. The app creates them through
    /// `makeWorkspace`; a test can build one and adopt it.
    func adopt(_ workspace: DocumentWorkspace) {
        workspaces.append(workspace)
        workspace.onDocumentsChanged = { [weak self] in
            OpenDocumentsModel.shared.refresh()
            guard let self, !self.isRestoringSession else { return }
            // Document lists and active-document order are cheap to snapshot
            // and are exactly what a crash recovery must not lose; geometry
            // stays on the debounced path.
            self.saveSession()
        }
        workspace.onGeometryChanged = { [weak self] in
            self?.scheduleSessionSave()
        }
        workspace.onEmpty = { [weak workspace] in
            // The last document left: the window has nothing to show.
            workspace?.window?.close()
        }
        workspace.onClose = { [weak self, weak workspace] in
            guard let self, let workspace else { return }
            self.workspaces.removeAll { $0 === workspace }
            OpenDocumentsModel.shared.refresh()
            guard !self.isReplacingSession else { return }
            self.scheduleSessionSave()
            guard self.workspaces.isEmpty else { return }
            switch Preferences.shared.values.lastDocumentCloseBehavior {
            case .showStartWindow: self.showStartWindow()
            case .quit: NSApp.terminate(nil)
            case .doNothing: break
            }
        }
    }

    /// Installs app callbacks on a document controller. Internal so tests
    /// registering offscreen fixtures through their own provider can apply the
    /// same wiring the app applies to workspace documents.
    func wire(_ controller: DocumentWindowController) {
        controller.focusOpenDocument = { [weak self] url in
            self?.focusOpenDocument(at: url)
        }
        controller.onDocumentOpen = { [weak self, weak controller] in
            guard let url = controller?.markdownDocument.url else { return }
            self?.starPrompt.recordOpen(origin: WelcomeDocument.isTour(url) ? .tour : .user)
        }
        controller.onRecoveredChanges = { [weak self] url in
            self?.warn(
                L10n.tr("Recovered unsaved changes"),
                L10n.tr("%@ had unsaved edits when Downright closed. They have been restored to the editor without changing the file on disk. Review them and save to keep them.", url.lastPathComponent)
            )
        }
        // A controller opened directly by `open` runs its open before `wire`.
        controller.reportRecoveredChangesIfNeeded()
    }

    private func presentOpenFailure(_ error: Error, url: URL) {
        let alert = NSAlert()
        alert.messageText = L10n.tr("Couldn't open %@", url.lastPathComponent)
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }

    /// `hosting` opens into a named workspace. The empty surface needs it: while
    /// the panel is up it is the key window, so "the active workspace" no longer
    /// resolves to the window the reader started from.
    func showOpenPanel(hosting workspace: DocumentWorkspace? = nil) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = DocumentTypes.contentTypes
        panel.message = L10n.tr("Open a Markdown document")
        guard panel.runModal() == .OK else {
            startWindow?.window?.makeKeyAndOrderFront(nil)
            return
        }
        for url in panel.urls {
            open(url, disposition: .tab, tabbingWith: workspace?.window)
        }
    }

    private func showStartWindow() {
        let recents = DocumentStateStore.shared.recents(limit: StartWindowController.recentDisplayLimit)
        if let startWindow {
            startWindow.reloadRecents(recents)
            startWindow.window?.alphaValue = 1
            startWindow.showWindow(nil)
            startWindow.window?.makeKeyAndOrderFront(nil)
            return
        }
        let controller = StartWindowController(recents: recents, guide: guideOffer(recents: recents))
        controller.onOpen = { [weak self] url in self?.open(url) }
        controller.onOpenPanel = { [weak self] in self?.showOpenPanel() }
        controller.onNew = { [weak self] in self?.newDocument() }
        controller.onOpenGuide = { [weak self] in self?.openWelcomeDocument() }
        controller.onClearRecents = { [weak self] in self?.clearRecentDocuments(nil) }
        controller.onRemoveRecent = { [weak self] path in self?.removeRecentDocument(path) }
        startWindow = controller
        controller.showWindow(nil)
    }

    /// The launch after which the start window stops offering the tour.
    ///
    /// A "Take the Tour" button that never leaves is a standing admission that
    /// the app needs explaining, and it costs a slot on the one screen where
    /// the user is trying to get to their work.  Three launches is enough to
    /// have noticed it and declined; after that it lives in Help, where an app
    /// keeps the things you go looking for.
    static let tourRetirementLaunch = 3

    /// Taken once retires it immediately; three launches retires it regardless.
    static func shouldOfferTour(hasTakenTour: Bool, launchCount: Int) -> Bool {
        !hasTakenTour && launchCount <= tourRetirementLaunch
    }

    /// A first launch — no settings file and nothing opened before — is the one
    /// moment the tour is more useful than the open panel, so it leads there.
    /// Then it steps back to a quiet third action, then it goes away.
    private func guideOffer(recents: [RecentDocument]) -> StartGuideOffer {
        guard WelcomeDocument.isAvailable else { return .unavailable }
        let values = Preferences.shared.values
        guard Self.shouldOfferTour(
            hasTakenTour: values.hasTakenTour, launchCount: values.launchCount
        ) else { return .unavailable }
        return Preferences.shared.isFirstRun && recents.isEmpty ? .primary : .secondary
    }

    /// Help → Take the Tour.  The same document the start window offers, minus
    /// the deadline: this one is always available.
    @objc func takeTour(_ sender: Any?) {
        openWelcomeDocument()
    }

    func openWelcomeDocument() {
        // Recorded on the way in, not on completion: there is no "finished the
        // tour" event, and having opened it once is the signal that matters.
        Preferences.shared.update { $0.hasTakenTour = true }
        do {
            open(try WelcomeDocument.materialize(), mode: .live, origin: .tour)
        } catch {
            warn(
                L10n.tr("Couldn't open the tour"),
                L10n.tr("The welcome document couldn't be prepared. %@", error.localizedDescription)
            )
            startWindow?.window?.makeKeyAndOrderFront(nil)
            flushWarnings()
        }
    }

    // MARK: - System integration (§10)

    /// Shows the first-run setup panel, once.
    ///
    /// Skipped entirely when every step is already done — someone who installed
    /// with `Scripts/install.sh` has a registered app, a default handler, and
    /// `down` on their PATH, and interrupting them to say so would be the
    /// panel's only contribution.
    /// Returns whether the panel was put on screen.
    @discardableResult
    private func presentSetupIfNeeded() -> Bool {
        guard !Preferences.shared.values.hasAnsweredSetup else {
            refreshSystemRegistrationIfMoved()
            return false
        }
        guard let controller = SetupWindowController.makeIfNeeded() else {
            Preferences.shared.update { $0.hasAnsweredSetup = true }
            refreshSystemRegistrationIfMoved()
            return false
        }
        setupWindow = controller
        controller.onFinish = { [weak self] in
            self?.setupWindow = nil
            self?.noteSystemRegistration()
        }
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        return true
    }

    /// LaunchServices and `pluginkit` both record an absolute path, so moving
    /// or renaming the app leaves them pointing at nothing.  The symptom is
    /// Quick Look quietly dropping back to plain text weeks after a setup that
    /// did work, which is close to undiagnosable from the user's side.
    ///
    /// Gated on the path actually having changed: an ordinary launch should not
    /// be paying for four subprocesses.
    private func refreshSystemRegistrationIfMoved() {
        let current = Bundle.main.bundleURL.path
        guard Preferences.shared.values.lastRegisteredBundlePath != current,
              SystemIntegration.quickLookExtensionsAreBundled,
              SystemIntegration.isPermanentlyInstalled
        else { return }
        // No cache reset here — that discards every thumbnail on the system and
        // is only worth it the once, when the icons first appear.
        SystemIntegration.registerWithSystem(resetThumbnailCache: false) { _ in }
        noteSystemRegistration()
    }

    private func noteSystemRegistration() {
        let path = Bundle.main.bundleURL.path
        Preferences.shared.update { $0.lastRegisteredBundlePath = path }
    }

    /// Fades the start window out in parallel with the document content fade-up.
    private func dismissStartWindow() {
        guard let controller = startWindow else { return }
        startWindow = nil
        let animated = !AppTheme.styleSheet().reduceMotion
        controller.dismiss(animated: animated)
    }

    // MARK: - Session restore (§9.3)

    private func installTerminationSignalHandler() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { exit(0) }
            AppLog.write(
                .info,
                "app",
                "terminate signal=SIGTERM workspaces=\(self.workspaces.count)"
                    + " documents=\(self.documentControllers.count)"
            )
            self.saveSession()
            for controller in self.documentControllers { _ = controller.documentWillClose() }
            self.markRunEndedCleanly()
            exit(0)
        }
        source.resume()
        terminationSignalSource = source
    }

    /// Marks this run active and reports whether the previous run left the
    /// marker behind (a crash or SIGKILL). Internal so tests can simulate the
    /// transition without launching the whole application.
    @discardableResult
    func markRunStarted() -> Bool {
        let file = AppPaths.activeRunMarkerFile
        let previousRunCrashed = FileManager.default.fileExists(atPath: file.path)
        AppPaths.ensure(AppPaths.supportDirectory)
        try? Data().write(to: file, options: .atomic)
        launchedAfterCrash = previousRunCrashed
        return previousRunCrashed
    }

    /// Clears the active-run marker after session save and document close on a
    /// clean termination (normal quit or SIGTERM). A crash never reaches this,
    /// so its marker survives for crash recovery on the next launch.
    func markRunEndedCleanly() {
        try? FileManager.default.removeItem(at: AppPaths.activeRunMarkerFile)
    }

    /// The current live workspaces in session snapshot form. Shared by the
    /// automatic session and named YAML session saving.
    func sessionWorkspacesSnapshot() -> [SessionWorkspace] {
        // Windows joined into one native tab group get one group number, so the
        // way the reader arranged two workspaces survives the relaunch.
        var tabGroups: [ObjectIdentifier: Int] = [:]
        func tabGroup(for window: NSWindow) -> Int? {
            guard let members = window.tabbedWindows, members.count > 1 else { return nil }
            let key = ObjectIdentifier(members[0])
            if let existing = tabGroups[key] { return existing }
            let next = tabGroups.count
            tabGroups[key] = next
            return next
        }
        return workspaces.compactMap { workspace -> SessionWorkspace? in
            guard let window = workspace.window, !workspace.isClosing else { return nil }
            // A document that was never saved to disk has no path to restore.
            let documents = workspace.documents.compactMap { document -> SessionDocument? in
                guard let url = document.documentURL else { return nil }
                return SessionDocument(
                    path: url.path, mode: document.mode.rawValue, openOrder: document.openOrder
                )
            }
            // An empty workspace is a real state: New Window leaves one, and
            // quitting with it open must reopen it.
            let activePath = workspace.active?.documentURL?.path
            return SessionWorkspace(
                frame: NSStringFromRect(window.frame),
                fullScreen: window.styleMask.contains(.fullScreen),
                activeIndex: documents.firstIndex { $0.path == activePath },
                documents: documents,
                tabGroup: tabGroup(for: window)
            )
        }
    }

    /// Internal rather than private so a test can prove what a quit writes.
    func saveSession() {
        let start = ContinuousClock.now
        let snapshot = sessionWorkspacesSnapshot()
        defer {
            AppLog.timing(
                "session",
                "save workspaces=\(snapshot.count)"
                    + " documents=\(snapshot.reduce(0) { $0 + $1.documents.count })",
                start.duration(to: .now)
            )
        }
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: AppPaths.sessionFile, options: .atomic)
    }

    // MARK: - Named YAML sessions (Docs/NAMED-SESSIONS.md)

    /// Writes the current live workspaces to a named YAML session.
    func saveNamedSession(to url: URL, name: String? = nil) throws {
        let snapshot = sessionWorkspacesSnapshot()
        guard !snapshot.isEmpty else {
            throw NamedSessionError(message: L10n.tr("There are no open windows to save."))
        }
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let sessionName = trimmedName?.isEmpty == false
            ? trimmedName!
            : url.deletingPathExtension().lastPathComponent
        let named = NamedSession(
            name: sessionName,
            savedAt: Date(),
            workspaces: snapshot.map { workspace in
                NamedSessionWorkspace(
                    frame: workspace.frame,
                    fullScreen: workspace.fullScreen ?? false,
                    activeIndex: workspace.activeIndex,
                    tabGroup: workspace.tabGroup,
                    documents: workspace.documents.map {
                        NamedSessionDocument(path: $0.path, mode: $0.mode)
                    }
                )
            }
        )
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try named.write(to: url)
        AppLog.write(
            .info, "session",
            "named save workspaces=\(named.workspaces.count) path=\(url.path)"
        )
    }

    /// Loads a named YAML session, replacing the live workspaces after any
    /// dirty documents are confirmed. Returns false when the reader cancels.
    @discardableResult
    func loadNamedSession(from url: URL) throws -> Bool {
        let named = try NamedSession.read(from: url)
        guard confirmReplacingLiveSession() else { return false }
        let restored = named.workspaces.map { workspace in
            SessionWorkspace(
                frame: workspace.frame,
                fullScreen: workspace.fullScreen,
                activeIndex: workspace.activeIndex,
                documents: workspace.documents.map {
                    SessionDocument(path: $0.path, mode: $0.mode)
                },
                tabGroup: workspace.tabGroup
            )
        }
        isReplacingSession = true
        defer { isReplacingSession = false }
        for workspace in workspaces { workspace.closeImmediately() }
        let didRestore = restore(restored)
        AppLog.write(
            .info, "session",
            "named load workspaces=\(restored.count) restored=\(didRestore) path=\(url.path)"
        )
        return didRestore
    }

    /// Merges a named YAML session's documents into the active live workspace
    /// without replacing or closing anything. Existing open documents are left
    /// alone and duplicate paths are skipped; missing files are reported once.
    /// Returns the number of documents added.
    @discardableResult
    func mergeNamedSession(from url: URL) throws -> Int {
        let named = try NamedSession.read(from: url)
        let documents = named.workspaces.flatMap(\.documents)
        guard !documents.isEmpty else {
            AppLog.write(.info, "session", "named merge empty path=\(url.path)")
            return 0
        }
        let wasRestoring = isRestoringSession
        isRestoringSession = true
        defer { isRestoringSession = wasRestoring }
        var knownURLs = documentControllers.compactMap(\.documentURL)
        var targetWorkspace: DocumentWorkspace? = activeWorkspace
        var createdWorkspace = false
        var added: [DocumentWindowController] = []
        var missing: [String] = []
        for document in documents {
            let fileURL = URL(fileURLWithPath: document.path)
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                missing.append(fileURL.lastPathComponent)
                continue
            }
            if knownURLs.contains(where: { FileIdentity.sameFile($0, fileURL) }) {
                continue
            }
            knownURLs.append(fileURL)
            if targetWorkspace == nil {
                let firstFrame = named.workspaces.first.flatMap {
                    AppDelegate.reachableFrame(NSRectFromString($0.frame))
                } ?? NSRect(x: 0, y: 0, width: 1020, height: 780)
                targetWorkspace = makeWorkspace(frame: firstFrame)
                createdWorkspace = true
            }
            guard let workspace = targetWorkspace else { continue }
            let controller = DocumentWindowController(
                workspace: workspace,
                url: fileURL,
                mode: RenderMode(rawValue: document.mode) ?? .live
            )
            wire(controller)
            workspace.add(controller, activate: false)
            added.append(controller)
        }
        if createdWorkspace, let workspace = targetWorkspace, let first = added.first {
            workspace.activate(first, recordView: false)
            workspace.showWindow(nil)
            workspace.window?.makeKeyAndOrderFront(nil)
            if let window = workspace.window { WindowTrace.shown(window) }
        }
        if !added.isEmpty { saveSession() }
        reportSkippedMergeFiles(missing)
        AppLog.write(
            .info, "session",
            "named merge added=\(added.count) missing=\(missing.count) path=\(url.path)"
        )
        return added.count
    }

    private func confirmReplacingLiveSession() -> Bool {
        for controller in documentControllers where controller.markdownDocument.isDirty {
            controller.workspace?.activate(controller)
            controller.workspace?.window?.makeKeyAndOrderFront(nil)
            guard controller.confirmPendingChangesBeforeClose(markDiscardForWindowClose: true) else {
                return false
            }
        }
        return true
    }

    private func presentSaveSessionPanel() {
        let panel = NSSavePanel()
        if let yaml = UTType(filenameExtension: "yaml") {
            panel.allowedContentTypes = [yaml]
        }
        panel.directoryURL = AppPaths.ensure(AppPaths.sessionsDirectory)
        panel.nameFieldStringValue = "Session.yaml"
        panel.message = L10n.tr("Save the current windows as a named session")
        panel.prompt = L10n.tr("Save Session")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try saveNamedSession(to: url, name: url.deletingPathExtension().lastPathComponent)
        } catch {
            warn(L10n.tr("Couldn't save session"), error.localizedDescription)
        }
    }

    private func presentLoadSessionPanel() {
        let panel = NSOpenPanel()
        if let yaml = UTType(filenameExtension: "yaml") {
            panel.allowedContentTypes = [yaml]
        }
        panel.directoryURL = AppPaths.ensure(AppPaths.sessionsDirectory)
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = L10n.tr("Choose a named session to load")
        panel.prompt = L10n.tr("Load Session")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            _ = try loadNamedSession(from: url)
        } catch {
            warn(L10n.tr("Couldn't load session"), error.localizedDescription)
        }
    }

    private func presentMergeSessionPanel() {
        let panel = NSOpenPanel()
        if let yaml = UTType(filenameExtension: "yaml") {
            panel.allowedContentTypes = [yaml]
        }
        panel.directoryURL = AppPaths.ensure(AppPaths.sessionsDirectory)
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = L10n.tr("Choose a named session to merge")
        panel.prompt = L10n.tr("Merge Session")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            _ = try mergeNamedSession(from: url)
        } catch {
            warn(L10n.tr("Couldn't merge session"), error.localizedDescription)
        }
    }

    private func handleCommandLineSession(_ request: CommandLineSessionRequest) {
        switch request.action {
        case .save:
            let name = request.name ?? "Session"
            let url = request.file ?? NamedSession.defaultFileURL(forName: name)
            do {
                try saveNamedSession(to: url, name: name)
            } catch {
                warn(L10n.tr("Couldn't save session"), error.localizedDescription)
            }
        case .load:
            guard let url = request.file else { return }
            do {
                _ = try loadNamedSession(from: url)
            } catch {
                warn(L10n.tr("Couldn't load session"), error.localizedDescription)
            }
        case .merge:
            guard let url = request.file else { return }
            do {
                _ = try mergeNamedSession(from: url)
            } catch {
                warn(L10n.tr("Couldn't merge session"), error.localizedDescription)
            }
        }
    }

    private func drainPendingSessionRequests() {
        guard !pendingSessionRequests.isEmpty else { return }
        let requests = pendingSessionRequests
        pendingSessionRequests.removeAll()
        for request in requests { handleCommandLineSession(request) }
    }

    /// Every document reopens with its mode, zoom level, scroll position, fold
    /// state, and sidebar state (§9.3) — the per-document parts come back from
    /// `DocumentStateStore`, so only the window geometry and the document list
    /// live in the session.
    private var sessionSaveWorkItem: DispatchWorkItem?
    /// Retained for the lifetime of the app. A signal termination (killall,
    /// an update helper, a supervisor) bypasses applicationWillTerminate, so
    /// the session would not be written; save it before exiting.
    private var terminationSignalSource: DispatchSourceSignal?

    private func scheduleSessionSave() {
        sessionSaveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.sessionSaveWorkItem = nil
            self?.saveSession()
        }
        sessionSaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    @discardableResult
    func restoreSession() -> Bool {
        guard let data = try? Data(contentsOf: AppPaths.sessionFile) else {
            AppLog.write(.debug, "session", "restore skipped no-session")
            return false
        }
        if let saved = try? JSONDecoder().decode([SessionWorkspace].self, from: data),
           !saved.isEmpty {
            return restore(saved)
        }
        if let legacy = try? JSONDecoder().decode([LegacySessionWindow].self, from: data),
           !legacy.isEmpty {
            return restore(legacy: legacy)
        }
        AppLog.write(.debug, "session", "restore skipped unreadable")
        return false
    }

    private func restore(_ saved: [SessionWorkspace]) -> Bool {
        let start = ContinuousClock.now
        let wasRestoring = isRestoringSession
        isRestoringSession = true
        var restored = 0
        var restoredWorkspaces = 0
        var restoredOrder: [DocumentWorkspace] = []
        var missing: [String] = []
        defer {
            isRestoringSession = wasRestoring
            // Keep a good session file intact while the restore is in flight;
            // after it lands, persist only what actually came back.
            if restoredWorkspaces > 0 { saveSession() }
            AppLog.timing(
                "session",
                "restore workspaces=\(saved.count)/\(restoredWorkspaces) documents=\(restored)"
                    + " missing=\(missing.count) large=\(restored >= Self.largeSessionDocumentCount)",
                start.duration(to: .now)
            )
        }

        for entry in saved {
            let frame = AppDelegate.reachableFrame(NSRectFromString(entry.frame))
                ?? NSRect(x: 0, y: 0, width: 1020, height: 780)
            let workspace = makeWorkspace(frame: frame)
            var selected: DocumentWindowController?
            for (index, document) in entry.documents.enumerated() {
                let url = URL(fileURLWithPath: document.path)
                guard FileManager.default.fileExists(atPath: url.path) else {
                    missing.append(url.lastPathComponent)
                    continue
                }
                // Restored documents are registered, not built: only the one
                // that gets activated costs a TextKit surface and its chrome.
                let controller = DocumentWindowController(
                    workspace: workspace,
                    url: url,
                    mode: RenderMode(rawValue: document.mode) ?? .live
                )
                controller.openOrder = document.openOrder ?? index + 1
                wire(controller)
                workspace.add(controller, activate: false)
                if entry.activeIndex == index { selected = controller }
                restored += 1
            }
            restoredWorkspaces += 1
            restoredOrder.append(workspace)
            if let first = workspace.documents.first {
                workspace.activate(selected ?? first, recordView: false)
            } else {
                // A workspace saved with no documents reopens as one.
                workspace.showEmptySurface()
            }
            workspace.showWindow(nil)
            workspace.window?.makeKeyAndOrderFront(nil)
            if let window = workspace.window { WindowTrace.shown(window) }
            if entry.fullScreen == true, let window = workspace.window {
                DispatchQueue.main.async { window.toggleFullScreen(nil) }
            }
        }
        // Rejoin the tab groups the reader had arranged.
        var groups: [Int: [DocumentWorkspace]] = [:]
        for (index, entry) in saved.enumerated() {
            guard let group = entry.tabGroup, restoredOrder.indices.contains(index) else { continue }
            groups[group, default: []].append(restoredOrder[index])
        }
        for members in groups.values where members.count > 1 {
            guard let anchor = members[0].window else { continue }
            for member in members.dropFirst() {
                guard let window = member.window else { continue }
                anchor.addTabbedWindow(window, ordered: .above)
            }
        }
        reportSkippedSessionFiles(missing)
        // An empty workspace alone is still a session worth restoring.
        return restoredWorkspaces > 0
    }

    /// A session written before documents lived inside one window: each former
    /// tab group becomes the document list of one workspace.
    private func restore(legacy: [LegacySessionWindow]) -> Bool {
        restore(SessionWorkspace.migrated(from: legacy))
    }

    /// A saved frame, moved onto an attached screen when the screen it was
    /// recorded on has gone away.
    ///
    /// Restoring a session captured with an external display otherwise puts
    /// every window somewhere nobody can reach, and because Downright quits
    /// with its last window there is no obvious way back.  Returns nil for a
    /// frame that carries no usable size, so the window keeps its own.
    static func reachableFrame(_ frame: NSRect) -> NSRect? {
        guard frame.width >= 1, frame.height >= 1 else { return nil }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return frame }
        let target = (NSScreen.main ?? screens[0]).visibleFrame
        // A window wider or taller than the screen cannot be resized back by
        // hand once its edges are off every display, so the size comes back
        // within the screen even when its title bar is reachable. The top edge
        // stays put: that is the edge the title bar hangs from.
        let size = NSSize(
            width: min(frame.width, target.width),
            height: min(frame.height, target.height)
        )
        var result = NSRect(
            x: frame.minX,
            y: frame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        let titleBar = NSRect(x: result.minX, y: result.maxY - 24, width: result.width, height: 24)
        if !screens.contains(where: { $0.visibleFrame.intersects(titleBar) }) {
            result.origin = NSPoint(
                x: target.midX - size.width / 2,
                y: target.midY - size.height / 2
            )
        }
        return result
    }

    // MARK: - Menu actions

    @objc func openRecentDocument(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        open(URL(fileURLWithPath: path))
    }

    @objc func clearRecentDocuments(_ sender: Any?) {
        DocumentStateStore.shared.clearRecents()
        startWindow?.reloadRecents([])
    }

    /// Forgetting one file re-reads the list rather than removing a row in
    /// place: the store also drops entries whose file is gone, so the panel
    /// after the write is the only list that is actually true.
    private func removeRecentDocument(_ path: String) {
        DocumentStateStore.shared.removeRecent(path: path)
        startWindow?.reloadRecents(
            DocumentStateStore.shared.recents(limit: StartWindowController.recentDisplayLimit)
        )
    }

    /// View → Tab Placement. The value is the one setting the sidebar, the
    /// strip and the native tab bar all derive from.
    @objc func selectTabPlacement(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let placement = TabPlacement(rawValue: raw) else { return }
        Preferences.shared.update { $0.tabPlacement = placement }
    }

    @objc func selectLightTheme(_ sender: NSMenuItem) {
        selectTheme(sender, for: .light)
    }

    @objc func selectDarkTheme(_ sender: NSMenuItem) {
        selectTheme(sender, for: .dark)
    }

    private func selectTheme(_ sender: NSMenuItem, for slot: ThemePreferenceSlot) {
        guard let name = sender.representedObject as? String else { return }
        Preferences.shared.update { $0.selectTheme(named: name, for: slot) }
    }

    @objc func toggleFollowSystemAppearance(_ sender: Any?) {
        Preferences.shared.update { $0.followsSystemAppearance.toggle() }
    }

    @objc func importTheme(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = L10n.tr("Choose a VS Code or Shiki theme")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let theme = try ThemeStore.shared.importVSCodeTheme(at: url)
            Preferences.shared.update { values in
                switch theme.appearance {
                case .light:
                    values.selectTheme(named: theme.name, for: .light)
                case .dark:
                    values.selectTheme(named: theme.name, for: .dark)
                case .auto:
                    values.selectTheme(named: theme.name, for: .light)
                    values.selectTheme(named: theme.name, for: .dark)
                }
            }
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = L10n.tr("Couldn't import that theme")
            alert.runModal()
        }
    }

    @objc func revealThemesFolder(_ sender: Any?) {
        let directory = ThemeStore.userThemeDirectories.first ?? AppPaths.themesDirectory
        AppPaths.ensure(directory)
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: directory.path)
    }

    @objc func openProjectPage(_ sender: Any?) {
        starPrompt.retire()
        guard let url = URL(string: "https://github.com/ezzy1630/Downright") else { return }
        NSWorkspace.shared.open(url)
    }

    /// The Help menu's crash action: the newest report, or a plain explanation
    /// when macOS has none.
    @objc func showCrashReport(_ sender: Any?) {
        guard let report = CrashReportStore.shared.reports(limit: 1).first else {
            let alert = NSAlert()
            alert.messageText = L10n.tr("No Crash Reports")
            alert.informativeText = L10n.tr("Downright has no crash reports in ~/Library/Logs/DiagnosticReports.")
            alert.runModal()
            return
        }
        CrashReportPresenter.present(report)
    }

    /// Offers the newest unacknowledged report once, after launch has settled.
    /// The source-test host never runs it: tests have no crash to report and
    /// must not put a modal in front of the suite.
    private func offerCrashReportIfNeeded() {
        guard ProcessInfo.processInfo.environment["DOWNRIGHT_TEST_HOST"] != "1",
              let report = CrashReportStore.shared.unacknowledgedReport()
        else { return }
        DispatchQueue.main.async {
            CrashReportPresenter.present(report)
        }
    }

    @objc func showAboutPanel(_ sender: Any?) {
        AboutPanel.show()
    }

    @objc func showPreferences(_ sender: Any?) {
        showPreferences(selecting: nil)
    }

    /// Opens Settings, optionally on a named pane.  "Keyboard Shortcuts…" has
    /// to land on Keys, not on whichever pane was open last.
    func showPreferences(selecting pane: SettingsPane?) {
        let controller = preferencesWindow as? PreferencesWindowController ?? PreferencesWindowController()
        preferencesWindow = controller
        if let pane { controller.select(pane) }
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// The one place that decides which theme is current.  Reading it back from
    /// preferences on every change — rather than only while the theme pair
    /// follows the system — is what makes the Appearance popups take effect
    /// without a relaunch.
    func applySelectedTheme() {
        let values = Preferences.shared.values
        let appearance: NSAppearance
        switch values.appearanceMode {
        case .system:
            appearance = Self.macOSAppearance
        case .light:
            appearance = NSAppearance(named: .aqua) ?? Self.macOSAppearance
        case .dark:
            appearance = NSAppearance(named: .darkAqua) ?? Self.macOSAppearance
        }
        ThemeStore.shared.select(named: Preferences.shared.themeName(for: appearance))
    }

    /// The actual macOS preference, independent of any appearance an existing
    /// app window inherited before Follow System was enabled.
    private static var macOSAppearance: NSAppearance {
        let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        return NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSApp.effectiveAppearance
    }

    @objc private func systemAppearanceDidChange(_ notification: Notification) {
        guard Preferences.shared.values.followsSystemAppearance else { return }
        NSApp.appearance = nil
        applySelectedTheme()
    }

    @objc private func preferencesDidChange() {
        applySelectedTheme()
        let currentLanguage = Preferences.shared.values.language
        if currentLanguage != lastAppliedLanguage {
            lastAppliedLanguage = currentLanguage
            NSApp.mainMenu = MainMenu.build()
            if let existing = startWindow {
                let wasVisible = existing.window?.isVisible == true
                existing.close()
                startWindow = nil
                if wasVisible {
                    showStartWindow()
                }
            }
            if let existing = preferencesWindow as? PreferencesWindowController {
                let wasVisible = existing.window?.isVisible == true
                let frame = existing.window?.frame
                let pane = existing.selectedPane
                if !wasVisible {
                    existing.close()
                    preferencesWindow = nil
                } else {
                    // Defer past the popup action currently tracking on the window.
                    DispatchQueue.main.async { [weak self, weak existing] in
                        guard let self, let existing, self.preferencesWindow === existing else { return }
                        existing.close()
                        self.preferencesWindow = nil
                        let rebuilt = PreferencesWindowController()
                        self.preferencesWindow = rebuilt
                        if let pane { rebuilt.select(pane) }
                        if let frame { rebuilt.window?.setFrame(frame, display: false) }
                        rebuilt.showWindow(nil)
                        rebuilt.window?.makeKeyAndOrderFront(nil)
                    }
                }
            }
            if let existing = preferencesWindow as? PreferencesWindowController {
                let wasVisible = existing.window?.isVisible == true
                let frame = existing.window?.frame
                let pane = existing.selectedPane
                if !wasVisible {
                    existing.close()
                    preferencesWindow = nil
                } else {
                    // Defer past the popup action currently tracking on the window.
                    DispatchQueue.main.async { [weak self, weak existing] in
                        guard let self, let existing, self.preferencesWindow === existing else { return }
                        existing.close()
                        self.preferencesWindow = nil
                        let rebuilt = PreferencesWindowController()
                        self.preferencesWindow = rebuilt
                        if let pane { rebuilt.select(pane) }
                        if let frame { rebuilt.window?.setFrame(frame, display: false) }
                        rebuilt.showWindow(nil)
                        rebuilt.window?.makeKeyAndOrderFront(nil)
                    }
                }
            }
        } else if let menu = NSApp.mainMenu {
            MainMenu.refreshKeyEquivalents(in: menu)
        }
    }

    // MARK: - Command routing

    /// Commands with no document — everything else is handled by the window
    /// controller further down the responder chain.
    func handleApplicationCommand(_ command: Command) -> Bool {
        switch command {
        case .newDocument:
            if let controller = activeWorkspace?.active,
               controller.handleNewDocumentCommand() {
                return true
            }
            newDocument()
            return true
        case .newWindow:
            _ = newWorkspace()
            return true
        case .open: showOpenPanel(); return true
        case .saveSession:
            presentSaveSessionPanel()
            return true
        case .loadSession:
            presentLoadSessionPanel()
            return true
        case .mergeSession:
            presentMergeSessionPanel()
            return true
        // No document to close, so ⌘W means the window in front — the start
        // window included, which otherwise ignored the key entirely.
        case .close:
            // Cmd-W closes the document, not the window: the workspace and the
            // other documents stay where they are.
            if let workspace = activeWorkspace, let document = workspace.active {
                _ = workspace.closeDocument(document)
            }
            return true
        case .preferences: showPreferences(selecting: nil); return true
        case .showKeybindings: showPreferences(selecting: .keys); return true
        case .reloadTheme: ThemeStore.shared.reloadUserThemes(); return true
        case .compareFiles: showComparePanel(); return true
        // The palette has no menu validation in front of it, so it honours the
        // same precondition the menu item does.
        case .checkForUpdates:
            guard UpdateCoordinator.shared.canCheckForUpdates else { return true }
            UpdateCoordinator.shared.checkForUpdates()
            return true
        case .toggleLightDark:
            toggleLightDarkTheme()
            return true
        case .taskPanel:
            guard let controller = activeWorkspace?.active else { return false }
            controller.toggleTaskPanel()
            return true
        case .goToLine:
            return false  // handled by the document window controller
        default: return false
        }
    }

    func newDocument() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = DocumentTypes.contentTypes
        panel.nameFieldStringValue = "Untitled.md"
        panel.message = L10n.tr("Create a Markdown document")
        panel.prompt = L10n.tr("Create")
        // Cancel leaves the start window key and unchanged — do not dismiss it.
        guard panel.runModal() == .OK, let url = panel.url else {
            startWindow?.window?.makeKeyAndOrderFront(nil)
            return
        }
        do {
            let name = url.deletingPathExtension().lastPathComponent
            try Data("# \(name)\n\n".utf8)
                .write(to: url, options: .atomic)
        } catch {
            presentWriteFailure(error, url: url)
            startWindow?.window?.makeKeyAndOrderFront(nil)
            return
        }
        open(url, mode: .live)
    }

    private func presentWriteFailure(_ error: Error, url: URL) {
        let alert = NSAlert()
        alert.messageText = L10n.tr("Couldn't create %@", url.lastPathComponent)
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }

    /// Toggles between the currently selected light and dark themes without
    /// opening Settings.  When following system appearance, it picks the
    /// opposite half of the pair and stops following.
    private func toggleLightDarkTheme() {
        let mode = Preferences.shared.values.appearanceMode
        let isDark: Bool
        switch mode {
        case .dark:
            isDark = true
        case .light:
            isDark = false
        case .system:
            let appearance = Self.macOSAppearance
            isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        Preferences.shared.update { values in
            values.appearanceMode = isDark ? .light : .dark
        }
        // applySelectedTheme picks up the change from the notification.
    }

    // MARK: - Dock menu

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu(title: "Downright")
        let recents = DocumentStateStore.shared.recents(limit: 8)
        if recents.isEmpty {
            let none = NSMenuItem(title: L10n.tr("No recent files"), action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        } else {
            for recent in recents.prefix(8) {
                let item = NSMenuItem(
                    title: recent.displayName,
                    action: #selector(openRecentDocument(_:)),
                    keyEquivalent: ""
                )
                item.representedObject = recent.path
                item.target = self
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        let newItem = NSMenuItem(
            title: L10n.tr("New Document"),
            action: #selector(performDownrightCommand(_:)),
            keyEquivalent: "n"
        )
        newItem.keyEquivalentModifierMask = .command
        newItem.target = self
        newItem.representedObject = Command.newDocument.rawValue
        menu.addItem(newItem)
        return menu
    }

    // MARK: - Warnings

    /// Something the user needs to know that must never stop them reading.
    private struct Warning {
        var title: String
        var message: String
    }

    private var pendingWarnings: [Warning] = []
    private var isPresentingWarning = false

    /// Queues a warning.  Sheets are window-modal, so they inform without
    /// blocking; a fault raised before any window exists waits for one rather
    /// than seizing the app during launch.
    private func warn(_ title: String, _ message: String) {
        warningsRaised += 1
        lastWarningRaised = (title, message)
        pendingWarnings.append(Warning(title: title, message: message))
        flushWarnings()
    }

    private func flushWarnings() {
        guard !isPresentingWarning, !pendingWarnings.isEmpty else { return }
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible) else { return }
        let warning = pendingWarnings.removeFirst()
        isPresentingWarning = true
        let alert = NSAlert()
        alert.messageText = warning.title
        alert.informativeText = warning.message
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.tr("OK"))
        alert.beginSheetModal(for: window) { [weak self] _ in
            guard let self else { return }
            self.isPresentingWarning = false
            self.flushWarnings()
        }
    }

    private func reportSettingsWriteFailure(_ error: Error) {
        warn(
            L10n.tr("Downright can't save your settings"),
            L10n.tr("Your changes are in effect for now, but they won't survive a restart until Downright can write to its settings file. %@", error.localizedDescription)
        )
    }

    private func reportKeybindingsLoadFailure(_ error: Error) {
        warn(
            L10n.tr("Your keyboard shortcuts file couldn't be read"),
            L10n.tr("Downright is using its default shortcuts. Your file at %@ was left untouched so you can repair it; recording a shortcut in Settings replaces it. %@", AppPaths.keybindingsFile.path, error.localizedDescription)
        )
    }

    private func reportSettingsRecovery(backup: URL?) {
        let whereItWent = backup.map { L10n.tr("The old file is kept as %@.", $0.lastPathComponent) }
            ?? L10n.tr("The old file couldn't be kept.")
        warn(
            L10n.tr("Your settings file couldn't be read"),
            L10n.tr("Downright has started from its defaults. %@", whereItWent)
        )
    }

    private func reportUnavailableStorage(_ failures: [AppPaths.PreparationFailure]) {
        guard !failures.isEmpty else { return }
        let lost = failures.map { "• \($0.purpose.featureDescription)" }.joined(separator: "\n")
        warn(
            L10n.tr("Downright can't use its support folder"),
            L10n.tr("Until this is fixed, Downright can't save:\n\n%@\n\n%@", lost, failures[0].error.localizedDescription)
        )
    }

    private func reportSkippedSessionFiles(_ names: [String]) {
        guard !names.isEmpty else { return }
        let list = names.prefix(6).map { "• \($0)" }.joined(separator: "\n")
        let more = names.count > 6 ? L10n.tr("\n• and %lld more", names.count - 6) : ""
        warn(
            names.count == 1
                ? L10n.tr("One file from your last session is gone")
                : L10n.tr("Some files from your last session are gone"),
            L10n.tr("These weren't reopened because they're no longer where they were:\n\n%@%@", list, more)
        )
    }

    private func reportSkippedMergeFiles(_ names: [String]) {
        guard !names.isEmpty else { return }
        let list = names.prefix(6).map { "• \($0)" }.joined(separator: "\n")
        let more = names.count > 6 ? L10n.tr("\n• and %lld more", names.count - 6) : ""
        warn(
            names.count == 1
                ? L10n.tr("One file from the session is missing")
                : L10n.tr("Some files from the session are missing"),
            L10n.tr("These weren't merged because they're no longer where they were:\n\n%@%@", list, more)
        )
    }

    private func showComparePanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = DocumentTypes.contentTypes
        panel.message = L10n.tr("Choose two files to compare")
        guard panel.runModal() == .OK, panel.urls.count == 2 else { return }
        let controller = CompareWindowController(left: panel.urls[0], right: panel.urls[1])
        controller.showWindow(nil)
        comparisonWindows.append(controller)
        // A Compare window is a temporary surface; drop its controller the moment
        // the window closes so repeated comparisons do not accumulate objects
        // (and their notification observers) for the app's lifetime.
        //
        // Target/action rather than a block observer, because the block form
        // cannot express this.  The obvious spelling — capture a `var token` and
        // remove it from inside — silently does nothing: the observation block
        // is `@Sendable`, and a `@Sendable` closure captures a `var` **by
        // value**, so the token is captured while still `nil` and the later
        // assignment is invisible inside.  `removeObserver` was therefore never
        // reached and every comparison left a permanent registration behind —
        // the exact leak the block was written to prevent.  (The compiler says
        // so: "'token' mutated after capture by sendable closure".)
        //
        // The selector form needs no token: the notification carries the window,
        // which is the same value used to register, so the observation can
        // remove itself precisely.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(comparisonWindowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: controller.window
        )
    }

    /// `willClose` is posted on the main thread, so this lands on the actor the
    /// delegate is isolated to and may touch `comparisonWindows` directly —
    /// which the block form could not do either ("main actor-isolated property
    /// 'comparisonWindows' can not be mutated from a Sendable closure").
    @objc private func comparisonWindowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        NotificationCenter.default.removeObserver(
            self, name: NSWindow.willCloseNotification, object: window
        )
        comparisonWindows.removeAll { $0.window === window }
    }

    private var comparisonWindows: [CompareWindowController] = []
}

extension AppDelegate: CommandResponder {
    @objc func performDownrightCommand(_ sender: Any?) {
        guard let item = sender as? NSMenuItem, let command = MainMenu.command(for: item) else { return }
        guard !handleApplicationCommand(command) else { return }
        guard let controller = activeWorkspace?.active else { return }
        _ = controller.perform(command)
    }
}

extension AppDelegate: NSMenuItemValidation {
    /// The app delegate is the last responder to see a command item, so what
    /// it answers is the no-document state: Save and Print… must be disabled
    /// with only the start window up, not enabled and silently inert.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        MainMenu.validate(
            menuItem,
            in: .applicationOnly(canCheckForUpdates: UpdateCoordinator.shared.canCheckForUpdates)
        )
    }
}
