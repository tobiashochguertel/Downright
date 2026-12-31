import AppKit
import MarkdownCore
import MarkdownRender

/// Lets the document keep its normal hit testing while hosting transient
/// controls above it. Only real descendants of the overlay consume clicks.
private final class FloatingOverlayHostView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

typealias SiblingSearchRunner = @Sendable (
    FindQuery,
    [URL],
    @Sendable () -> Bool
) -> [SiblingSearch.Hit]

/// A filesystem pass cannot be interrupted while Foundation is inside one
/// read, but it can stop before parsing that file or opening the next one.
/// The lock is the whole synchronization contract for this cross-queue flag.
final class SiblingSearchCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }

    func cancel() {
        lock.withLock { cancelled = true }
    }
}

/// One window over one document.
///
/// The window owns the document, the text surface, and every transient panel.
/// §11.4 is the layout rule: nothing is resident.  The outline, tasks, siblings,
/// find, and the conflict bar are all summoned and dismissed; what stays on
/// screen is the document, the density gutter, and a breadcrumbView.
@MainActor
final class DocumentWindowController: NSWindowController {
    let markdownDocument = MarkdownDocument()
    /// The workspace that hosts this document, when the app runs normally.
    /// A standalone controller (tests, previews) owns its own window instead.
    weak var workspace: DocumentWorkspace?
    /// The view controller this document installs into its workspace window.
    private(set) var hostedContentViewController: NSViewController?
    /// The toolbar this document installs into its workspace window.
    private(set) var documentToolbar: NSToolbar?

    /// A document restored from a session but not shown yet. It holds its file
    /// and mode and builds nothing until its first activation: fifty restored
    /// documents must not cost fifty TextKit surfaces and fifty SwiftUI graphs.
    private(set) var pendingOpen: (url: URL, mode: RenderMode)?
    // Sibling extensions implement delegate callbacks, so the presentation
    // mode is intentionally internal rather than file-private.
    var mode: RenderMode = .live

    var onClose: (() -> Void)?
    /// Successful in-place navigation only; restoring a failed hop is not usage.
    var onDocumentOpen: (() -> Void)?
    var focusOpenDocument: ((URL) -> DocumentWindowController?)?
    /// Called once when an opened document adopts an unsaved recovery journal.
    var onRecoveredChanges: ((URL) -> Void)?
    private var reportedRecoveredChanges = false

    /// Tells the owner that a dirty buffer journal was restored over disk.
    /// Safe to call before and after the callback is wired: a missing callback
    /// leaves the report pending for AppDelegate's later `wire`.
    func reportRecoveredChangesIfNeeded() {
        guard markdownDocument.recoveredUnsavedChanges,
              !reportedRecoveredChanges,
              let url = markdownDocument.url,
              let onRecoveredChanges
        else { return }
        reportedRecoveredChanges = true
        onRecoveredChanges(url)
    }

    /// Persists reading state after a scroll, selection, zoom, fold or split
    /// change without waiting for a close handler (which SIGKILL bypasses).
    func notePresentationStateChanged() {
        guard !isOpeningDocument else { return }
        markdownDocument.stateDidChange()
    }

    // Text surface.  Internal rather than private because the command and
    // support extensions live in sibling files, and `private` is file-scoped.
    var primaryContainer: MarkdownContainerView!
    var splitContainer: MarkdownContainerView?
    var splitViewContainer: ThemedSplitView?

    // Vertical tabs (structural chrome, outside the text surface)
    var documentArea: NSView!
    var verticalTabsSidebar: VerticalTabsSidebarView!
    var secondarySidebar: SecondarySidebarView!

    /// A narrow window collapses the sidebar to its rail while it is narrow.
    ///
    /// Transient by design: the reader's own "collapsed" setting is not touched,
    /// so widening the window brings the sidebar back to whatever they chose.
    private var sidebarCollapsedForWidth = false
    /// Optional periodic re-scan of project roots while grouping is on.
    private var projectRefreshTimer: Timer?

    /// Where the expanded sidebar stops fitting beside a readable column, and
    /// where it starts fitting again. The gap is hysteresis — a window dragged
    /// to the threshold must not flicker between the two states.
    static let sidebarAutoCollapseWidth: CGFloat = 760
    static let sidebarAutoExpandWidth: CGFloat = 800

    /// Whether the sidebar is collapsed *now*, which is the reader's setting or
    /// the width's doing.
    var effectiveSidebarCollapsed: Bool {
        Preferences.shared.values.verticalTabsCollapsed || sidebarCollapsedForWidth
    }
    var effectiveSecondarySidebarCollapsed: Bool {
        Preferences.shared.values.secondarySidebarCollapsed || sidebarCollapsedForWidth
    }
    var horizontalTabsBar: HorizontalTabsBarView!
    var contentRow: NSStackView!
    var sidebarWidthConstraint: NSLayoutConstraint!
    var secondarySidebarWidthConstraint: NSLayoutConstraint!
    private var sidebarHeightConstraint: NSLayoutConstraint?
    private var secondarySidebarHeightConstraint: NSLayoutConstraint?
    private var horizontalTabsBarHeight: NSLayoutConstraint!
    weak var toolbarLeftSidebarButton: ToolbarActionButton?
    weak var toolbarRightSidebarButton: ToolbarActionButton?
    weak var toolbarAppearanceButton: ToolbarActionButton?
    /// Test seam: the appearance menu normally pops up attached to the header
    /// button; tests can capture it instead of entering a tracking loop.
    var appearanceMenuPresenter: ((NSMenu, NSView) -> Void)?

    /// How a collapsed vertical sidebar is presented. Defaults to fully
    /// hidden; the icon rail remains selectable as another strategy.
    var sidebarCollapseStrategy: any SidebarCollapseStrategy = SidebarCollapseStrategies.hidden {
        didSet {
            guard sidebarCollapseStrategy.id != oldValue.id else { return }
            applyVerticalTabsPreference()
        }
    }

    private struct SidebarConfiguration: Equatable {
        let tabPlacement: TabPlacement
        let verticalTabsCollapsed: Bool
        let verticalTabsSidebarWidth: CGFloat
        let secondSidebarEnabled: Bool
        let openDocumentsSidebarPosition: VerticalTabsPosition
        let secondarySidebarCollapsed: Bool
        let secondarySidebarWidth: CGFloat
        let sidebarWidgets: [SidebarWidgetSetting]
        let groupVerticalTabsByProject: Bool
        let verticalSidebarProjectSort: ProjectSortOrder
        let verticalSidebarDocumentSort: DocumentSortOrder
        let verticalSidebarCollapsedSections: [String]
        let verticalSidebarNestedFolders: Bool
        let verticalSidebarFoldersVisible: Bool
        let verticalSidebarCollapsedFolders: [String]
        let verticalSidebarAutoExpandProjectOnOpen: Bool
        let verticalSidebarProjectActivityBadges: Bool
        let verticalSidebarRefreshAfterTimer: Bool
        let verticalSidebarRefreshIntervalSeconds: Int
        let verticalSidebarRefreshButtonPosition: SidebarActionPosition
        let verticalSidebarRefreshVisualFeedback: Bool
        let verticalSidebarRefreshSound: Bool
        let sidebarCollapsedForWidth: Bool
        let collapseStrategyID: String
    }

    private enum SidebarRowArrangement: Equatable {
        case horizontal
        case single(VerticalTabsPosition)
        case second(openSide: VerticalTabsPosition)
    }

    private var lastSidebarConfiguration: SidebarConfiguration?
    private var sidebarRowArrangement: SidebarRowArrangement?

    // Persistent chrome
    let breadcrumbView = BreadcrumbView()
    let densityGutterView = DensityGutterView()
    var statusBarView: DocumentStatusBarView!
    /// Activity cue for sustained work (parses and exports past a second).
    let activityIndicator = ActivityIndicatorView()

    // Transient panels (§11.4)
    var taskPanel: TaskPanelView?
    var findBar: FindBarView?
    var conflictBar: ConflictBarView?
    var changeSummaryBar: ChangeSummaryBarView?
    /// Held for layout tests and the transient toast's fixed corner inset.
    var changeSummaryTopConstraint: NSLayoutConstraint?
    private var changeSummaryDismissWorkItem: DispatchWorkItem?
    var searchResults: SearchResultsPanelView?
    /// Sibling search is a presentation state, not a mode to keep in sync.
    /// Deriving it from the visible inspector also lets an in-place document
    /// hop rebind the retained search surface to the replacement scanner.
    var siblingSearchActive: Bool {
        searchResults != nil
            && searchInspector != nil
            && findBar != nil
            && scanner != nil
            && inspectorHost?.selectedSection == .search
            && floatingSurface?.isDismissing == false
    }
    var siblingSearchGeneration = 0
    let siblingSearchQueue = DispatchQueue(
        label: "com.ezzy.downright.sibling-search",
        qos: .userInitiated
    )
    var siblingSearchCancellation: SiblingSearchCancellationToken?
    var siblingSearchRunner: SiblingSearchRunner = { query, urls, shouldCancel in
        SiblingSearch.search(query, in: urls, shouldCancel: shouldCancel)
    }
    var searchInspector: SearchInspectorView?
    var historyInspector: HistoryInspectorView?
    var inspectorHost: InspectorHostView?
    /// The floating Tasks surface (§8.5's floating clause): the one panel
    /// that pours out of the toolbar edge and hangs over the document
    /// instead of docking in the split.  Kept for as long as it is on screen;
    /// torn down on dismissal.
    private(set) var floatingSurface: FloatingPanelSurface?
    /// Transparent boundary that lets the native panel glass sample the
    /// document while keeping the surface out of the document's glass group.
    private var floatingPanelWindow: FloatingPanelWindow?
    var isTaskPanelFloating: Bool {
        guard let surface = floatingSurface, !surface.isDismissing else { return false }
        return inspectorHost?.selectedSection == .tasks
    }
    /// The surface's resting frame in screen space, remembered so a retarget
    /// can still aim after the dismissal hands the glass off early.
    private var floatingSurfaceFrame = NSRect.zero
    /// Toolbar-space origin captured before the surface begins moving.
    /// Dismissal uses this same geometry, so an in-flight toolbar relayout can
    /// never redirect the panel sideways.
    private var floatingControlAnchorFrame = NSRect.zero
    /// The responder that was active before a floating surface opened. It is
    /// restored before the original outside click is delivered, so a dismiss
    /// never costs the document caret.
    private weak var floatingFocusRestoreView: NSView?
    /// A spring settle is also emitted for content-driven refits. Only the
    /// opening flight is allowed to move first responder into the panel.
    private var floatingPresentationNeedsFocus = false
    /// Camera repairs finish when the panel's own spring reports its settled
    /// state, not after a guessed wall-clock interval.
    private var floatingDismissViewportRepairs: [() -> Void] = []
    /// Keeps the settled or travelling surface fitted during a live resize.
    private var floatingResizeToken: NSObjectProtocol?
    private var floatingActivationObserver: NSObjectProtocol?
    var frontMatterEditor: FrontMatterEditorView?
    var assetDoctorPanel: AssetDoctorView?
    var tidySheetWindow: NSWindow?
    var tableEditorWindow: NSWindow?
    private var auxiliaryWindows: [NSWindowController] = []

    // Layout containers
    private var rootView: NSView!
    var barStack: NSStackView!
    private var windowSplitController: NSSplitViewController!
    /// A surface must never become an arbitrary child of the split view. On
    /// macOS 26 that makes the glass compositor treat the panes as detached
    /// siblings and the document can disappear behind the material. The
    /// overlay is a separate lane above the split, still inside the window's
    /// glass stage, so the split keeps ownership of its panes.
    private var floatingOverlayHost: FloatingOverlayHostView!

    // State
    var scanner: SiblingScanner? {
        didSet {
            guard oldValue !== scanner else { return }
            oldValue?.onChange = nil
            let scannerID = scanner.map(ObjectIdentifier.init)
            scanner?.onChange = { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.scanner.map(ObjectIdentifier.init) == scannerID
                    else { return }
                    self.siblingSearchScannerDidChange()
                }
            }
            siblingSearchScannerDidChange()
        }
    }
    /// Path resolution is a document-model service shared across interface
    /// releases; the controller supplies the active surface callbacks.
    let pathResolution = DocumentPathResolution(enabled: Preferences.shared.values.resolvePathTokens)
    var pathResolver: PathResolver? { pathResolution.resolver }
    /// Lifetime token for the currently built interface. Model callbacks and
    /// delayed completions are bound to it and become no-ops once released.
    private var interfaceSession: DocumentInterfaceSession?
    let findSession = FindSession()
    let jumpHistory = JumpHistory()
    var activeStyleSheet = DocumentWindowController.baseStyleSheet(
        theme: ThemeStore.shared.current,
        appearance: NSApp.effectiveAppearance
    )
    private var themeObservation: ThemeObservation?
    let progressRing = TaskProgressRing()
    private var isPinned = false
    private var focusModeApplied = false
    private var discardChangesOnClose = false
    /// Set the moment the user chooses Discard in the close/quit prompt and
    /// never cleared afterwards.  Between that choice and the window actually
    /// tearing down, occlusion changes and queued autosave work can still fire;
    /// every implicit write path checks this so a refused buffer is never
    /// committed behind the user's back.
    private var implicitSaveSuppressed = false
    private var focusDimmingViews: [FocusDimmingView] = []
    private var isSynchronizingPanes = false
    private var pendingInitialRestoreOffset: Int?
    private var deferredInitialRestoreOffset: Int?
    /// AppKit expands the old native selection while the shared storage is
    /// replaced during an open. That storage callback is a lifecycle side
    /// effect, not a user selection; ignore it until the new document's saved
    /// selection has been restored on the first laid-out frame.
    var isOpeningDocument = false
    /// The clip position before the first-frame restore was scheduled. If a
    /// user scrolls or edits before that async turn, their position owns the
    /// camera and the saved-document restore must stand down.
    private var initialRestoreViewportY: CGFloat?
    private var initialRestoreGeneration: UInt = 0
    var isFocusModeEnabled: Bool { Preferences.shared.values.focusMode }
    var pendingConflict: MarkdownDocument.Conflict?
    weak var toolbarPresentationControl: ToolbarPresentationControl?
    /// The two-finger Document↔Source swipe over the document surface.  Lazy
    /// because it closes over the panes and the rail, neither of which exists
    /// until the window is loaded.
    lazy var presentationSwipe = PresentationSwipeCoordinator(
        host: PresentationSwipeCoordinator.Host(
            panes: { [weak self] in self?.documentPanes ?? [] },
            styleSheet: { [weak self] in self?.activeStyleSheet ?? .current },
            selectedSegment: { [weak self] in self?.presentationSegment ?? 0 },
            commitSegment: { [weak self] segment in
                self?.changePresentation(to: segment)
            },
            trackRail: { [weak self] position in
                self?.toolbarPresentationControl?.trackSwipe(position: position)
            },
            settleRail: { [weak self] segment in
                self?.toolbarPresentationControl?.settleSwipe(at: segment)
            },
            documentLines: { [weak self] in self?.documentLineCount ?? 0 },
            setSegment: { [weak self] segment in
                self?.setPresentationSegment(segment)
            }
        )
    )
    /// ⌘-scroll and ⌥-scroll over the document surface.  Both scales already
    /// existed and neither was reachable with a mouse: pinch drove text size,
    /// and structural detail hid behind ⌃⌥⌘1…5.
    lazy var scrollZoom = ScrollZoomCoordinator(
        host: ScrollZoomCoordinator.Host(
            stepTextSize: { [weak self] steps in
                self?.adjustTextSize(by: CGFloat(steps))
            },
            stepDetail: { [weak self] steps in
                guard let self, steps != 0 else { return }
                // Routed through the commands rather than the zoom level, so
                // the gesture, the chord and the View menu can never disagree
                // about what the ends of the scale are.
                let command: Command = steps > 0 ? .zoomIn : .zoomOut
                for _ in 0..<abs(steps) { self.perform(command) }
            }
        )
    )
    /// The ⇧ two-finger Back/Forward swipe over the document surface.  Lazy
    /// for the same reason as the presentation swipe: it closes over the panes.
    lazy var historySwipe = HistorySwipeCoordinator(
        host: HistorySwipeCoordinator.Host(
            panes: { [weak self] in self?.documentPanes ?? [] },
            styleSheet: { [weak self] in self?.activeStyleSheet ?? .current },
            canMove: { [weak self] direction in
                guard let self else { return false }
                switch direction {
                case .back: return self.jumpHistory.canGoBack
                case .forward: return self.jumpHistory.canGoForward
                }
            },
            move: { [weak self] direction in
                switch direction {
                case .back: self?.goBack()
                case .forward: self?.goForward()
                }
            }
        )
    )
    /// Every gesture the document surface can hand a scroll event to, in the
    /// order they get to claim it.  The zooms decide on one event and answer
    /// at once; the two swipes need travel first, and the one that needs ⇧ has
    /// to be asked before the one that needs nothing held at all.
    lazy var documentScrollGestures = ScrollGestureChain([
        scrollZoom, historySwipe, presentationSwipe,
    ])
    weak var toolbarDocumentIdentityView: ToolbarDocumentIdentityView?
    /// The two panel buttons promoted out of the `···` overflow.  Weak, because
    /// the toolbar item owns its view; the controller only needs them to keep
    /// their lit state in step with the panels they open.
    weak var toolbarFindButton: ToolbarActionButton?
    var toolbarGlassBand: ToolbarGlassBand?
    /// The `···` button. Sections that live behind it morph out of it.
    weak var toolbarOverflowButton: ToolbarMenuButton?
    /// One update pill per window; created lazily by the toolbar and owned by
    /// the toolbar item's view.  It observes the coordinator itself, so it
    /// needs no wiring from the controller.  Internal (not private) because
    /// the toolbar delegate lives in a separate file.
    var updateStatusPill: UpdateStatusPill?

    /// Cached offset for the last breadcrumb rebuild, to avoid walking the
    /// heading tree on every scroll frame when the current section hasn't changed.
    private var lastBreadcrumbHeadingIndex: Int = .min

    /// Coalesces panel/metrics refresh so typing does not rebuild outline,
    /// density bands, and diagnostics on every parse commit.
    private var derivedUIRefreshWorkItem: DispatchWorkItem?
    private var findRefreshWorkItem: DispatchWorkItem?
    private var findQueryWorkItem: DispatchWorkItem?
    private var findSelectionScope: NSRange?
    /// Query retained across a toolbar/search close so reopening Find restores
    /// the reader's last search without a second click or retyping.
    private var lastVisibleFindQuery = FindQuery()
    /// A closing find bar stays mounted until its material exit completes.
    /// Keep this separate from `findBar` so commands can reopen immediately
    /// without the old animation retiring the new bar.
    private var exitingFindBar: FindBarView?
    private var exitingSearchInspector: SearchInspectorView?
    private var findBarExitGeneration = 0
    private var cachedMetricsDocumentID: ObjectIdentifier?
    private var cachedSectionMetrics: [ReadingMetrics] = []
    private var cachedWordCount = 0
    private var autosaveWorkItem: DispatchWorkItem?
    /// Prevents autosave, close, and task-toggle failures from stacking several
    /// identical recovery sheets for the same unavailable backing path.
    var saveRecoveryAlert: NSAlert?

    // MARK: - Construction

    static func baseStyleSheet(theme: Theme, appearance: NSAppearance) -> StyleSheet {
        AppTheme.styleSheet(theme: theme, appearance: appearance)
    }

    let citationLoader = CitationLibraryLoader()
    var citationResolution: CitationResolution?

    /// Current citation resolution for the open document, or nil when the
    /// opt-in setting is off or no bibliography covers the document's path.
    func currentCitationResolution() -> CitationResolution? {
        guard Preferences.shared.values.renderCitations else { return nil }
        return citationLoader.resolution(
            for: markdownDocument.parsed,
            documentURL: markdownDocument.url ?? pendingOpen?.url
        )
    }

    /// Re-resolves citations after open, reparse, a settings change, or a
    /// split pane rebuild. Panes share one resolution value.
    func refreshCitationResolution() {
        let resolution = currentCitationResolution()
        citationResolution = resolution
        for pane in documentPanes where pane.textView.citationResolution != resolution {
            pane.textView.citationResolution = resolution
        }
    }

    /// Computes the reparse's resolution before the view commits it, so
    /// decoration sees the new numbering without a second whole-document pass.
    func stageCitationResolutionForReparse() {
        let resolution = currentCitationResolution()
        citationResolution = resolution
        for pane in documentPanes {
            pane.textView.stageCitationResolution(resolution)
        }
    }

    private var renderConfiguration: MarkdownRenderConfiguration {
        MarkdownRenderConfiguration(
            showInvisibles: Preferences.shared.values.showInvisibles,
            revealPolicy: Preferences.shared.values.revealMarkersAtAllCursors ? .allCursors : .primaryCaret,
            typographicSubstitution: Preferences.shared.values.typographicSubstitution,
            typewriterScrolling: Preferences.shared.values.typewriterScrolling,
            reflowHardWrappedParagraphs: Preferences.shared.values.reflowHardWrappedParagraphs,
            preserveSoftLineBreaks: Preferences.shared.values.preserveSoftLineBreaks,
            keepTablesRendered: Preferences.shared.values.keepTablesRendered,
            keepDiagramsRendered: Preferences.shared.values.keepDiagramsRendered,
            codeCollapseThreshold: Preferences.shared.values.codeBlockCollapseThreshold,
            largeFileThresholdMegabytes: Preferences.shared.values.largeFileThresholdMegabytes
        )
    }

    /// A document hosted by a workspace: the window belongs to the workspace,
    /// the document supplies its content view controller and toolbar and the
    /// workspace installs them when this document becomes active.
    convenience init(workspace: DocumentWorkspace) {
        self.init(window: workspace.window)
        self.workspace = workspace
        buildInterface()
        wireDocument()
        observeTheme()
    }

    /// A document that exists but is not built: restoring a session remembers
    /// the file, and the first activation calls `materializeIfNeeded()`.
    convenience init(workspace: DocumentWorkspace, url: URL, mode: RenderMode) {
        self.init(window: workspace.window)
        self.workspace = workspace
        self.pendingOpen = (url, mode)
    }

    /// A standalone document with its own window. Tests and previews use this;
    /// the app always hosts documents in a workspace.
    convenience init() {
        let window = DocumentWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1020, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // AppKit's window-transform animations cannot settle in a source host
        // without NSApplication.run(); they can exhaust its dispatch workers.
        // A running application retains the normal native animation policy.
        if NSApp?.isRunning != true { window.animationBehavior = .none }
        // `.preferred` lets AppKit tab same-identifier windows on show. A
        // vertical placement must never group them: the group is what draws the
        // strip AppKit will not let the app hide.
        window.tabbingMode = Preferences.shared.values.tabPlacement.isVertical
            ? .disallowed
            : .preferred
        // Session restoration is owned by DocumentStateStore. AppKit window
        // archives can resurrect obsolete toolbar item views across releases.
        window.isRestorable = false
        window.minSize = NSSize(width: 520, height: 400)
        self.init(window: window)
        window.applyThemeAppearance(for: ThemeStore.shared.current)
        window.backgroundColor = activeStyleSheet.background
        window.delegate = self
        buildInterface()
        window.setContentSize(NSSize(width: 1020, height: 728))
        if let screen = window.screen ?? NSScreen.main {
            _ = window.cascadeTopLeft(from: NSPoint(x: screen.visibleFrame.minX + 80, y: screen.visibleFrame.maxY - 60))
        } else {
            window.center()
        }
        wireDocument()
        observeTheme()
    }

    // MARK: - Workspace hosting

    /// The document's file, whether it has been opened yet or not.
    var documentURL: URL? { markdownDocument.url ?? pendingOpen?.url }
    /// Stable opening order within the workspace. Assigned when the document
    /// joins it, kept across tab reorders, and restored with the session.
    var openOrder: Int?

    /// Builds a restored or released document's interface the first time it
    /// is shown again. Pending documents open from disk; released documents
    /// rebuild from the document model and persisted reading state.
    func materializeIfNeeded() throws {
        if let pending = pendingOpen {
            pendingOpen = nil
            buildInterface()
            wireDocument()
            observeTheme()
            try open(pending.url, mode: pending.mode)
            return
        }
        if primaryContainer == nil, markdownDocument.url != nil {
            rebuildInterfaceAfterRelease()
        }
    }

    /// True while this document owns a view hierarchy and TextKit surface.
    var hasLoadedInterface: Bool { primaryContainer != nil }

    /// Releases the view hierarchy of an inactive document. The document
    /// model, file watcher and persisted reading state stay alive; activation
    /// rebuilds the interface through `materializeIfNeeded()`.
    func releaseInterfaceForInactivity() {
        guard workspace?.active !== self, hasLoadedInterface else { return }
        guard markdownDocument.url != nil else { return }
        let selection = primaryContainer.textView.sourceSelectedRange
        markdownDocument.state.selectionLocation = selection.location
        markdownDocument.state.selectionLength = selection.length
        markdownDocument.state.splitViewEnabled = splitViewContainer != nil
        markdownDocument.state.zoomLevel = primaryContainer.textView.zoomLevel
        markdownDocument.state.foldedHeadings = primaryContainer.textView.foldedHeadingSlugs
        markdownDocument.stateDidChange()

        initialRestoreGeneration &+= 1
        pendingInitialRestoreOffset = nil
        deferredInitialRestoreOffset = nil
        initialRestoreViewportY = nil
        removeFloatingSurface()
        for window in auxiliaryWindows { window.close() }
        auxiliaryWindows.removeAll(keepingCapacity: true)
        tidySheetWindow?.close()
        tidySheetWindow = nil
        tableEditorWindow?.close()
        tableEditorWindow = nil
        dismissChangeSummary()
        derivedUIRefreshWorkItem?.cancel()
        findRefreshWorkItem?.cancel()
        findQueryWorkItem?.cancel()
        derivedUIRefreshWorkItem = nil
        findRefreshWorkItem = nil
        findQueryWorkItem = nil
        themeObservation?.cancel()
        themeObservation = nil
        pathResolution.unbindSurface()
        pathResolution.cancelClearingDisabledState()
        if let floatingResizeToken {
            NotificationCenter.default.removeObserver(floatingResizeToken)
            self.floatingResizeToken = nil
        }
        NotificationCenter.default.removeObserver(self)

        // Disconnect model callbacks and detach the text surfaces before the
        // view hierarchy goes away. The model keeps its storage, parse worker
        // and watcher; rebuildInterface installs fresh callbacks.
        endInterfaceSession()
        for pane in documentPanes {
            pane.tearDownForInterfaceRelease()
        }

        rootView?.removeFromSuperview()
        primaryContainer?.removeFromSuperview()
        splitContainer?.removeFromSuperview()
        if workspace == nil { window?.contentViewController = nil; window?.toolbar = nil }
        hostedContentViewController = nil
        documentToolbar = nil
        windowSplitController = nil
        floatingOverlayHost = nil
        rootView = nil
        primaryContainer = nil
        splitContainer = nil
        splitViewContainer = nil
        documentArea = nil
        verticalTabsSidebar = nil
        secondarySidebar = nil
        lastSidebarConfiguration = nil
        sidebarRowArrangement = nil
        horizontalTabsBar = nil
        contentRow = nil
        barStack = nil
        statusBarView = nil
        sidebarWidthConstraint = nil
        secondarySidebarWidthConstraint = nil
        sidebarHeightConstraint = nil
        secondarySidebarHeightConstraint = nil
        horizontalTabsBarHeight = nil
        toolbarGlassBand = nil
        toolbarPresentationControl = nil
        toolbarDocumentIdentityView = nil
        toolbarLeftSidebarButton = nil
        toolbarRightSidebarButton = nil
        toolbarAppearanceButton = nil
        toolbarFindButton = nil
        toolbarOverflowButton = nil
        updateStatusPill = nil
        taskPanel = nil
        findBar = nil
        conflictBar = nil
        changeSummaryBar = nil
        changeSummaryTopConstraint = nil
        searchResults = nil
        searchInspector = nil
        historyInspector = nil
        inspectorHost = nil
        frontMatterEditor = nil
        assetDoctorPanel = nil
        exitingFindBar = nil
        exitingSearchInspector = nil
        focusDimmingViews.removeAll(keepingCapacity: true)
        pendingConflict = nil
        floatingSurface = nil
        floatingPanelWindow = nil
        floatingActivationObserver = nil
        floatingFocusRestoreView = nil
        floatingDismissViewportRepairs.removeAll(keepingCapacity: true)
        window?.isDocumentEdited = markdownDocument.isDirty
    }

    @discardableResult
    private func beginInterfaceSession() -> DocumentInterfaceSession {
        interfaceSession?.invalidate()
        let session = DocumentInterfaceSession()
        interfaceSession = session
        return session
    }

    private func endInterfaceSession() {
        interfaceSession?.invalidate()
        interfaceSession = nil
        markdownDocument.disconnectInterfaceCallbacks()
    }

    private func rebuildInterfaceAfterRelease() {
        buildInterface()
        wireDocument()
        observeTheme()
        syncPathResolutionPreference()
        let parsed = markdownDocument.parsed
        let view = primaryContainer.textView
        view.zoomLevel = markdownDocument.state.zoomLevel
        view.foldedHeadingSlugs = markdownDocument.state.foldedHeadings
        applyMode(mode)
        applyRenderConfiguration()
        refreshCitationResolution()
        view.update(document: parsed, dirty: .wholesale)
        let sourceLength = markdownDocument.storage.length
        let location = min(max(0, markdownDocument.state.selectionLocation), sourceLength)
        let length = min(max(0, markdownDocument.state.selectionLength), sourceLength - location)
        view.setSourceSelectedRanges([NSRange(location: location, length: length)])
        setSplitView(markdownDocument.state.splitViewEnabled)
        applyVerticalTabsPreference()
        scheduleDerivedUIRefresh(immediate: true)
        applyFocusMode(Preferences.shared.values.focusMode, animated: false)
        applyStatusBarPreference()
        window?.isDocumentEdited = markdownDocument.isDirty
        toolbarDocumentIdentityView?.documentState = markdownDocument.presentationState
        if let conflict = markdownDocument.pendingConflict {
            handleExternalEvent(.conflict(conflict))
        }
        initialRestoreGeneration &+= 1
        let generation = initialRestoreGeneration
        initialRestoreViewportY = primaryContainer.scrollView.contentView.bounds.origin.y
        pendingInitialRestoreOffset = 0
        deferredInitialRestoreOffset = markdownDocument.restoredOffset()
        DispatchQueue.main.async { [weak self] in
            guard self?.initialRestoreGeneration == generation else { return }
            self?.restoreInitialReadingPositionIfReady()
        }
    }

    /// Whether this document is the one the shared window is showing.
    var isActiveDocument: Bool { workspace == nil || workspace?.active === self }

    /// Title override for documents that were adopted rather than opened from
    /// disk (`adopt(text:title:)`, the scratch/compare path).
    private var windowTitleOverride: String?

    /// What the tab surfaces label this document. It cannot read the shared
    /// window's title: that belongs to whichever document is active.
    var displayTitle: String {
        windowTitleOverride
            ?? documentURL?.lastPathComponent
            ?? L10n.tr("Untitled")
    }

    var displaySubtitle: String {
        guard windowTitleOverride == nil else { return "" }
        return documentURL?.deletingLastPathComponent().lastPathComponent ?? ""
    }

    /// Installs this document's identity on the shared window. Only the active
    /// document writes chrome; a background document must not rename the window
    /// someone else is reading.
    func applyWindowChrome() {
        guard let window else { return }
        window.title = displayTitle
        window.subtitle = displaySubtitle
        window.representedURL = documentURL
        window.toolbarStyle = .unified
        window.titleVisibility = .hidden
        window.minSize = NSSize(width: 520, height: 400)
        AppLog.write(
            .debug,
            "layout",
            "chrome frame=\(window.frame.size) min=\(window.minSize)"
                + " contentMin=\(window.contentMinSize) toolbar=\(window.toolbar != nil)"
        )
    }

    private func applyWindowIdentity(title: String, subtitle: String, url: URL?) {
        guard let window else { return }
        window.title = title
        window.subtitle = subtitle
        window.representedURL = url
    }

    /// The workspace installed this document: refresh everything that belongs
    /// to the window rather than to the document.
    func didBecomeActiveDocument() {
        applyWindowChrome()
        restoreInitialReadingPositionIfReady()
        restoreFloatingPanelWindow()
        refreshToolbarSelectionState()
        window?.makeFirstResponder(containerTextView)
        resettleDocumentSurface()
    }

    func didResignActiveDocument() {
        // A floating panel belongs to the document that opened it; leaving it
        // mounted over the next document is how a switch looks broken.
        removeFloatingSurface()
    }

    // MARK: - Opening

    func open(_ url: URL, mode: RenderMode) throws {
        pendingOpen = nil
        let start = ContinuousClock.now
        WindowTrace.openRequested(window)
        defer {
            AppLog.timing(
                "document",
                "open chars=\(markdownDocument.storage.length) mode=\(mode.rawValue)",
                start.duration(to: .now)
            )
        }
        isOpeningDocument = true
        defer { isOpeningDocument = false }
        reportedRecoveredChanges = false
        resetTransientChrome()
        // The suppression belongs to the buffer the user declined to keep; a
        // different document opened in this window starts with a clean slate.
        implicitSaveSuppressed = false
        setSplitView(false)
        try markdownDocument.open(url)
        reportRecoveredChangesIfNeeded()
        clearStaleFullDocumentSelectionIfNeeded()
        let requestedMode = mode.normalizedForEditing
        self.mode = requestedMode

        pathResolution.setEnabled(Preferences.shared.values.resolvePathTokens)
        pathResolution.attachDocument(at: url)
        configureLocalAssetAccess(for: primaryContainer.textView, documentURL: url)

        windowTitleOverride = nil
        if workspace == nil { applyWindowChrome() }
        OpenDocumentsModel.shared.refresh()
        applyMode(requestedMode)
        applyRenderConfiguration()
        refreshCitationResolution()
        primaryContainer.textView.zoomLevel = markdownDocument.state.zoomLevel
        primaryContainer.textView.foldedHeadingSlugs = markdownDocument.state.foldedHeadings
        // The full initial tree is ready before the first decoration.
        primaryContainer.textView.update(
            document: markdownDocument.parsed,
            dirty: .wholesale,
            preservingSelection: false
        )
        // AppKit keeps the old text view's native selection while the shared
        // storage is replaced. That selection belongs to the previous file,
        // not to this open operation; the deferred restore below will apply
        // this document's persisted caret/selection after the first frame.
        primaryContainer.textView.setSourceSelectedRanges([
            NSRange(location: 0, length: 0)
        ])
        primaryContainer.wantsLayer = true
        primaryContainer.alphaValue = activeStyleSheet.reduceMotion ? 1 : 0
        primaryContainer.layer?.setAffineTransform(CGAffineTransform(translationX: 0, y: -6))
        Motion.run(
            reduceMotion: activeStyleSheet.reduceMotion,
            duration: Motion.quick,
            changes: { _ in
                self.primaryContainer.animator().alphaValue = 1
                self.primaryContainer.layer?.setAffineTransform(.identity)
            }
        )

        scheduleDerivedUIRefresh(immediate: true)
        setSplitView(markdownDocument.state.splitViewEnabled)
        scanner = SiblingScanner(
            documentURL: url,
            extraDirectories: Preferences.shared.values.siblingScanDirectories
        )
        if let bar = visibleFindBar, !siblingSearchActive {
            runFind(bar.currentQuery, scrollToMatch: false)
        }
        applyFocusMode(Preferences.shared.values.focusMode, animated: false)

        // Paint a deterministic first frame. Apply a saved deep offset only
        // after the document surface has had a chance to establish its TextKit
        // viewport; restoring it during the first layout pass can otherwise
        // produce a blank surface until the first user scroll.
        initialRestoreGeneration &+= 1
        let restoreGeneration = initialRestoreGeneration
        initialRestoreViewportY = primaryContainer.scrollView.contentView.bounds.origin.y
        pendingInitialRestoreOffset = 0
        deferredInitialRestoreOffset = markdownDocument.restoredOffset()
        DispatchQueue.main.async { [weak self] in
            guard self?.initialRestoreGeneration == restoreGeneration else { return }
            self?.restoreInitialReadingPositionIfReady()
        }
    }

    /// A pre-fix build could persist the synthetic full-range selection that
    /// AppKit created while replacing a document's shared storage. Full-source
    /// selections are transient commands, not a useful reopen position, so
    /// migrate that stale state to a caret before the first frame is painted.
    private func clearStaleFullDocumentSelectionIfNeeded() {
        let length = markdownDocument.storage.length
        guard length > 0,
              markdownDocument.state.selectionLocation <= 0,
              markdownDocument.state.selectionLength >= length,
              let documentURL = markdownDocument.url
        else { return }
        markdownDocument.state.selectionLocation = 0
        markdownDocument.state.selectionLength = 0
        DocumentStateStore.shared.save(markdownDocument.state, for: documentURL)
    }

    /// Clears find / conflict / change chrome that must not survive a document hop.
    func resetTransientChrome() {
        derivedUIRefreshWorkItem?.cancel()
        cancelFindWork()
        cancelSiblingSearch()
        autosaveWorkItem?.cancel()
        cachedMetricsDocumentID = nil
        cachedSectionMetrics = []
        cachedWordCount = 0

        stopSpeaking()
        findSession.clear()
        lastVisibleFindQuery = FindQuery()
        setFindSelectionScope(nil)
        clearFindHighlights()
        findBar?.statusText = ""
        dismissConflictBar()
        dismissChangeSummary()
    }

    private func restoreInitialReadingPositionIfReady() {
        guard let restored = pendingInitialRestoreOffset, window?.isVisible == true else { return }
        guard let clip = primaryContainer?.scrollView.contentView else { return }
        if let expected = initialRestoreViewportY,
           abs(clip.bounds.origin.y - expected) > 0.5 {
            // A real scroll/edit happened before the deferred first frame.
            // Do not put the saved camera back under the user's hands.
            pendingInitialRestoreOffset = nil
            deferredInitialRestoreOffset = nil
            initialRestoreViewportY = nil
            return
        }
        pendingInitialRestoreOffset = nil

        window?.layoutIfNeeded()
        rootView.layoutSubtreeIfNeeded()
        primaryContainer.layoutSubtreeIfNeeded()
        primaryContainer.textView.resizeToFitContent()

        // TextKit 2 can defer the first rendering surface when the initial
        // bounds jump straight into a deep, restored section. Prime the
        // document once at the top before applying the saved position. This
        // stays off-screen, but makes the first visible frame deterministic.
        primaryContainer.textView.scroll(toOffset: 0, position: .top, animated: false)
        primaryContainer.textView.prepareForDisplay()
        primaryContainer.textView.displayIfNeeded()
        primaryContainer.textView.scroll(toOffset: restored, position: .top, animated: false)
        primaryContainer.textView.prepareForDisplay()
        primaryContainer.textView.needsDisplay = true
        primaryContainer.scrollView.contentView.needsDisplay = true
        initialRestoreViewportY = clip.bounds.origin.y
        updateBreadcrumbAndGutter()

        let selection = NSRange(
            location: min(markdownDocument.state.selectionLocation, markdownDocument.storage.length),
            length: 0
        )
        let available = markdownDocument.storage.length - selection.location
        primaryContainer.textView.setSourceSelectedRanges([
            NSRange(location: selection.location, length: min(markdownDocument.state.selectionLength, available))
        ])
        window?.makeFirstResponder(primaryContainer.textView)
        switch markdownDocument.unreadChanges {
        case .none:
            break
        case .marked:
            presentUnreadChanges()
        case .previousVersionUnavailable(let reason):
            // Still say the file moved on, even when the bytes to diff against
            // are gone — silence would read as "nothing happened".
            showChangeSummary(reason == .corrupt
                ? L10n.tr("Changed since you last read it — the previous version is damaged")
                : L10n.tr("Changed since you last read it — the previous version is no longer available"))
        }
        dumpLayoutIfRequested()

        let expectedAfterFirstRestore = initialRestoreViewportY ?? clip.bounds.origin.y
        let restoreGeneration = initialRestoreGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.initialRestoreGeneration == restoreGeneration,
                  self.primaryContainer != nil,
                  abs(clip.bounds.origin.y - expectedAfterFirstRestore) <= 0.5
            else { return }
            self.primaryContainer.textView.scroll(toOffset: restored, position: .top, animated: false)
            self.primaryContainer.textView.prepareForDisplay()
            self.primaryContainer.textView.displayIfNeeded()
            self.primaryContainer.scrollView.contentView.displayIfNeeded()
            self.initialRestoreViewportY = clip.bounds.origin.y
        }

        guard let deferred = deferredInitialRestoreOffset, deferred > 0 else { return }
        deferredInitialRestoreOffset = nil
        let expectedBeforeDeferredRestore = initialRestoreViewportY ?? clip.bounds.origin.y
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.initialRestoreGeneration == restoreGeneration,
                  self.primaryContainer != nil,
                  self.window?.isVisible == true,
                  abs(clip.bounds.origin.y - expectedBeforeDeferredRestore) <= 0.5
            else { return }
            self.window?.layoutIfNeeded()
            self.primaryContainer.layoutSubtreeIfNeeded()
            self.primaryContainer.textView.scroll(toOffset: deferred, position: .top, animated: false)
            self.primaryContainer.textView.prepareForDisplay()
            self.primaryContainer.textView.displayIfNeeded()
            self.primaryContainer.scrollView.contentView.displayIfNeeded()
            self.initialRestoreViewportY = clip.bounds.origin.y
            self.updateBreadcrumbAndGutter()
        }
    }

    /// `DOWNRIGHT_DEBUG_LAYOUT=1` dumps the view geometry once the window has
    /// laid out.  A blank document area has exactly one cause — some view in
    /// this chain has no height — and guessing which is slower than printing.
    func dumpLayoutIfRequested() {
        guard ProcessInfo.processInfo.environment["DOWNRIGHT_DEBUG_LAYOUT"] != nil else { return }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if ProcessInfo.processInfo.environment["DOWNRIGHT_DEBUG_FIND"] != nil,
           findBar == nil
        {
            showFindBar(replace: false)
            findBar?.alphaValue = 1
            findBar?.layer?.setAffineTransform(.identity)
        }
        if ProcessInfo.processInfo.environment["DOWNRIGHT_DEBUG_PANELS"] != nil {
            if taskPanel == nil { toggleTaskPanel() }
        }
        window?.layoutIfNeeded()
        rootView.layoutSubtreeIfNeeded()
        let lines = [
            "window       \(window?.frame ?? .zero)",
            "contentView  \(window?.contentView?.frame ?? .zero)",
            "rootView     \(rootView.frame)",
            "barStack     \(barStack.frame)  arranged=\(barStack.arrangedSubviews.count)",
            "container    \(primaryContainer.frame)",
            "  scrollView \(primaryContainer.scrollView.frame)",
            "  clipView   \(primaryContainer.scrollView.contentView.frame)",
            "  docView    \(primaryContainer.scrollView.documentView?.frame ?? .zero)",
            "  textView   \(primaryContainer.textView.frame)",
            "  container  \(primaryContainer.textView.textContainer?.size ?? .zero)",
            "  insets     \(primaryContainer.scrollView.contentInsets)",
            "breadcrumb   \(breadcrumbView.frame)  fitting=\(breadcrumbView.fittingSize)",
            "gutter       \(densityGutterView.frame)  fitting=\(densityGutterView.fittingSize)",
            "storage      \(markdownDocument.storage.length) chars",
            "clipBounds   \(primaryContainer.scrollView.contentView.bounds)",
            "tvInContainer \(primaryContainer.textView.convert(primaryContainer.textView.bounds, to: primaryContainer))",
            "scrollBG     \(primaryContainer.scrollView.backgroundColor) drawsBG=\(primaryContainer.scrollView.drawsBackground)",
            "tvBG         \(primaryContainer.textView.styleSheet.background) / \(primaryContainer.textView.backgroundColor)",
            "tvDrawsBG    \(primaryContainer.textView.drawsBackground)",
            "measureWidth \(primaryContainer.textView.styleSheet.measureWidth)",
        ]
        FileHandle.standardError.write(Data(("\n--- Downright layout ---\n" + lines.joined(separator: "\n") + "\n").utf8))

        if let toolbar = window?.toolbar {
            for item in toolbar.items {
                let view = item.view
                FileHandle.standardError.write(Data((
                    "toolbar \(item.itemIdentifier.rawValue) "
                    + "view=\(String(describing: type(of: view))) "
                    + "frame=\(view?.frame ?? .zero) "
                    + "intrinsic=\(view?.intrinsicContentSize ?? .zero) "
                    + "hidden=\(view?.isHidden ?? false)\n"
                ).utf8))
            }
        }

        // The inspector is the other place a "blank rectangle" can come from:
        // its header lives above the panel, so a header laid out behind the
        // toolbar or at zero height reads as dead space rather than as a bug.
        if let host = inspectorHost {
            var lines = [
                "inspector    host=\(host.frame) safeArea=\(host.safeAreaInsets) "
                + "selected=\(String(describing: host.selectedSection))",
            ]
            for sub in host.subviews {
                lines.append(
                    "  \(type(of: sub)) frame=\(sub.frame) "
                    + "hidden=\(sub.isHidden) alpha=\(sub.alphaValue)"
                )
            }
            FileHandle.standardError.write(Data((lines.joined(separator: "\n") + "\n").utf8))
        }

        guard let directory = ProcessInfo.processInfo.environment["DOWNRIGHT_DEBUG_CAPTURE"] else { return }

        // The titlebar, traffic lights and toolbar are drawn by the window's
        // frame view, not by our content view, so a capture of the content
        // alone shows the document without any of the chrome around it.
        if let frameView = window?.contentView?.superview,
           frameView.bounds.width > 0, frameView.bounds.height > 0,
           let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) {
            frameView.cacheDisplay(in: frameView.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("window.png"))
            }
        }

        for (name, view) in [("root", rootView!), ("container", primaryContainer as NSView),
                             ("scroll", primaryContainer.scrollView as NSView),
                             ("clip", primaryContainer.scrollView.contentView as NSView),
                             ("textview", primaryContainer.textView as NSView)] {
            guard view.bounds.width > 0, view.bounds.height > 0,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
        FileHandle.standardError.write(Data("captured to \(directory)\n".utf8))
    }

    func adopt(text: String, title: String) {
        markdownDocument.adopt(text: text, displayURL: nil)
        windowTitleOverride = title
        if isActiveDocument { applyWindowChrome() }
        applyMode(.live)
        primaryContainer.textView.update(document: markdownDocument.parsed, dirty: .wholesale)
        refreshDerivedUI()
    }

    // MARK: - Interface

    private func buildInterface() {
        lastSidebarConfiguration = nil
        sidebarRowArrangement = nil
        // Resolve the initial sheet from the same appearance-aware theme the
        // live switch path uses. Falling back to ThemeStore.current here left a
        // System-mode window on the light theme until the next preference
        // notification when macOS was in dark appearance.
        if let window {
            window.applyThemeAppearance(for: ThemeStore.shared.current)
            let appearance = window.effectiveAppearance
            activeStyleSheet = makeStyleSheet(
                theme: resolvedTheme(for: appearance),
                appearance: appearance
            )
            window.backgroundColor = activeStyleSheet.background
        }
        primaryContainer = MarkdownContainerView(storage: markdownDocument.storage)
        primaryContainer.textView.plantUMLRenderer = LocalPlantUMLRenderer()
        primaryContainer.textView.markdownDelegate = self
        wireKeyEventHandler(primaryContainer.textView)
        // Style through the container so `scrollView.backgroundColor` follows
        // the theme — styling the text view directly left the scroll surface on
        // the fallback colour and showed a seam beside the document map (§8.6).
        primaryContainer.styleSheet = activeStyleSheet
        primaryContainer.topAccessory = breadcrumbView
        // The current-section cue lives in a stable orientation lane. A
        // reader must never trade the first line of prose for navigation.
        primaryContainer.topAccessoryOverlaysContent = false
        // The document map is navigation, not a second scrollbar. Keep it in
        // the leading lane where the outline it expands into belongs.
        primaryContainer.leadingAccessory = densityGutterView
        breadcrumbView.delegate = self
        breadcrumbView.onZoomChange = { [weak self] level in
            self?.setSharedZoom(level)
        }
        breadcrumbView.styleSheet = activeStyleSheet
        densityGutterView.delegate = self
        densityGutterView.styleSheet = activeStyleSheet
        progressRing.styleSheet = activeStyleSheet
        toolbarPresentationControl?.styleSheet = activeStyleSheet

        rootView = DocumentRootView(backgroundColor: activeStyleSheet.background)
        let toolbarGlassBand = ToolbarGlassBand(styleSheet: activeStyleSheet)
        self.toolbarGlassBand = toolbarGlassBand
        documentArea = NSView()
        documentArea.translatesAutoresizingMaskIntoConstraints = false
        verticalTabsSidebar = VerticalTabsSidebarView(styleSheet: activeStyleSheet)
        verticalTabsSidebar.translatesAutoresizingMaskIntoConstraints = false
        verticalTabsSidebar.onSelect = { id in
            DocumentActivationService.shared.activate(id, origin: .sidebar)
        }
        verticalTabsSidebar.onReorder = { [weak self] id, index in
            guard let self, let workspace = self.workspace,
                  let document = workspace.documents.first(where: { ObjectIdentifier($0) == id })
            else { return }
            _ = workspace.move(document, to: index)
        }
        verticalTabsSidebar.onClose = { id in
            DocumentActivationService.shared.close(id)
        }
        verticalTabsSidebar.setExpandedWidth(
            VerticalTabsSidebarView.clampedWidth(Preferences.shared.values.verticalTabsSidebarWidth)
        )
        verticalTabsSidebar.onWidthChange = { [weak self] width, finished in
            guard let self else { return }
            self.sidebarWidthConstraint?.constant = width
            if finished {
                Preferences.shared.update { $0.verticalTabsSidebarWidth = width }
            }
        }
        verticalTabsSidebar.groupsByProject = Preferences.shared.values.groupVerticalTabsByProject
        verticalTabsSidebar.projectSortOrder = Preferences.shared.values.verticalSidebarProjectSort
        verticalTabsSidebar.documentSortOrder = Preferences.shared.values.verticalSidebarDocumentSort
        verticalTabsSidebar.restoreCollapsedSections(
            Set(Preferences.shared.values.verticalSidebarCollapsedSections)
        )
        verticalTabsSidebar.onCollapsedSectionsChange = { ids in
            Preferences.shared.update { $0.verticalSidebarCollapsedSections = ids.sorted() }
        }
        verticalTabsSidebar.nestedFoldersEnabled =
            Preferences.shared.values.verticalSidebarNestedFolders
        verticalTabsSidebar.foldersVisible = Preferences.shared.values.verticalSidebarFoldersVisible
        verticalTabsSidebar.restoreCollapsedFolders(
            Set(Preferences.shared.values.verticalSidebarCollapsedFolders)
        )
        verticalTabsSidebar.onFoldersVisibleChange = { visible in
            Preferences.shared.update { $0.verticalSidebarFoldersVisible = visible }
        }
        verticalTabsSidebar.onCollapsedFoldersChange = { ids in
            Preferences.shared.update { $0.verticalSidebarCollapsedFolders = ids.sorted() }
        }
        verticalTabsSidebar.autoExpandProjectOnOpen =
            Preferences.shared.values.verticalSidebarAutoExpandProjectOnOpen
        verticalTabsSidebar.showsProjectActivityBadges =
            Preferences.shared.values.verticalSidebarProjectActivityBadges
        verticalTabsSidebar.onClearOpeningOrder = { [weak self] in
            guard let self else { return }
            if let workspace = self.workspace {
                workspace.clearOpeningOrders()
            } else {
                self.openOrder = nil
                OpenDocumentsModel.shared.refresh()
            }
        }
        verticalTabsSidebar.actionPosition = Preferences.shared.values.verticalSidebarRefreshButtonPosition
        verticalTabsSidebar.refreshVisualFeedbackEnabled = Preferences.shared.values.verticalSidebarRefreshVisualFeedback
        verticalTabsSidebar.refreshSoundEnabled = Preferences.shared.values.verticalSidebarRefreshSound
        verticalTabsSidebar.onSortOrderChange = { order in
            Preferences.shared.update { $0.verticalSidebarProjectSort = order }
        }
        verticalTabsSidebar.onDocumentSortOrderChange = { order in
            Preferences.shared.update { $0.verticalSidebarDocumentSort = order }
        }
        secondarySidebar = SecondarySidebarView(styleSheet: activeStyleSheet)
        secondarySidebar.translatesAutoresizingMaskIntoConstraints = false
        secondarySidebar.setExpandedWidth(
            SecondarySidebarView.clampedWidth(Preferences.shared.values.secondarySidebarWidth)
        )
        secondarySidebar.onWidthChange = { [weak self] width, finished in
            guard let self else { return }
            self.secondarySidebarWidthConstraint?.constant = width
            if finished {
                Preferences.shared.update { $0.secondarySidebarWidth = width }
            }
        }
        secondarySidebar.onToggleCollapse = {
            Preferences.shared.update { $0.secondarySidebarCollapsed.toggle() }
        }
        horizontalTabsBar = HorizontalTabsBarView(styleSheet: activeStyleSheet)
        horizontalTabsBar.translatesAutoresizingMaskIntoConstraints = false
        horizontalTabsBar.onSelect = { id in
            DocumentActivationService.shared.activate(id, origin: .horizontalBar)
        }
        horizontalTabsBar.onReorder = { [weak self] id, index in
            guard let self, let workspace = self.workspace,
                  let document = workspace.documents.first(where: { ObjectIdentifier($0) == id })
            else { return }
            _ = workspace.move(document, to: index)
        }
        horizontalTabsBar.onClose = { id in
            DocumentActivationService.shared.close(id)
        }
        contentRow = NSStackView()
        contentRow.orientation = .horizontal
        contentRow.spacing = 0
        contentRow.distribution = .fill
        contentRow.detachesHiddenViews = true
        contentRow.translatesAutoresizingMaskIntoConstraints = false
        // The document row takes the window's remaining height; the floating
        // bar stack above it hugs its transient bars and must not compete for
        // that space when both sidebars collapse to their rails.
        contentRow.setContentHuggingPriority(.defaultLow, for: .vertical)
        contentRow.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        contentRow.addArrangedSubview(verticalTabsSidebar)
        contentRow.addArrangedSubview(documentArea)
        contentRow.addArrangedSubview(secondarySidebar)

        barStack = FloatingBarStackView()
        barStack.orientation = .vertical
        barStack.spacing = 0
        barStack.distribution = .fill
        barStack.alignment = .centerX
        barStack.setContentHuggingPriority(.required, for: .vertical)
        barStack.setContentCompressionResistancePriority(.required, for: .vertical)

        statusBarView = DocumentStatusBarView(styleSheet: activeStyleSheet)
        statusBarView.isVisible = Preferences.shared.values.showStatusBar

        for view in [toolbarGlassBand, barStack, horizontalTabsBar, contentRow, statusBarView] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            rootView.addSubview(view)
        }
        horizontalTabsBarHeight = horizontalTabsBar.heightAnchor.constraint(equalToConstant: 0)
        horizontalTabsBarHeight.isActive = true
        primaryContainer.translatesAutoresizingMaskIntoConstraints = false
        documentArea.addSubview(primaryContainer)
        // Keep transient bars off the very top edge with a 14 pt clearance
        // only while a bar is mounted; an empty stack must not reserve that
        // band between the header and the content row.
        barStack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

        let documentController = NSViewController()
        documentController.view = rootView

        // The document is the only split pane. Inspector sections are floating
        // surfaces now; retaining a collapsed inspector item would leave a
        // second presentation system and keep resize state alive for dead UI.
        let split = NSSplitViewController()
        let document = NSSplitViewItem(viewController: documentController)
        split.addSplitViewItem(document)
        windowSplitController = split
        // A hosted document must not take the shared window while it is still
        // being built: the workspace installs its content when it activates.
        if workspace == nil { window?.contentViewController = split }
        // Layer 3: the split and the floating lane share one window stage.
        // The surface itself is never mounted on the split view.
        installFloatingOverlayHost()
        installFloatingSurfaceRetargeting()

        sidebarWidthConstraint = verticalTabsSidebar.widthAnchor.constraint(
            equalToConstant: verticalTabsSidebar.expandedWidth
        )
        sidebarWidthConstraint.isActive = true
        secondarySidebarWidthConstraint = secondarySidebar.widthAnchor.constraint(
            equalToConstant: secondarySidebar.expandedWidth
        )
        secondarySidebarWidthConstraint.isActive = true
        sidebarHeightConstraint = verticalTabsSidebar.heightAnchor.constraint(
            equalTo: contentRow.heightAnchor
        )
        secondarySidebarHeightConstraint = secondarySidebar.heightAnchor.constraint(
            equalTo: contentRow.heightAnchor
        )
        sidebarHeightConstraint?.isActive = true
        secondarySidebarHeightConstraint?.isActive = true
        NSLayoutConstraint.activate([
            primaryContainer!.leadingAnchor.constraint(equalTo: documentArea.leadingAnchor),
            primaryContainer.trailingAnchor.constraint(equalTo: documentArea.trailingAnchor),
            primaryContainer.topAnchor.constraint(equalTo: documentArea.topAnchor),
            primaryContainer.bottomAnchor.constraint(equalTo: documentArea.bottomAnchor),

            horizontalTabsBar.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            horizontalTabsBar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            horizontalTabsBar.topAnchor.constraint(equalTo: barStack.bottomAnchor),

            contentRow.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            contentRow.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            contentRow.topAnchor.constraint(equalTo: horizontalTabsBar.bottomAnchor),
            contentRow.bottomAnchor.constraint(equalTo: statusBarView.topAnchor),

            // A horizontal stack centres arranged views at their intrinsic
            // height by default; the document and the rail must fill the row.
            documentArea.heightAnchor.constraint(equalTo: contentRow.heightAnchor),

            statusBarView.leadingAnchor.constraint(equalTo: documentArea.leadingAnchor),
            statusBarView.trailingAnchor.constraint(equalTo: documentArea.trailingAnchor),
            statusBarView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            barStack.leadingAnchor.constraint(equalTo: documentArea.leadingAnchor),
            barStack.trailingAnchor.constraint(equalTo: documentArea.trailingAnchor),
            barStack.topAnchor.constraint(equalTo: rootView.safeAreaLayoutGuide.topAnchor),

            toolbarGlassBand.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            toolbarGlassBand.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            toolbarGlassBand.topAnchor.constraint(equalTo: rootView.topAnchor),
            toolbarGlassBand.bottomAnchor.constraint(equalTo: rootView.safeAreaLayoutGuide.topAnchor),
        ])

        NotificationCenter.default.addObserver(
            self, selector: #selector(openDocumentsDidChange),
            name: OpenDocumentsModel.didChange, object: nil
        )
        applyVerticalTabsPreference()
        OpenDocumentsModel.shared.refresh()

        buildToolbar()
    }

    // MARK: Morph chip: Layer 3 container

    /// Builds the window's two drawing lanes without putting glass on the split
    /// view itself. The split controller remains a real child controller, so
    /// AppKit still owns pane layout; the overlay is its sibling in this root.
    private func installFloatingOverlayHost() {
        guard let hostWindow = window, let split = windowSplitController else { return }

        let stage = NSView()
        stage.wantsLayer = false
        let splitView = split.view
        splitView.translatesAutoresizingMaskIntoConstraints = false
        let overlay = FloatingOverlayHostView()
        overlay.wantsLayer = false
        overlay.translatesAutoresizingMaskIntoConstraints = false

        let holder = NSViewController()
        holder.view = stage
        holder.addChild(split)
        floatingOverlayHost = overlay

        if #available(macOS 26.0, *) {
            // Document pixels and floating glass share one native container.
            // The overlay remains inside its content host so AppKit composes
            // NSGlassEffectView against the document below it.
            let glassStage = NSView()
            glassStage.addSubview(splitView)
            glassStage.addSubview(overlay)
            NSLayoutConstraint.activate([
                splitView.leadingAnchor.constraint(equalTo: glassStage.leadingAnchor),
                splitView.trailingAnchor.constraint(equalTo: glassStage.trailingAnchor),
                splitView.topAnchor.constraint(equalTo: glassStage.topAnchor),
                splitView.bottomAnchor.constraint(equalTo: glassStage.bottomAnchor),
                overlay.leadingAnchor.constraint(equalTo: glassStage.leadingAnchor),
                overlay.trailingAnchor.constraint(equalTo: glassStage.trailingAnchor),
                overlay.topAnchor.constraint(equalTo: glassStage.topAnchor),
                overlay.bottomAnchor.constraint(equalTo: glassStage.bottomAnchor),
            ])
            let container = NSGlassEffectContainerView()
            container.translatesAutoresizingMaskIntoConstraints = false
            container.contentView = glassStage
            stage.addSubview(container)
            NSLayoutConstraint.activate([
                container.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
                container.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
                container.topAnchor.constraint(equalTo: stage.topAnchor),
                container.bottomAnchor.constraint(equalTo: stage.bottomAnchor),
            ])
        } else {
            stage.addSubview(splitView)
            stage.addSubview(overlay)
            NSLayoutConstraint.activate([
                splitView.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
                splitView.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
                splitView.topAnchor.constraint(equalTo: stage.topAnchor),
                splitView.bottomAnchor.constraint(equalTo: stage.bottomAnchor),
                overlay.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
                overlay.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
                overlay.topAnchor.constraint(equalTo: stage.topAnchor),
                overlay.bottomAnchor.constraint(equalTo: stage.bottomAnchor),
            ])
        }
        hostedContentViewController = holder
        // A hosted document waits for its workspace to install it; a standalone
        // one is its own window's content.
        if workspace == nil { hostWindow.contentViewController = holder }
    }

    /// Keep the real floating surface fitted while its window resizes.
    private func installFloatingSurfaceRetargeting() {
        guard window != nil else { return }
        floatingResizeToken = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refitFloatingSurface()
            }
        }
    }

    private func buildToolbar() {
        // Keep the document switch in the optical centre with explicit flexible
        // spaces. AppKit then owns hit testing and the layout stays stable when
        // a toolbar item is hidden or the window gets narrower.
        let toolbar = NSToolbar(identifier: "DownrightToolbar.v11")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.sizeMode = .regular
        toolbar.centeredItemIdentifier = Self.modeItem
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        toolbar.isVisible = true
        documentToolbar = toolbar
        if workspace == nil {
            window?.toolbar = toolbar
            window?.toolbarStyle = .unified
        }
        // The identity item *is* the title, so AppKit must not draw a second
        // one behind it.  This used to be set from inside the item factory,
        // which meant the window's title visibility depended on when the
        // toolbar happened to build its views — and a toolbar rebuild after a
        // full-screen transition could leave the two fighting.
        if workspace == nil { window?.titleVisibility = .hidden }
    }

    private func wireDocument() {
        let session = beginInterfaceSession()
        pathResolution.bindSurface { [weak self] update in
            guard let self, self.hasLoadedInterface else { return }
            switch update {
            case .resolutionsWarmed:
                self.refreshPathExistenceAfterWarm()
            }
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(projectFindSelectionAcrossEdit(_:)),
            name: NSTextStorage.willProcessEditingNotification, object: markdownDocument.storage
        )
        markdownDocument.onWillApplyEdits = session.callback(owner: self) { controller, edits in
            for pane in controller.documentPanes {
                pane.textView.prepareForExternalDocumentEdits(edits)
            }
        }
        markdownDocument.onReparse = session.callback(owner: self) { controller, parsed, dirty in
            guard let primary = controller.primaryContainer else { return }
            if controller.splitContainer != nil {
                for pane in controller.documentPanes { pane.textView.prepareForSharedDocumentUpdate() }
            }
            controller.stageCitationResolutionForReparse()
            primary.textView.update(document: parsed, dirty: dirty)
            controller.splitContainer?.textView.update(document: parsed, dirty: dirty)
            controller.synchronizePanes(from: primary.textView)
            controller.refreshCitationResolution()
            if controller.pathResolution.resolvesPathTokens {
                controller.pathResolution.warm(parsed.pathTokens.map(\.token))
            } else if controller.pathResolution.isClearingDisabledState {
                controller.clearDisabledPathState()
            }
            controller.scheduleDerivedUIRefresh()
            controller.scheduleFindRefresh()
        }
        markdownDocument.onParseActivity = session.callback(owner: self) { controller, busy in
            busy ? controller.activityIndicator.begin() : controller.activityIndicator.end()
        }
        markdownDocument.onExternalEvent = session.callback(owner: self) { controller, event in
            controller.handleExternalEvent(event)
        }
        markdownDocument.onSourceEdit = session.callback(owner: self) { controller in
            controller.scheduleAutosave()
        }
        markdownDocument.onDirtyChanged = session.callback(owner: self) { controller, dirty in
            controller.window?.isDocumentEdited = dirty
            if dirty { controller.scheduleAutosave() }
        }
        markdownDocument.onPresentationStateChanged = session.callback(owner: self) { controller, state in
            controller.toolbarDocumentIdentityView?.documentState = state
            controller.conflictBar?.canTakeTheirs = state.externalReadFailure == nil
        }
        markdownDocument.onWillApplyUndoRedo = session.callback(owner: self) { controller in
            for pane in controller.documentPanes {
                pane.textView.preserveViewportAcrossUndoRedo()
            }
            // Undoing a tick or a drag reshapes the list the same way the
            // forward edit did.
            controller.refitFloatingSurfaceAfterContentChange()
        }
        markdownDocument.onSaveFailure = session.callback(owner: self) { controller, error in
            controller.presentSaveError(error)
        }
        // The reading position belongs to whichever pane the reader is in, not
        // always the primary one — in split view the anchor used to be captured
        // from and restored to the other pane.
        markdownDocument.currentTopOffsetProvider = { [weak self, weak session] in
            guard let self, let session, session.isActive, self.hasLoadedInterface else { return nil }
            return self.containerTextView.topVisibleOffset
        }
        markdownDocument.prepareForExternalReplacement = { [weak self, weak session] positions in
            guard let self, let session, session.isActive, self.hasLoadedInterface else { return {} }
            let restores: [() -> Void] = self.documentPanes.map { pane in
                let view = pane.textView
                let ranges = view.sourceSelectedRanges.map(positions.range)
                var anchor = view.captureViewportAnchor()
                anchor.offset = positions.offset(anchor.offset)
                return { [weak view] in
                    view?.setSourceSelectedRanges(ranges, preservingEditCaret: true)
                    view?.preserveReadingPositionOnNextUpdate(anchor)
                }
            }
            return { restores.forEach { $0() } }
        }
        markdownDocument.onExternalWriteActivity = session.callback(owner: self) { controller, busy in
            busy ? controller.activityIndicator.begin() : controller.activityIndicator.end()
        }
        markdownDocument.onFileRenamed = session.callback(owner: self) { controller, newURL in
            controller.adoptRenamedFile(newURL)
        }
        markdownDocument.changes.onChange = session.callback(owner: self) { controller in
            controller.refreshChangeDecorations()
            controller.notePresentationStateChanged()
            OpenDocumentsModel.shared.refresh()
        }
    }

    private func refreshPathExistenceAfterWarm() {
        guard hasLoadedInterface, let primary = primaryContainer else { return }
        // Split panes share attributed storage. One bounded refresh updates
        // both without duplicating the attribute walk.
        for pane in documentPanes {
            pane.textView.invalidatePathExistenceCache()
        }
        primary.textView.refreshPathExistence()
        splitContainer?.textView.needsDisplay = true
    }

    private func observeTheme() {
        themeObservation = ThemeStore.shared.observe { [weak self] _ in
            self?.refreshThemeResolution()
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(preferencesDidChange),
            name: Preferences.didChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(accessibilityDisplayOptionsDidChange),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
    }

    /// Re-resolves the theme from the one central source for this window's
    /// current appearance.
    ///
    /// A document used to keep the style sheet it was created with, so
    /// activating one that was opened under the other appearance flipped the
    /// whole window between light and dark.  Nothing document-specific belongs
    /// in this value: it is always ThemeStore + the window's appearance + the
    /// app-wide reader settings.
    func resolvedTheme(for appearance: NSAppearance) -> Theme {
        let name = Preferences.shared.themeName(for: appearance)
        return ThemeStore.shared.themes.first { $0.name == name }
            ?? ThemeStore.shared.current
    }

    func refreshThemeResolution() {
        guard let window else { return }
        PerformanceTrace.span("ui.theme", "resolve") {
            window.applyThemeAppearance(for: ThemeStore.shared.current)
            let theme = resolvedTheme(for: window.effectiveAppearance)
            let resolved = makeStyleSheet(
                theme: theme,
                appearance: window.effectiveAppearance
            )
            guard resolved != activeStyleSheet else { return }
            activeStyleSheet = resolved
            applyStyleSheet()
        }
    }

    @objc private func accessibilityDisplayOptionsDidChange() {
        refreshThemeResolution()
    }

    @objc private func openDocumentsDidChange() {
        updateTabSurfaces()
    }

    /// Only the surface the placement shows carries rows. A hidden strip with
    /// one chip per document still reports their combined fitting width, and
    /// AppKit sizes the window to the content when a document is installed —
    /// which is how a window grew to the sum of its tabs.
    private func updateTabSurfaces() {
        let items = OpenDocumentsModel.shared.items
        let vertical = Preferences.shared.values.tabPlacement.isVertical
        if let sidebar = verticalTabsSidebar {
            let desired = vertical ? items : []
            if sidebar.items != desired { sidebar.update(items: desired) }
        }
        if let horizontal = horizontalTabsBar {
            let desired = vertical ? [] : items
            if horizontal.items != desired { horizontal.update(items: desired) }
        }
    }

    /// First press opts into the vertical surface and expands it; later presses
    /// collapse and expand the rail. The placement (which side, or horizontal)
    /// belongs to the one Settings value, not to this button.
    func toggleVerticalTabs() {
        if Preferences.shared.values.tabPlacement.isVertical {
            Preferences.shared.update { $0.verticalTabsCollapsed.toggle() }
        } else {
            Preferences.shared.update {
                $0.tabPlacement = .verticalLeading
                $0.verticalTabsCollapsed = false
            }
        }
    }

    /// Toggles the sidebar on a physical side (left or right of the document).
    /// With two sidebars enabled each button controls whatever occupies its
    /// side; with a single sidebar, the side without one opens the secondary
    /// sidebar so the documents sidebar can stay where the reader placed it.
    func toggleSidebar(on side: VerticalTabsPosition) {
        let values = Preferences.shared.values
        let opening = !sidebarIsShowing(
            on: side,
            vertical: values.tabPlacement.isVertical,
            openSide: values.secondSidebarEnabled
                ? values.openDocumentsSidebarPosition
                : values.tabPlacement.sidebarPosition,
            values: values
        )
        PerformanceTrace.span(
            "ui.sidebar", "toggle",
            metadata: ["side": side.rawValue, "opening": opening ? "true" : "false"]
        ) {
            guard values.tabPlacement.isVertical else {
                Preferences.shared.update {
                    $0.tabPlacement = side == .left ? .verticalLeading : .verticalTrailing
                    $0.verticalTabsCollapsed = false
                }
                return
            }
            if let surface = sidebarSurface(on: side, values: values) {
                switch surface {
                case .openDocuments:
                    Preferences.shared.update { $0.verticalTabsCollapsed.toggle() }
                case .secondary:
                    Preferences.shared.update { $0.secondarySidebarCollapsed.toggle() }
                }
                return
            }
            // A single sidebar lives on the opposite side. Open an empty second
            // sidebar on the requested side while keeping documents where they are.
            Preferences.shared.update {
                $0.secondSidebarEnabled = true
                $0.openDocumentsSidebarPosition = side == .left ? .right : .left
                $0.secondarySidebarCollapsed = false
            }
        }
    }

    private enum SidebarSurface {
        case openDocuments
        case secondary
    }

    private func sidebarSurface(
        on side: VerticalTabsPosition,
        values: Preferences.Values
    ) -> SidebarSurface? {
        guard values.tabPlacement.isVertical else { return nil }
        if values.secondSidebarEnabled {
            return values.openDocumentsSidebarPosition == side ? .openDocuments : .secondary
        }
        return values.tabPlacement.sidebarPosition == side ? .openDocuments : nil
    }

    func refreshSidebarToggleButtons() {
        let values = Preferences.shared.values
        let vertical = values.tabPlacement.isVertical
        let openSide: VerticalTabsPosition = values.secondSidebarEnabled
            ? values.openDocumentsSidebarPosition
            : values.tabPlacement.sidebarPosition
        toolbarLeftSidebarButton?.styleSheet = activeStyleSheet
        toolbarRightSidebarButton?.styleSheet = activeStyleSheet
        toolbarLeftSidebarButton?.isOn = sidebarIsShowing(on: .left, vertical: vertical, openSide: openSide, values: values)
        toolbarRightSidebarButton?.isOn = sidebarIsShowing(on: .right, vertical: vertical, openSide: openSide, values: values)
    }

    private func sidebarIsShowing(
        on side: VerticalTabsPosition,
        vertical: Bool,
        openSide: VerticalTabsPosition,
        values: Preferences.Values
    ) -> Bool {
        guard vertical else { return false }
        if openSide == side {
            return !effectiveSidebarCollapsed
        }
        guard values.secondSidebarEnabled else { return false }
        return !effectiveSecondarySidebarCollapsed
    }

    /// Collapses the sidebar while the window is too narrow to hold it, and
    /// expands it again on the way back.
    ///
    /// The alternative — a 780 pt minimum window — turned "make the window
    /// narrower" into "you cannot", which is a hard stop in split screen and on
    /// a small display.
    private func updateSidebarForWindowWidth() {
        guard Preferences.shared.values.tabPlacement.isVertical, verticalTabsSidebar != nil else {
            guard sidebarCollapsedForWidth else { return }
            sidebarCollapsedForWidth = false
            applyVerticalTabsPreference()
            return
        }
        let width = window?.contentLayoutRect.width ?? window?.frame.width ?? 0
        guard width > 0 else { return }
        let secondaryExtra: CGFloat = Preferences.shared.values.secondSidebarEnabled
            ? SecondarySidebarView.clampedWidth(Preferences.shared.values.secondarySidebarWidth)
            : 0
        let shouldCollapse = sidebarCollapsedForWidth
            ? width < Self.sidebarAutoExpandWidth + secondaryExtra
            : width < Self.sidebarAutoCollapseWidth + secondaryExtra
        guard shouldCollapse != sidebarCollapsedForWidth else { return }
        sidebarCollapsedForWidth = shouldCollapse
        AppLog.write(
            .debug,
            "layout",
            "sidebar auto-\(shouldCollapse ? "collapsed" : "expanded") at content width \(Int(width))"
        )
        applyVerticalTabsPreference()
    }

    /// Installs/removes and reflows the vertical tab sidebar. This is chrome,
    /// not a panel: the document keeps its own view and only loses width.
    func applyVerticalTabsPreference() {
        guard let sidebar = verticalTabsSidebar, let secondary = secondarySidebar,
              let contentRow, sidebarWidthConstraint != nil,
              secondarySidebarWidthConstraint != nil
        else { return }
        let values = Preferences.shared.values
        let configuration = SidebarConfiguration(
            tabPlacement: values.tabPlacement,
            verticalTabsCollapsed: values.verticalTabsCollapsed,
            verticalTabsSidebarWidth: values.verticalTabsSidebarWidth,
            secondSidebarEnabled: values.secondSidebarEnabled,
            openDocumentsSidebarPosition: values.openDocumentsSidebarPosition,
            secondarySidebarCollapsed: values.secondarySidebarCollapsed,
            secondarySidebarWidth: values.secondarySidebarWidth,
            sidebarWidgets: values.sidebarWidgets,
            groupVerticalTabsByProject: values.groupVerticalTabsByProject,
            verticalSidebarProjectSort: values.verticalSidebarProjectSort,
            verticalSidebarDocumentSort: values.verticalSidebarDocumentSort,
            verticalSidebarCollapsedSections: values.verticalSidebarCollapsedSections,
            verticalSidebarNestedFolders: values.verticalSidebarNestedFolders,
            verticalSidebarFoldersVisible: values.verticalSidebarFoldersVisible,
            verticalSidebarCollapsedFolders: values.verticalSidebarCollapsedFolders,
            verticalSidebarAutoExpandProjectOnOpen: values.verticalSidebarAutoExpandProjectOnOpen,
            verticalSidebarProjectActivityBadges: values.verticalSidebarProjectActivityBadges,
            verticalSidebarRefreshAfterTimer: values.verticalSidebarRefreshAfterTimer,
            verticalSidebarRefreshIntervalSeconds: values.verticalSidebarRefreshIntervalSeconds,
            verticalSidebarRefreshButtonPosition: values.verticalSidebarRefreshButtonPosition,
            verticalSidebarRefreshVisualFeedback: values.verticalSidebarRefreshVisualFeedback,
            verticalSidebarRefreshSound: values.verticalSidebarRefreshSound,
            sidebarCollapsedForWidth: sidebarCollapsedForWidth,
            collapseStrategyID: sidebarCollapseStrategy.id
        )
        guard configuration != lastSidebarConfiguration else { return }
        let previous = lastSidebarConfiguration
        lastSidebarConfiguration = configuration
        PerformanceTrace.span("ui.sidebar", "apply") {
            applyVerticalTabsPreferenceBody(
                sidebar: sidebar, secondary: secondary, contentRow: contentRow,
                values: values, previous: previous
            )
        }
    }

    private func applyVerticalTabsPreferenceBody(
        sidebar: VerticalTabsSidebarView,
        secondary: SecondarySidebarView,
        contentRow: NSStackView,
        values: Preferences.Values,
        previous: SidebarConfiguration?
    ) {
        let placement = values.tabPlacement
        let vertical = placement.isVertical
        let showSecond = vertical && values.secondSidebarEnabled
        let openSide: VerticalTabsPosition = showSecond
            ? values.openDocumentsSidebarPosition
            : placement.sidebarPosition
        AppLog.write(
            .debug,
            "layout",
            "tabs placement=\(placement.rawValue) collapsed=\(values.verticalTabsCollapsed)"
                + " second=\(showSecond) openSide=\(openSide.rawValue)"
                + " rows=\(OpenDocumentsModel.shared.items.count)"
        )
        let collapseStrategy = sidebarCollapseStrategy
        sidebar.collapseStrategy = collapseStrategy
        secondary.collapseStrategy = collapseStrategy
        sidebar.position = openSide
        sidebar.isCollapsed = effectiveSidebarCollapsed
        let sidebarHidden = !vertical
            || (effectiveSidebarCollapsed && collapseStrategy.hidesSidebarWhenCollapsed)
        if sidebar.isHidden != sidebarHidden { sidebar.isHidden = sidebarHidden }
        sidebar.groupsByProject = values.groupVerticalTabsByProject
        sidebar.projectSortOrder = values.verticalSidebarProjectSort
        sidebar.documentSortOrder = values.verticalSidebarDocumentSort
        sidebar.restoreCollapsedSections(Set(values.verticalSidebarCollapsedSections))
        sidebar.nestedFoldersEnabled = values.verticalSidebarNestedFolders
        sidebar.foldersVisible = values.verticalSidebarFoldersVisible
        sidebar.restoreCollapsedFolders(Set(values.verticalSidebarCollapsedFolders))
        sidebar.autoExpandProjectOnOpen = values.verticalSidebarAutoExpandProjectOnOpen
        sidebar.showsProjectActivityBadges = values.verticalSidebarProjectActivityBadges
        sidebar.actionPosition = values.verticalSidebarRefreshButtonPosition
        sidebar.refreshVisualFeedbackEnabled = values.verticalSidebarRefreshVisualFeedback
        sidebar.refreshSoundEnabled = values.verticalSidebarRefreshSound
        let timerSettingsChanged = previous == nil
            || previous?.groupVerticalTabsByProject != values.groupVerticalTabsByProject
            || previous?.verticalSidebarRefreshAfterTimer != values.verticalSidebarRefreshAfterTimer
            || previous?.verticalSidebarRefreshIntervalSeconds
                != values.verticalSidebarRefreshIntervalSeconds
        if timerSettingsChanged { configureProjectRefresh() }
        sidebar.setExpandedWidth(
            VerticalTabsSidebarView.clampedWidth(values.verticalTabsSidebarWidth)
        )
        // Optional: a resize can arrive while `buildInterface` is still
        // creating this constraint, and a nil here used to crash the window.
        let sidebarWidth: CGFloat = vertical
            ? (effectiveSidebarCollapsed ? sidebar.preferredWidth : sidebar.expandedWidth)
            : 0
        if sidebarWidthConstraint?.constant != sidebarWidth {
            sidebarWidthConstraint?.constant = sidebarWidth
        }
        let secondarySide: VerticalTabsPosition = openSide == .left ? .right : .left
        secondary.position = secondarySide
        secondary.isCollapsed = effectiveSecondarySidebarCollapsed
        let secondaryHidden = !showSecond
            || (effectiveSecondarySidebarCollapsed && collapseStrategy.hidesSidebarWhenCollapsed)
        if secondary.isHidden != secondaryHidden { secondary.isHidden = secondaryHidden }
        secondary.setExpandedWidth(
            SecondarySidebarView.clampedWidth(values.secondarySidebarWidth)
        )
        let secondaryWidth: CGFloat = showSecond
            ? (effectiveSecondarySidebarCollapsed ? secondary.preferredWidth : secondary.expandedWidth)
            : 0
        if secondarySidebarWidthConstraint?.constant != secondaryWidth {
            secondarySidebarWidthConstraint?.constant = secondaryWidth
        }
        let widgetSettings = SidebarWidgetPreferences.resolved(values.sidebarWidgets)
        PerformanceTrace.span("ui.sidebar", "widgets") {
            sidebar.configureWidgets(side: openSide, settings: widgetSettings)
            secondary.configureWidgets(side: secondarySide, settings: widgetSettings)
        }
        // The sidebar no longer dictates the floor: below its own threshold it
        // collapses to the rail, so the window can be half a laptop screen wide.
        if window?.minSize != NSSize(width: 520, height: 400) {
            window?.minSize = NSSize(width: 520, height: 400)
        }
        let arrangement: SidebarRowArrangement = !vertical
            ? .horizontal
            : (showSecond ? .second(openSide: openSide) : .single(placement.sidebarPosition))
        if sidebarRowArrangement != arrangement {
            sidebarRowArrangement = arrangement
            applySidebarRowArrangement(
                arrangement, sidebar: sidebar, secondary: secondary, contentRow: contentRow
            )
        }
        refreshSidebarToggleButtons()
        if horizontalTabsBar?.isHidden != vertical { horizontalTabsBar?.isHidden = vertical }
        let horizontalHeight: CGFloat = vertical ? 0 : 32
        if horizontalTabsBarHeight?.constant != horizontalHeight {
            horizontalTabsBarHeight?.constant = horizontalHeight
        }
        PerformanceTrace.span("ui.sidebar", "tabs") {
            updateTabSurfaces()
        }
        if previous == nil || previous?.tabPlacement != values.tabPlacement {
            window?.toolbar?.validateVisibleItems()
        }
    }

    private func applySidebarRowArrangement(
        _ arrangement: SidebarRowArrangement,
        sidebar: VerticalTabsSidebarView,
        secondary: SecondarySidebarView,
        contentRow: NSStackView
    ) {
        sidebarHeightConstraint?.isActive = false
        secondarySidebarHeightConstraint?.isActive = false
        if sidebar.superview === contentRow {
            contentRow.removeArrangedSubview(sidebar)
            sidebar.removeFromSuperview()
        }
        if secondary.superview === contentRow {
            contentRow.removeArrangedSubview(secondary)
            secondary.removeFromSuperview()
        }
        switch arrangement {
        case .horizontal:
            break
        case .single(let placement):
            let index = placement == .left ? 0 : contentRow.arrangedSubviews.count
            contentRow.insertArrangedSubview(sidebar, at: index)
            sidebarHeightConstraint?.isActive = true
        case .second(let openSide):
            if openSide == .left {
                contentRow.insertArrangedSubview(sidebar, at: 0)
                contentRow.addArrangedSubview(secondary)
            } else {
                contentRow.insertArrangedSubview(secondary, at: 0)
                contentRow.addArrangedSubview(sidebar)
            }
            sidebarHeightConstraint?.isActive = true
            secondarySidebarHeightConstraint?.isActive = true
        }
    }

    /// Schedules the optional periodic project re-scan. The manual Refresh
    /// button and the focus refresh are independent of this timer.
    private func configureProjectRefresh() {
        projectRefreshTimer?.invalidate()
        projectRefreshTimer = nil
        let values = Preferences.shared.values
        guard values.groupVerticalTabsByProject,
              values.verticalSidebarRefreshAfterTimer
        else { return }
        let interval = TimeInterval(max(5, values.verticalSidebarRefreshIntervalSeconds))
        projectRefreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) {
            [weak self] _ in
            MainActor.assumeIsolated {
                self?.verticalTabsSidebar?.reloadProjects(withFeedback: false)
            }
        }
    }

#if DEBUG
    var projectRefreshTimerForTesting: Timer? { projectRefreshTimer }
    var auxiliaryWindowsForTesting: [NSWindowController] { auxiliaryWindows }
#endif

    @objc private func preferencesDidChange() {
        PerformanceTrace.span("ui.window", "preferences") {
            applyVerticalTabsPreference()
            updateSidebarForWindowWidth()
            refreshThemeResolution()
            refreshAppearanceButton()
            applyRenderConfiguration()
            applyFocusMode(Preferences.shared.values.focusMode, animated: true)
            applyStatusBarPreference()
            rebuildSiblingScannerIfFoldersChanged()
            syncPathResolutionPreference()
            refreshCitationResolution()
        }
    }

    private func syncPathResolutionPreference() {
        let changed = pathResolution.setEnabled(Preferences.shared.values.resolvePathTokens)
        if changed {
            refreshPathResolutionPreference()
        }
    }

    private func refreshPathResolutionPreference() {
        pathResolution.invalidateCache()
        for pane in documentPanes {
            pane.textView.invalidatePathExistenceCache()
        }
        guard pathResolution.resolvesPathTokens else {
            // The delegate returns neutral/exists while disabled, so this
            // bounded pass removes any missing-path underline without I/O.
            pathResolution.beginClearingDisabledState()
            clearDisabledPathState()
            return
        }
        pathResolution.cancelClearingDisabledState()
        pathResolution.warm(markdownDocument.parsed.pathTokens.map(\.token))
    }

    private func clearDisabledPathState() {
        guard !pathResolution.resolvesPathTokens else {
            pathResolution.cancelClearingDisabledState()
            return
        }
        for pane in documentPanes {
            pane.textView.invalidatePathExistenceCache()
        }
        primaryContainer.textView.refreshPathExistence { [weak self] in
            guard let self, self.hasLoadedInterface,
                  !self.pathResolution.resolvesPathTokens else { return }
            self.pathResolution.cancelClearingDisabledState()
            self.splitContainer?.textView.needsDisplay = true
        }
    }

    /// The status bar is opt-in (DESIGN.md's "Avoid" list names a permanent
    /// one), so its visibility follows the preference rather than the window's
    /// existence.  Hidden it also gives back its height, because
    /// `intrinsicContentSize` reports zero — the document simply extends to the
    /// window edge instead of leaving a blank strip.
    func applyStatusBarPreference() {
        statusBarView.isVisible = Preferences.shared.values.showStatusBar
    }

    /// A rename is an identity change, not content to reconcile: the bytes are
    /// the same, the path is not.  Following it keeps history, path resolution
    /// and the sibling list pointing at the file the reader is actually in.
    private func adoptRenamedFile(_ newURL: URL) {
        if isActiveDocument {
            applyWindowIdentity(
                title: newURL.lastPathComponent,
                subtitle: newURL.deletingLastPathComponent().lastPathComponent,
                url: newURL
            )
        }
        configureLocalAssetAccess(for: primaryContainer.textView, documentURL: newURL)
        if let splitContainer {
            configureLocalAssetAccess(for: splitContainer.textView, documentURL: newURL)
        }
        pathResolution.documentRenamed(to: newURL)
        scanner = SiblingScanner(
            documentURL: newURL,
            extraDirectories: Preferences.shared.values.siblingScanDirectories
        )
        dismissConflictBar()
        showChangeSummary("Renamed to \(newURL.lastPathComponent)")
    }

    /// The scanner is otherwise built only in `open(_:mode:)`, so editing the
    /// extra-folder list in Settings appeared to do nothing until the document
    /// was reopened.
    private func rebuildSiblingScannerIfFoldersChanged() {
        let folders = Preferences.shared.values.siblingScanDirectories
        guard let url = markdownDocument.url, scanner?.extraDirectories != folders else { return }
        scanner = SiblingScanner(documentURL: url, extraDirectories: folders)
    }

    func applyStyleSheet() {
        PerformanceTrace.span("ui.theme", "apply") {
            primaryContainer.styleSheet = activeStyleSheet
            splitContainer?.styleSheet = activeStyleSheet
            verticalTabsSidebar?.styleSheet = activeStyleSheet
            secondarySidebar?.styleSheet = activeStyleSheet
            horizontalTabsBar?.styleSheet = activeStyleSheet
            splitViewContainer?.styleSheet = activeStyleSheet
            breadcrumbView.styleSheet = activeStyleSheet
            densityGutterView.styleSheet = activeStyleSheet
            statusBarView.styleSheet = activeStyleSheet
            progressRing.styleSheet = activeStyleSheet
            taskPanel?.styleSheet = activeStyleSheet
            floatingSurface?.styleSheet = activeStyleSheet
            floatingPanelWindow?.appearance = ChromeGlass.materialAppearance(activeStyleSheet)
            findBar?.styleSheet = activeStyleSheet
            searchInspector?.styleSheet = activeStyleSheet
            historyInspector?.styleSheet = activeStyleSheet
            conflictBar?.styleSheet = activeStyleSheet
            changeSummaryBar?.styleSheet = activeStyleSheet
            searchResults?.styleSheet = activeStyleSheet
            frontMatterEditor?.styleSheet = activeStyleSheet
            assetDoctorPanel?.styleSheet = activeStyleSheet
            // The inspector header is chrome like any other panel's; it never
            // followed the theme before because nothing assigned it one.
            inspectorHost?.styleSheet = activeStyleSheet
            (rootView as? DocumentRootView)?.backgroundColor = activeStyleSheet.background
            toolbarGlassBand?.styleSheet = activeStyleSheet
            toolbarPresentationControl?.styleSheet = activeStyleSheet
            toolbarOverflowButton?.styleSheet = activeStyleSheet
            window?.backgroundColor = activeStyleSheet.background
            refreshToolbarSelectionState()
            applyRenderConfiguration()
        }
    }

    private func applyRenderConfiguration() {
        let configuration = renderConfiguration
        for pane in documentPanes where pane.textView.configuration != configuration {
            pane.textView.configuration = configuration
        }
    }

    // MARK: - Modes (§3.2)

    func applyMode(_ newMode: RenderMode) {
        let newMode = newMode.normalizedForEditing
        mode = newMode
        for pane in documentPanes where pane.textView.mode != newMode {
            if !activeStyleSheet.reduceMotion, pane.textView.window != nil {
                pane.textView.wantsLayer = true
                pane.textView.layer?.removeAnimation(forKey: "mode-crossfade")
                let transition = CATransition()
                transition.type = .fade
                transition.duration = Motion.standard
                transition.timingFunction = Motion.timing(.decelerate)
                pane.textView.layer?.add(transition, forKey: "mode-crossfade")
            }
            pane.textView.mode = newMode
        }
        // Never persist a transient raw-source presentation.
        markdownDocument.state.mode = .live
        refreshSourceFocusToolbar()
        window?.toolbar?.validateVisibleItems()
    }

    var documentPanes: [MarkdownContainerView] {
        [primaryContainer, splitContainer].compactMap { $0 }
    }

    /// Share document presentation state without making one pane's caret or
    /// camera overwrite the other pane's. Split panes are two editors over one
    /// buffer; selection and scroll are local interaction state.
    func synchronizePanes(
        from source: MarkdownTextView,
        selection: Bool = false,
        viewport: Bool = false
    ) {
        guard splitContainer != nil, !isSynchronizingPanes else { return }
        isSynchronizingPanes = true
        defer { isSynchronizingPanes = false }

        let sharedSelection = selection ? source.sourceSelectedRanges : nil
        let sharedScrollOffset = viewport ? source.topVisibleOffset : nil
        for pane in documentPanes where pane.textView !== source {
            let textView = pane.textView
            if textView.configuration != source.configuration { textView.configuration = source.configuration }
            if textView.mode != source.mode { textView.mode = source.mode }
            if textView.zoomLevel != source.zoomLevel { textView.zoomLevel = source.zoomLevel }
            if textView.foldedHeadingSlugs != source.foldedHeadingSlugs {
                textView.foldedHeadingSlugs = source.foldedHeadingSlugs
            }
            if textView.sourceFocus != source.sourceFocus {
                switch source.sourceFocus {
                case .none:
                    textView.clearSourceFocus()
                case .document:
                    textView.focusEntireSource()
                case .scoped(let range):
                    textView.focusSource(in: range)
                }
            }
            if let sharedSelection {
                textView.setSourceSelectedRanges(sharedSelection)
            }
            if let sharedScrollOffset {
                textView.scroll(toOffset: sharedScrollOffset, position: .top, animated: false)
            }
        }
        markdownDocument.state.zoomLevel = source.zoomLevel
        markdownDocument.state.foldedHeadings = source.foldedHeadingSlugs
        notePresentationStateChanged()
    }

    func setSharedZoom(_ level: ZoomLevel) {
        let source = containerTextView
        source.zoomLevel = level
        synchronizePanes(from: source)
        markdownDocument.state.zoomLevel = level
        breadcrumbView.zoomLevel = level
        notePresentationStateChanged()
        announceTransientStatus(zoomAnnouncement(level))
    }

    private func zoomAnnouncement(_ level: ZoomLevel) -> String {
        switch level {
        case .h1: return L10n.tr("Top level — top-level headings")
        case .h2: return L10n.tr("Two levels — headings through level two")
        case .headings: return L10n.tr("Headings — all headings")
        case .skeleton: return L10n.tr("Skeleton — headings, first sentences, artifacts")
        case .everything: return L10n.tr("Everything — all content visible")
        }
    }

    func setSharedFolds(_ folded: Set<String>, from source: MarkdownTextView? = nil) {
        let source = source ?? containerTextView
        source.foldedHeadingSlugs = folded
        synchronizePanes(from: source)
        markdownDocument.state.foldedHeadings = folded
        notePresentationStateChanged()
    }

    // MARK: - Derived UI

    func scheduleDerivedUIRefresh(immediate: Bool = false) {
        derivedUIRefreshWorkItem?.cancel()
        if immediate {
            refreshDerivedUI()
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.refreshDerivedUI() }
        derivedUIRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private func scheduleFindRefresh() {
        guard let bar = visibleFindBar else {
            clearFindHighlights()
            return
        }
        guard !currentFindQuery.isEmpty, findQueryWorkItem == nil else { return }
        findRefreshWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self, weak bar] in
            guard let self, let bar, self.visibleFindBar === bar else { return }
            self.findRefreshWorkItem = nil
            guard self.findQueryWorkItem == nil else { return }
            self.updateFindSession(
                self.currentFindQuery.resolvingScope(self.findSelectionScope),
                preservingCurrentMatch: true
            )
            self.presentFindResults(revealingMatches: false)
        }
        findRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: work)
    }

    /// Find-as-you-type path.  Each keystroke currently re-runs a fresh
    /// regular-expression match over the whole document synchronously on the
    /// main thread; coalescing them into one run per idle tick makes typing in
    /// the search field cheap instead of O(document) per character.
    func scheduleFindQuery(_ query: FindQuery, from bar: FindBarView) {
        guard visibleFindBar === bar else { return }
        cancelFindWork()
        stageSiblingSearch(for: query)
        guard !query.isEmpty else {
            runFind(query)  // clearing the field must take effect immediately
            return
        }
        let revision = markdownDocument.revision
        let work = DispatchWorkItem { [weak self, weak bar] in
            guard let self, let bar, self.visibleFindBar === bar else { return }
            self.findQueryWorkItem = nil
            self.runFind(
                query.resolvingScope(self.findSelectionScope),
                scrollToMatch: self.markdownDocument.revision == revision
            )
        }
        findQueryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    private func cancelFindWork() {
        findRefreshWorkItem?.cancel()
        findRefreshWorkItem = nil
        findQueryWorkItem?.cancel()
        findQueryWorkItem = nil
    }

    // MARK: - Autosave

    /// Schedules a save after a brief idle period when the document is dirty
    /// and autosave is enabled.  Repeated edits reset the timer, so a rapid
    /// typing burst produces one save, not one per keystroke.
    private func scheduleAutosave() {
        // Only fresh source edits (or the first dirty transition) schedule a
        // save. A previous Discard decision covered the buffer as it
        // existed then; new edits are new work and re-arm implicit saves.
        implicitSaveSuppressed = false
        guard Preferences.shared.values.autosaveEnabled,
              markdownDocument.url != nil else { return }
        autosaveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.markdownDocument.isDirty,
                  !self.implicitSaveSuppressed else { return }
            _ = self.saveDocument()
        }
        autosaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    func refreshDerivedUI() {
        let parsed = markdownDocument.parsed
        let source = containerTextView
        let metrics = sectionMetrics(for: parsed)
        if let taskPanel, isTaskPanelFloating {
            taskPanel.update(tasks: parsed.tasks, headings: parsed.headings)
            refitFloatingSurface()
        }
        frontMatterEditor?.document = parsed
        if let assetDoctorPanel { configureAssetDoctor(assetDoctorPanel) }
        refreshDocumentLensIfVisible()
        refreshDiagnosticsPanels()
        refreshVisualDebuggerIfVisible()
        refreshReviewPanelIfVisible()
        verticalTabsSidebar?.widgetHost.refreshWidgets()
        secondarySidebar?.widgetHost.refreshWidgets()
        let completedTasks = parsed.tasks.reduce(into: 0) { count, task in
            if task.isChecked { count += 1 }
        }
        progressRing.progress = (done: completedTasks, total: parsed.tasks.count)
        refreshToolbarSelectionState()

        // Path existence is stable across local edits; wipe only on external
        // writes and document hops (see handleExternalEvent / open).
        refreshDensityBands(metrics: metrics)
        lastBreadcrumbHeadingIndex = .min
        refreshBreadcrumb()
        let persistedZoom = markdownDocument.state.zoomLevel
        let persistedFolds = markdownDocument.state.foldedHeadings
        markdownDocument.state.zoomLevel = source.zoomLevel
        markdownDocument.state.foldedHeadings = source.foldedHeadingSlugs
        if persistedZoom != source.zoomLevel || persistedFolds != source.foldedHeadingSlugs {
            notePresentationStateChanged()
        }
        updateFocusDimmingViews()
    }

    private func sectionMetrics(for parsed: ParsedDocument) -> [ReadingMetrics] {
        let id = ObjectIdentifier(parsed.root)
        if cachedMetricsDocumentID == id { return cachedSectionMetrics }
        let metrics = Metrics.sectionMetrics(parsed)
        cachedMetricsDocumentID = id
        cachedSectionMetrics = metrics
        cachedWordCount = metrics.reduce(0) { $0 + $1.words }
        if cachedWordCount == 0, parsed.length > 0 {
            cachedWordCount = markdownDocument.text.split(whereSeparator: { $0.isWhitespace }).count
        }
        return metrics
    }

    /// Change marks go visited on departure or after a dwell, never on
    /// arrival — see `jumpChange`.  Driven from the scroll path so "left the
    /// viewport" is something the reader actually did.
    func noteVisibleChangeMarks() {
        guard hasLoadedInterface else { return }
        let view = containerTextView
        let visible = view.enclosingScrollView?.documentVisibleRect ?? view.visibleRect
        let origin = view.textContainerOrigin
        let top = view.topVisibleOffset
        let bottom = view.sourceOffset(
            at: NSPoint(x: origin.x + 1, y: max(visible.maxY - 1, visible.minY))
        )
        markdownDocument.changes.noteVisibleRange(
            NSRange(location: min(top, bottom), length: abs(bottom - top))
        )
        toolbarDocumentIdentityView?.hasExternalChanges = markdownDocument.changes.unreadCount > 0
    }

    func refreshDensityBands(metrics: [ReadingMetrics]? = nil) {
        primaryContainer.refreshMarginNotes()
        splitContainer?.refreshMarginNotes()
        let parsed = markdownDocument.parsed
        _ = metrics ?? sectionMetrics(for: parsed)
        let wordCount = cachedWordCount
        let readMinutes = max(1, (wordCount + 199) / 200)
        // The gutter's hover summary is the *only* place these two live: the
        // status bar used to repeat them permanently, which is what a calm
        // document surface is meant not to do.
        densityGutterView.metricsSummary = L10n.tr("%lld words · %lld min read", wordCount, readMinutes)
        statusBarView.hasFileURL = markdownDocument.url != nil
        densityGutterView.bands = DensityGutterView.bands(
            for: parsed, changes: [], searchHits: primaryContainer.textView.searchHits
        )
        let length = CGFloat(max(1, parsed.length))
        let source = containerTextView
        let current = visibleHeadingIndex(at: source.topVisibleOffset)
        densityGutterView.outlineEntries = parsed.headings.enumerated().map { index, heading in
            DensityOutlineEntry(
                title: heading.title,
                level: heading.level,
                fraction: CGFloat(heading.range.location) / length,
                isCurrent: index == current
            )
        }
        densityGutterView.needsDisplay = true
    }

    func refreshBreadcrumb() {
        guard hasLoadedInterface else { return }
        breadcrumbView.zoomLevel = containerTextView.zoomLevel
        let offset = containerTextView.topVisibleOffset
        let headings = markdownDocument.parsed.headings
        let resolved = visibleHeadingIndex(at: offset)
        let cacheKey = resolved ?? -1
        guard cacheKey != lastBreadcrumbHeadingIndex else { return }
        lastBreadcrumbHeadingIndex = cacheKey
        NotificationCenter.default.post(
            name: .sidebarOutlineActiveHeadingDidChange, object: self
        )
        guard var index = resolved ?? headings.indices.first else {
            breadcrumbView.trail = []
            return
        }
        var trail: [(index: Int, title: String, level: Int)] = []
        while true {
            let heading = headings[index]
            trail.insert((index, heading.title, heading.level), at: 0)
            guard let parent = heading.parentIndex else { break }
            index = parent
        }
        breadcrumbView.trail = trail
    }

    /// Last heading beginning at or before `offset`, resolved in logarithmic
    /// time. Scroll callbacks use this once and share the answer across chrome.
    func visibleHeadingIndex(at offset: Int) -> Int? {
        let headings = markdownDocument.parsed.headings
        var low = 0
        var high = headings.count
        while low < high {
            let middle = (low + high) / 2
            if headings[middle].range.location <= offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low > 0 ? low - 1 : nil
    }

    func refreshChangeDecorations() {
        // Change tracking still powers summaries, navigation, persistence, and
        // accessibility.  The coloured document marks and density-rail dots
        // are intentionally absent from the calm reading surface.
        primaryContainer.textView.changeMarks = []
        splitContainer?.textView.changeMarks = []
        // Change tracking can be published from the external-write commit.
        // Rebuilding every density/outline band in that same main-actor turn
        // turns a tiny source insertion into a visible scroll hitch; the normal
        // derived-UI debounce coalesces it with the incoming parse commit.
        scheduleDerivedUIRefresh()
    }

    /// "I have read all of these" — the review queue's one explicit exit.
    ///
    /// Reachable from the Navigate menu, ⌘⇧R and the palette, not only from the
    /// summary bar.  The bar is raised by a live external write and goes away
    /// with it, so it can only ever answer for changes that arrived while the
    /// window was in front of you; marks outlive the bar by design (they are
    /// persisted across a close/reopen), and until this existed the reader who
    /// came back to a rewritten file simply had no control that turned the
    /// highlighting off.
    func markChangesReviewed() {
        guard !markdownDocument.changes.isEmpty else { return }
        let count = markdownDocument.changes.count
        markdownDocument.changes.clear()
        dismissChangeSummary()
        toolbarDocumentIdentityView?.hasExternalChanges = false
        announceTransientStatus(
            count == 1
                ? L10n.tr("Marked 1 change as reviewed")
                : L10n.tr("Marked %lld changes as reviewed", count)
        )
    }

    // MARK: - External changes (§8.1)

    private func handleExternalEvent(_ event: MarkdownDocument.ExternalEvent) {
        switch event {
        case .applied(let hunks):
            refreshChangeDecorations()
            // The external parse commits asynchronously. Invalidate now; the
            // matching onReparse callback warms the new revision's tokens.
            pathResolution.invalidateCache()
            scheduleFindRefresh()
            guard !hunks.isEmpty else { return }
            toolbarDocumentIdentityView?.hasExternalChanges = true
            showChangeSummary()

        case .conflict(let conflict):
            toolbarDocumentIdentityView?.hasExternalChanges = true
            pendingConflict = conflict
            showConflictBar(
                conflict.changedBlockCount == 1
                    ? L10n.tr("Changed on disk — 1 block")
                    : L10n.tr("Changed on disk — %lld blocks", conflict.changedBlockCount)
            )

        case .conflictResolved:
            dismissConflictBar()
            toolbarDocumentIdentityView?.hasExternalChanges = markdownDocument.changes.unreadCount > 0

        case .fileRemoved:
            toolbarDocumentIdentityView?.documentState = .init(
                phase: .changedOnDisk, provenance: nil, detail: L10n.tr("File missing")
            )
            showConflictBar(L10n.tr("File was moved or deleted"))

        case .fileRestored:
            dismissConflictBar()
        }
    }

    private func presentUnreadChanges() {
        guard markdownDocument.changes.unreadCount > 0 else { return }
        showChangeSummary()
        refreshChangeDecorations()
    }

    /// Shows the change summary.  With no message the bar describes the write
    /// Where the floating change bar sits, measured from the top of the
    /// document container.
    ///
    /// The bar is chrome the *window* floats over the document, while the
    /// breadcrumb is chrome the *container* reserves a lane for.  Pinned to the
    /// window's own top the two occupied the same band, and on any window below
    /// roughly 1000pt the bar simply sat on top of the trail — 227pt of overlap
    /// at 640pt wide.  Clearing the container's reserved lane is what keeps them
    /// two pieces of chrome instead of one collision.
    private var changeSummaryTopInset: CGFloat { 14 }

    /// The lane changes height when the breadcrumb is hidden — Focus mode — so
    /// the bar's offset is a constant that gets refreshed, not one set once.
    func refreshChangeSummaryTopInset() {
        changeSummaryTopConstraint?.constant = changeSummaryTopInset
    }

    /// itself from the tracker's marks; a message is for the events the marks
    /// cannot name, such as a rename.
    func showChangeSummary(_ message: String? = nil) {
        changeSummaryDismissWorkItem?.cancel()
        if changeSummaryBar == nil {
            let bar = ChangeSummaryBarView()
            bar.delegate = self
            bar.styleSheet = activeStyleSheet
            changeSummaryBar = bar
            bar.translatesAutoresizingMaskIntoConstraints = false
            rootView.addSubview(bar, positioned: .above, relativeTo: nil)
            let top = bar.topAnchor.constraint(
                equalTo: rootView.topAnchor,
                constant: changeSummaryTopInset
            )
            changeSummaryTopConstraint = top
            NSLayoutConstraint.activate([
                top,
                bar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -16),
            ])
        }
        refreshChangeSummaryTopInset()
        changeSummaryBar?.configure(
            message: message,
            summary: ChangeSummaryBarView.Summary(
                marks: markdownDocument.changes.unreadMarks,
                documentLength: markdownDocument.text.utf16.count
            )
        )
        rootView.needsLayout = true
        rootView.layoutSubtreeIfNeeded()
        animateChangeSummaryInIfNeeded()
        scheduleChangeSummaryDismissal()
    }

    func showConflictBar(_ message: String) {
        if conflictBar == nil {
            let bar = ConflictBarView()
            bar.delegate = self
            bar.styleSheet = activeStyleSheet
            conflictBar = bar
            barStack.addArrangedSubview(bar)
            bar.widthAnchor.constraint(equalTo: barStack.widthAnchor).isActive = true
        }
        updateFloatingBarInsets()
        conflictBar?.message = message
        conflictBar?.canTakeTheirs = markdownDocument.presentationState.externalReadFailure == nil
        rootView.needsLayout = true
    }

    func dismissConflictBar() {
        if let conflictBar {
            barStack.removeArrangedSubview(conflictBar)
            conflictBar.removeFromSuperview()
        }
        conflictBar = nil
        pendingConflict = nil
        updateFloatingBarInsets()
        rootView?.needsLayout = true
    }

    private func updateFloatingBarInsets() {
        let top: CGFloat = barStack.arrangedSubviews.isEmpty ? 0 : 14
        barStack.edgeInsets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
    }

    func dismissChangeSummary() {
        changeSummaryDismissWorkItem?.cancel()
        changeSummaryDismissWorkItem = nil
        if let changeSummaryBar {
            changeSummaryBar.removeFromSuperview()
        }
        changeSummaryBar = nil
        changeSummaryTopConstraint = nil
        rootView?.needsLayout = true
    }

    private func scheduleChangeSummaryDismissal() {
        let work = DispatchWorkItem { [weak self] in self?.animateChangeSummaryOut() }
        changeSummaryDismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: work)
    }

    private func animateChangeSummaryInIfNeeded() {
        guard let bar = changeSummaryBar else { return }
        bar.layer?.removeAllAnimations()
        guard !activeStyleSheet.reduceMotion, let layer = bar.layer else {
            bar.alphaValue = 1
            return
        }

        let transform = CAKeyframeAnimation(keyPath: "transform")
        transform.values = [
            CATransform3DMakeScale(0.72, 0.82, 1),
            CATransform3DMakeScale(1.04, 0.96, 1),
            CATransform3DIdentity,
        ]
        transform.keyTimes = [0, 0.64, 1]
        transform.timingFunctions = [
            CAMediaTimingFunction(name: .easeOut),
            CAMediaTimingFunction(name: .easeInEaseOut),
        ]
        transform.duration = 0.42

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0
        opacity.toValue = 1
        opacity.duration = 0.20
        layer.add(transform, forKey: "change-toast-materialize")
        layer.add(opacity, forKey: "change-toast-fade-in")
        bar.alphaValue = 1
    }

    private func animateChangeSummaryOut() {
        guard let bar = changeSummaryBar else { return }
        changeSummaryDismissWorkItem = nil
        guard !activeStyleSheet.reduceMotion, let layer = bar.layer else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                bar.animator().alphaValue = 0
            } completionHandler: { [weak self, weak bar] in
                Task { @MainActor in
                    guard let self, let bar, self.changeSummaryBar === bar else { return }
                    self.dismissChangeSummary()
                }
            }
            return
        }

        let group = CAAnimationGroup()
        let transform = CAKeyframeAnimation(keyPath: "transform")
        transform.values = [
            CATransform3DIdentity,
            CATransform3DMakeScale(1.03, 0.94, 1),
            CATransform3DMakeScale(0.62, 0.74, 1),
        ]
        transform.keyTimes = [0, 0.30, 1]
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 1
        opacity.toValue = 0
        group.animations = [transform, opacity]
        group.duration = 0.34
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        group.isRemovedOnCompletion = false
        group.fillMode = .forwards
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak bar] in
            guard let self, let bar, self.changeSummaryBar === bar else { return }
            self.dismissChangeSummary()
        }
        layer.add(group, forKey: "change-toast-dematerialize")
        CATransaction.commit()
    }

    // MARK: - End of life

    deinit {
        if let floatingResizeToken {
            NotificationCenter.default.removeObserver(floatingResizeToken)
        }
    }

    // MARK: - Panels

    /// The Tasks panel morphs from the toolbar ring and hangs over the
    /// document: travelling glass is aimed at a measured frame instead of a
    /// docked pane. The height is content-driven with a ceiling — the
    /// surface is measured once at the cap (60% of the window's content
    /// height) at its full width, then fitted to the list's own document
    /// height. Offscreen and Reduce Motion presentations use the deterministic
    /// sliver path; visible windows use the ring-to-card vessel.
    ///
    /// Dismissal rule for the floating surface — one panel, one way out, all
    /// listed here so the contract lives in one place: Esc, the header close
    /// button, a second press of the ring, or a click on the document outside
    /// the glass. Ordinary app switching is deliberately not a dismissal;
    /// the surface remains available when the window becomes key again.
    private func presentFloatingSurface(_ surface: FloatingPanelSurface) {
        guard let window, let target = window.contentView else { return }
        let morphsFromControl = usesFloatingControlMorph
        let width = min(
            surface.preferredWidth,
            max(200, target.bounds.width - 2 * PanelMetrics.floatingMargin)
        )
        let cap = floatingHeightCap(in: target, for: surface)
        let frame = floatingFrame(for: surface, in: target, width: width, cap: cap)
        let resting = screenFrame(frame, in: target, window: window)
        let sliver = NSRect(
            x: resting.minX,
            y: resting.maxY - FloatingPanelSurface.Top.pourSliverHeight,
            width: resting.width,
            height: FloatingPanelSurface.Top.pourSliverHeight
        )

        // Keep native glass in a transparent child boundary. This gives
        // AppKit a real compositor surface to sample against the document;
        // placing the effect inside the document glass group flattens it.
        let shadowMargin = PanelMetrics.floatingShadowMargin
        let childFrame = resting.insetBy(dx: -shadowMargin, dy: -shadowMargin)
        let child = FloatingPanelWindow(frame: childFrame)
        child.alphaValue = morphsFromControl ? 0 : 1
        child.appearance = ChromeGlass.materialAppearance(activeStyleSheet)
        child.floatingSurface = surface
        child.onOutsideMouseDown = { [weak self] in
            self?.restoreFloatingFocusAndClose()
        }
        let childContent = NSView(frame: NSRect(origin: .zero, size: childFrame.size))
        childContent.autoresizingMask = [.width, .height]
        childContent.clipsToBounds = false
        child.contentView = childContent
        surface.frame = NSRect(
            x: shadowMargin,
            y: shadowMargin,
            width: resting.width,
            height: resting.height
        )
        surface.configureWindowFrames(
            resting: resting,
            sliver: sliver,
            contentHeight: frame.height
        )
        surface.onWindowFrameChange = { [weak child, weak surface] frame in
            guard let child, let surface,
                  frame.origin.x.isFinite, frame.origin.y.isFinite,
                  frame.width.isFinite, frame.height.isFinite,
                  frame.width > 1, frame.height > 1 else { return }
            // Never feed an invalid frame into either the child window or the
            // surface's local shadow inset during activation or resize.
            child.setFrame(
                frame.insetBy(dx: -shadowMargin, dy: -shadowMargin), display: true
            )
            surface.frame = NSRect(
                x: shadowMargin,
                y: shadowMargin,
                width: frame.width,
                height: frame.height
            )
            surface.needsLayout = true
        }
        surface.onFrameSpringSettled = { [weak self, weak surface] in
            guard let self, let surface, self.floatingSurface === surface else { return }
            if surface.isDismissing {
                self.removeFloatingSurface()
            } else if self.floatingPresentationNeedsFocus {
                self.floatingPresentationNeedsFocus = false
                self.focusFloatingSurface(surface)
                self.refreshToolbarSelectionState()
            }
        }
        let sourceAnchor = floatingSourceAnchor(in: window)
        floatingControlAnchorFrame = sourceAnchor.frame
        let sourceFrame = window.convertToScreen(sourceAnchor.frame)
        if morphsFromControl {
            progressRing.alphaValue = 0
            surface.prepareAnchorPresentation(from: sourceFrame)
        }
        childContent.addSubview(surface)
        surface.layoutSubtreeIfNeeded()
        window.addChildWindow(child, ordered: .above)
        child.orderFront(nil)
        surface.refreshGlassAfterWindowAttach()

        if !morphsFromControl { surface.setRestingFrame(resting) }
        surface.layoutSubtreeIfNeeded()
        floatingSurface = surface
        floatingPanelWindow = child
        floatingPresentationNeedsFocus = morphsFromControl
        if let documentWindow = window as? DocumentWindow {
            documentWindow.floatingSurface = surface
            documentWindow.onFloatingOutsideMouseDown = { [weak self] in
                self?.restoreFloatingFocusAndClose()
            }
            documentWindow.onFloatingCancel = { [weak self] in
                self?.closeInspector()
            }
        }
        floatingActivationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.restoreFloatingPanelWindow()
            }
        }
        floatingSurfaceFrame = resting
        if morphsFromControl {
            DispatchQueue.main.async { [weak self, weak child, weak surface] in
                guard let self, let child, let surface,
                      self.floatingSurface === surface else { return }
                child.alphaValue = 1
                surface.startAnchorPresentation(animated: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + Motion.deliberate * 0.58) {
                    [weak self, weak surface] in
                    guard let self, let surface, self.floatingSurface === surface else { return }
                    self.revealProgressRing()
                    surface.playMorphArrivalDetails()
                }
            }
        } else {
            surface.presentFromSliver(animated: !activeStyleSheet.reduceMotion)
            if !activeStyleSheet.reduceMotion {
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + Motion.floatingContentRevealLead
                ) { [weak self, weak surface] in
                    guard let self, let surface, self.floatingSurface === surface else { return }
                    surface.playMorphArrivalDetails()
                }
            }
            focusFloatingSurface(surface)
        }
        refreshToolbarSelectionState()
    }

    /// The same surface retreats into the toolbar ring. Offscreen and Reduce
    /// Motion dismissals use the deterministic sliver path.
    private func dismissFloatingSurface() {
        guard let surface = floatingSurface else {
            removeFloatingSurface()
            return
        }
        if usesFloatingControlMorph, let window, floatingControlAnchorFrame.width > 1,
           floatingControlAnchorFrame.height > 1 {
            let source = window.convertToScreen(floatingControlAnchorFrame)
            surface.dismissToAnchor(source, animated: true)
            return
        }
        surface.dismissToSliver(animated: !activeStyleSheet.reduceMotion)
    }

    /// Floating panels own their material transition. Kept as a named policy
    /// while docked inspector morphing remains available elsewhere.
    private var usesFloatingControlMorph: Bool {
        guard let window else { return false }
        return !activeStyleSheet.reduceMotion && window.isVisible && window.screen != nil
    }

    /// The ring lends its substance to the outbound flight; as the card's
    /// material becomes legible it takes that substance back — a fade, not
    /// the instant pop a vessel teardown would leave behind.
    private func revealProgressRing() {
        guard !activeStyleSheet.reduceMotion else {
            progressRing.alphaValue = 1
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.quick
            context.timingFunction = Motion.timing(.easeOut)
            progressRing.animator().alphaValue = 1
        }
    }

    private func removeFloatingSurface() {
        if let documentWindow = window as? DocumentWindow {
            documentWindow.floatingSurface = nil
            documentWindow.onFloatingOutsideMouseDown = nil
            documentWindow.onFloatingCancel = nil
        }
        if let floatingActivationObserver {
            NotificationCenter.default.removeObserver(floatingActivationObserver)
            self.floatingActivationObserver = nil
        }
        floatingPanelWindow?.orderOut(nil)
        if let parent = window, let child = floatingPanelWindow {
            parent.removeChildWindow(child)
        }
        floatingSurface?.onWindowFrameChange = nil
        floatingSurface?.onFrameSpringSettled = nil
        floatingSurface?.removeFromSuperview()
        let viewportRepairs = floatingDismissViewportRepairs
        floatingDismissViewportRepairs.removeAll(keepingCapacity: true)
        floatingPanelWindow = nil
        floatingSurface = nil
        floatingPresentationNeedsFocus = false
        floatingControlAnchorFrame = .zero
        viewportRepairs.forEach { $0() }
    }

    /// The morph's resting place in window space — the surface's own frame,
    /// or the frame it last rested at once the dismissal hands it off.
    private func floatingDestinationAnchor(in window: NSWindow) -> NSRect {
        if let surface = floatingSurface, let target = window.contentView {
            if surface.window != nil, surface.restingWindowFrameForMorph != .zero {
                let frame = window.convertFromScreen(surface.restingWindowFrameForMorph)
                floatingSurfaceFrame = surface.restingWindowFrameForMorph
                return frame
            }
            let width = min(
                surface.preferredWidth,
                max(200, target.bounds.width - 2 * PanelMetrics.floatingMargin)
            )
            let frame = floatingFrame(
                for: surface,
                in: target,
                width: width,
                cap: floatingHeightCap(in: target, for: surface)
            )
            floatingSurfaceFrame = screenFrame(frame, in: target, window: window)
            return target.convert(frame, to: nil)
        }
        return window.convertFromScreen(floatingSurfaceFrame)
    }

    /// The ring-sized source anchor, exactly where the toolbar ring sits.
    /// `progressRing.convert(to: nil)` is already in window coordinates (it
    /// includes the toolbar), so the anchor is the ring's own frame — using
    /// the content view's top instead puts the flight's origin ~a toolbar
    /// height too low, which is why the card appeared to fly in and out of
    /// empty space below the toolbar rather than out of the ring itself.
    private func floatingSourceAnchor(in window: NSWindow) -> Motion.MorphAnchor {
        let destination = floatingDestinationAnchor(in: window)
        let side = TaskProgressRing.morphSide
        if progressRing.window === window {
            let ring = progressRing.convert(progressRing.bounds, to: nil)
            return Motion.MorphAnchor(
                frame: NSRect(
                    x: ring.midX - side / 2,
                    y: ring.midY - side / 2,
                    width: side,
                    height: side
                ),
                cornerRadius: side / 2,
                tint: activeStyleSheet.accent.withAlphaComponent(0.10)
            )
        }
        return Motion.MorphAnchor(
            frame: NSRect(
                x: destination.maxX - side,
                y: destination.maxY - side,
                width: side,
                height: side
            ),
            cornerRadius: side / 2,
            tint: activeStyleSheet.accent.withAlphaComponent(0.10)
        )
    }

    /// Re-fits a settled surface to its window: the cap lives on the window,
    /// so a resize moves the ceiling and the body re-clamps (and the list
    /// scrolls instead of overrunning it).  During a flight the retarget path
    /// handles the re-aiming; this is the parked case.
    private func floatingHeightCap(in target: NSView, for surface: FloatingPanelSurface) -> CGFloat {
        let availableHeight = max(0, target.bounds.height - target.safeAreaInsets.top)
        let fraction = surface.prefersFullHeight ? 1 : FloatingPanelSurface.Top.windowHeightFraction
        let ceiling = availableHeight - 2 * PanelMetrics.floatingMargin
        // A form whose required controls need more than the fraction may
        // reach further down the window, never past it.
        let required = min(surface.minimumFittedHeight, ceiling)
        return max(
            40,
            min(
                fraction * availableHeight,
                availableHeight
            ) - 2 * PanelMetrics.floatingMargin,
            required
        )
    }

    /// One frame formula for presentation, content refits, and window resize.
    /// `y` is derived from the target's flippedness once, so every path keeps
    /// the top edge under the toolbar and the trailing edge flush.
    func floatingFrame(
        for surface: FloatingPanelSurface,
        in target: NSView,
        width: CGFloat,
        cap: CGFloat
    ) -> NSRect {
        surface.prepareForMeasurement(width: width, height: cap)
        let fitted = surface.fittedContentHeight
        let desired = max(
            fitted,
            FloatingPanelSurface.Top.minimumContentHeight
        )
        let height = min(cap, desired)
        let margin = PanelMetrics.floatingMargin
        let topInset = target.safeAreaInsets.top
        let y = target.isFlipped
            ? topInset + margin
            : target.bounds.height - topInset - height - margin
        return NSRect(
            x: target.bounds.width - width - margin,
            y: y,
            width: width,
            height: height
        )
    }

    private func screenFrame(_ frame: NSRect, in view: NSView, window: NSWindow) -> NSRect {
        window.convertToScreen(view.convert(frame, to: nil))
    }

    private func refitFloatingSurface(animated: Bool = true) {
        guard let surface = floatingSurface, !surface.isDismissing,
              let window, let target = window.contentView
        else { return }
        let width = min(
            surface.preferredWidth,
            max(200, target.bounds.width - 2 * PanelMetrics.floatingMargin)
        )
        let frame = floatingFrame(
            for: surface,
            in: target,
            width: width,
            cap: floatingHeightCap(in: target, for: surface)
        )
        let resting = screenFrame(frame, in: target, window: window)
        let sliver = NSRect(
            x: resting.minX,
            y: resting.maxY - FloatingPanelSurface.Top.pourSliverHeight,
            width: resting.width,
            height: FloatingPanelSurface.Top.pourSliverHeight
        )
        surface.configureWindowFrames(
            resting: resting,
            sliver: sliver,
            contentHeight: frame.height
        )
        surface.retargetFrame(resting, animated: animated)
        floatingSurfaceFrame = resting
        surface.layoutSubtreeIfNeeded()
    }

    /// Test seam for the floating height policy.
    func floatingHeightCapForTesting() -> CGFloat? {
        guard let surface = floatingSurface, let target = window?.contentView else { return nil }
        return floatingHeightCap(in: target, for: surface)
    }

    /// Task edits reshape the list's rows; a floating surface re-fits itself
    /// to the new content next turn, once the parse has repopulated the panel.
    /// Internal: the panel delegate lives in a sibling file.
    func refitFloatingSurfaceAfterContentChange() {
        refitFloatingSurface()
    }

    private func focusFloatingSurface(_ surface: FloatingPanelSurface) {
        guard let panelWindow = surface.window else { return }
        panelWindow.makeKey()
        if let host = surface.content as? InspectorHostView {
            host.focusForPresentation()
        } else {
            panelWindow.makeFirstResponder(surface.content)
        }
    }

    private func restoreFloatingPanelWindow() {
        guard let surface = floatingSurface,
              let panelWindow = floatingPanelWindow,
              panelWindow.parent === window,
              surface.window === panelWindow,
              !surface.isDismissing else { return }
        panelWindow.orderFrontRegardless()
        if !panelWindow.isKeyWindow { panelWindow.makeKey() }
    }

    private func restoreFloatingFocusAndClose() {
        guard floatingSurface != nil else { return }
        closeInspector()
    }

    func toggleTaskPanel() {
        let closing = floatingSurface != nil && inspectorHost?.selectedSection == .tasks
        PerformanceTrace.span(
            "panels.tasks",
            closing ? "close" : "open",
            metadata: ["trigger": "toggle"]
        ) {
            // One floating inspector body owns Tasks, History, Document, and
            // Search. A second press closes only when Tasks is the active section.
            if floatingSurface != nil, inspectorHost?.selectedSection == .tasks {
                closeTaskPanel()
                return
            }
            showInInspector(ensureTaskPanel(), section: .tasks)
            progressRing.isActive = true
        }
    }

    /// The Tasks body, created once per window. The inspector's tab provider
    /// uses this too, so choosing Tasks from the tab strip is the same panel
    /// the toolbar button opens.
    @discardableResult
    func ensureTaskPanel() -> TaskPanelView {
        let panel: TaskPanelView
        if let existing = taskPanel {
            panel = existing
        } else {
            let created = TaskPanelView()
            created.delegate = self
            created.styleSheet = activeStyleSheet
            created.onContentSizeChange = { [weak self] in self?.refitFloatingSurface() }
            created.onImmediateContentSizeChange = { [weak self] in
                self?.refitFloatingSurface(animated: false)
            }
            created.onClose = { [weak self] in self?.closeTaskPanel() }
            taskPanel = created
            panel = created
        }
        // Build the final row model before the floating surface measures its
        // target. Measuring while the empty model is still installed reserves
        // the empty-state height and leaves dead space after the rows arrive.
        panel.update(tasks: markdownDocument.parsed.tasks, headings: markdownDocument.parsed.headings)
        return panel
    }

    /// `⌘N` normally belongs to the application New Document command. While
    /// Tasks is the active inspector, it is the panel's quick-add command.
    /// Route this at the document controller because AppKit resolves menu
    /// equivalents before the focused table receives key events.
    func handleNewDocumentCommand() -> Bool {
        guard floatingSurface != nil,
              inspectorHost?.selectedSection == .tasks,
              let taskPanel else { return false }
        taskPanel.beginNewTaskForCommand()
        return true
    }

    /// Closes the panel from any of its doors — Esc, the header close button,
    /// a second ring press, or a click outside the glass.
    /// Internal, like `closeInspector`, for the closures and tests that reach
    /// for it.
    func closeTaskPanel() {
        PerformanceTrace.span("panels.tasks", "close", metadata: ["trigger": "close"]) {
            guard taskPanel != nil else { return }
            // The ring settles first, so the glyph is already un-lit while the
            // glass pours back up toward the toolbar edge.
            progressRing.isActive = false
            closeInspector()
            refreshToolbarSelectionState()
        }
    }


    /// `title` names the surface after the command that opened it; without one
    /// the header keeps the section's generic name.
    func installTrailing(
        _ view: NSView,
        section: InspectorSection = .context,
        title: String? = nil
    ) {
        // The title must be in place before the surface measures its header:
        // with Tasks mounted, the switcher hides a generic title row but not
        // a command name, and a title set afterwards left the body 22pt short.
        showInInspector(view, section: section, title: title)
    }

    func dismissTrailing(_ view: NSView, section: InspectorSection = .context) {
        inspectorHost?.removeContent(view, section: section)
        if inspectorHost?.hasContent != true { closeInspector() }
        else { refreshToolbarSelectionState() }
    }

    func showInInspector(_ view: NSView, section: InspectorSection, title: String? = nil) {
        // A close can still be springing toward the toolbar when the command
        // is invoked again. That surface will remove itself on arrival, so it
        // cannot safely host the reopened panel; retire it and create a fresh
        // surface whose lifecycle belongs to this presentation.
        if floatingSurface?.isDismissing == true {
            removeFloatingSurface()
        }
        let host: InspectorHostView
        if let inspectorHost { host = inspectorHost }
        else {
            let created = InspectorHostView()
            // The host is chrome like any panel and has to be born in the
            // document's theme; it used to be styled only on the next theme
            // change, so a window opened under a non-default theme drew its
            // inspector header in the default one until something moved.
            created.styleSheet = activeStyleSheet
            created.onClose = { [weak self] in
                self?.closeInspector()
            }
            created.onSelectionChange = { [weak self] section in
                self?.inspectorSelectionDidChange(section)
            }
            created.contentProvider = { [weak self] section in
                self?.inspectorContent(for: section)
            }
            inspectorHost = created
            host = created
        }
        host.contentProvider = { [weak self] section in
            self?.inspectorContent(for: section)
        }
        if floatingSurface == nil {
            floatingFocusRestoreView = window?.firstResponder as? NSView
            host.setContent(view, section: section, title: title)
            let surface = FloatingPanelSurface(styleSheet: activeStyleSheet, content: host)
            surface.onClose = { [weak self] in self?.closeInspector() }
            presentFloatingSurface(surface)
        } else {
            // Switching sections reuses the same glass body and header. The
            // document never enters a split-view resize path.
            host.setContent(view, section: section, title: title)
            floatingSurface?.layoutSubtreeIfNeeded()
            refitFloatingSurface()
            focusFloatingSurface(floatingSurface!)
        }
        if section == .tasks { progressRing.isActive = true }
        refreshToolbarSelectionState()
    }

    private func inspectorSelectionDidChange(_ section: InspectorSection?) {
        progressRing.isActive = section == .tasks
        refreshToolbarSelectionState()
        // Each section has its own height (a form, a list, the outline). The
        // tab switch used to keep the previous section's frame, which is why
        // Document could open as a 200pt strip.
        refitFloatingSurface()
        cancelSiblingSearch()
        if let bar = visibleFindBar, searchInspector != nil {
            runFind(bar.currentQuery, scrollToMatch: false)
        } else if section != .search, let bar = searchInspector?.findBar {
            suspendFindPresentation(bar)
        }
    }

    /// Closing is the arrival run backwards: the panel folds up toward the
    /// toolbar control that opened it, and only then does the pane give its
    /// width back to the document.  Collapsing first would make the panel
    /// vanish and the text jump in the same frame, which is the snap this
    /// replaces.
    func closeInspector(restoringFocus: Bool = true) {
        cancelSiblingSearch()
        guard floatingSurface != nil else {
            refreshToolbarSelectionState()
            return
        }
        if let bar = visibleFindBar, searchInspector != nil {
            suspendFindPresentation(bar)
        }
        performanceCloseSpan("ring") { progressRing.isActive = false }
        performanceCloseSpan("viewportRepair") {
            floatingDismissViewportRepairs = documentPanes.map { $0.textView.makeViewportRepair() }
        }
        let restore = floatingFocusRestoreView
        performanceCloseSpan("dismissFloatingSurface") { dismissFloatingSurface() }
        if restoringFocus {
            // A nonactivating floating panel may have taken key, so restore the
            // document window when it is actually visible. Calling makeKey on a
            // hidden/offscreen window (for example during a test or teardown)
            // makes AppKit pay a full window-key transition for no reader-facing
            // gain; the responder can still be restored below.
            performanceCloseSpan("makeKey") { window?.makeKey() }
            performanceCloseSpan("makeFirstResponder") {
                if let restore, restore.window === window {
                    window?.makeFirstResponder(restore)
                } else {
                    window?.makeFirstResponder(primaryContainer.textView)
                }
            }
        }
        floatingFocusRestoreView = nil
        performanceCloseSpan("refreshToolbar") { refreshToolbarSelectionState() }
    }


    private func performanceCloseSpan(_ name: String, _ body: () -> Void) {
        PerformanceTrace.span("panels.tasks", "close.\(name)", metadata: ["trigger": "close"]) { body() }
    }

    /// Keeps auxiliary windows (timeline, compare, lightbox) alive for as long
    /// as this document window is.
    func retainTimeline(_ controller: NSWindowController) {
        auxiliaryWindows.append(controller)
        // Selector form, so the observation can unregister itself.  The block
        // form dropped the controller but left its own registration installed
        // for the lifetime of the app — one more every time a timeline, compare,
        // or lightbox window was opened and closed.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(auxiliaryWindowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: controller.window
        )
    }

    @objc private func auxiliaryWindowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        NotificationCenter.default.removeObserver(
            self, name: NSWindow.willCloseNotification, object: window
        )
        auxiliaryWindows.removeAll { $0.window === window }
    }

    /// The host fills the pane, top to bottom.  The inspector used to offer a
    /// fit-to-content card mode for short panels: a required height constraint
    /// on the card reached the window's constraint-driven sizing
    /// (`_changeWindowFrameFromConstraintsIfNecessary`) and *resized the whole
    /// window* to the card's height when the panel opened.  Docked columns
    /// only — a panel never sizes the window.
    private func install(_ view: NSView, in pane: NSView) {
        for existing in pane.subviews { existing.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            view.topAnchor.constraint(equalTo: pane.topAnchor),
            view.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
        ])
    }


    // MARK: - Find (§9.4)

    var visibleFindBar: FindBarView? {
        guard searchInspector != nil else { return findBar }
        guard inspectorHost?.selectedSection == .search,
              floatingSurface?.isDismissing == false else { return nil }
        return findBar
    }

    private func selectionForFind() -> NSRange? {
        guard findBar == nil || (window?.isKeyWindow == true && window?.firstResponder is MarkdownTextView)
        else { return nil }
        let range = containerTextView.sourceSelectedRange
        guard range.length > 0, range.upperBound <= markdownDocument.storage.length else { return nil }
        return range
    }

    private func setFindSelectionScope(_ scope: NSRange?) {
        findSelectionScope = scope
        findBar?.selectionScope = scope
    }

    @objc private func projectFindSelectionAcrossEdit(_ note: Notification) {
        guard let scope = findSelectionScope,
              let storage = note.object as? NSTextStorage,
              storage.editedMask.contains(.editedCharacters) else { return }
        let changed = storage.editedRange
        let delta = storage.changeInLength
        let oldEnd = changed.upperBound - delta
        if oldEnd <= scope.location {
            setFindSelectionScope(NSRange(location: scope.location + delta, length: scope.length))
        } else if changed.location >= scope.upperBound {
            return
        } else if changed.location >= scope.location, oldEnd <= scope.upperBound,
                  scope.length + delta > 0 {
            setFindSelectionScope(NSRange(location: scope.location, length: scope.length + delta))
        } else {
            // A transaction crossing an edge does not reveal which inserted
            // text still belongs to the selection. Leave scoped search empty.
            setFindSelectionScope(nil)
        }
    }

    func showFindBar(replace: Bool, queryAfterFocus: FindQuery? = nil) {
        PerformanceTrace.span(
            "ui.search", "open",
            metadata: ["presentation": "bar", "replace": replace ? "true" : "false"]
        ) {
        let previousBar = visibleFindBar
        let selection = selectionForFind()
        let scope = selection ?? (previousBar == nil ? nil : findSelectionScope)
        let requestedQuery = queryAfterFocus ?? previousBar?.currentQuery ?? lastVisibleFindQuery
        // Reopening while the previous pill is travelling owns the same
        // visual lane. Cancel the stale exit before installing the new bar;
        // otherwise its completion could retire the freshly reopened view.
        if let exiting = exitingFindBar {
            findBarExitGeneration &+= 1
            retire(exiting)
            if let inspector = exitingSearchInspector,
               inspectorHost?.content(for: .search) === inspector {
                inspectorHost?.removeContent(section: .search)
                if inspectorHost?.hasContent != true {
                    closeInspector(restoringFocus: false)
                }
            }
            exitingFindBar = nil
            exitingSearchInspector = nil
        }
        let viewportRepairs = queryAfterFocus?.isEmpty != false
            ? documentPanes.map { $0.textView.makeViewportRepair() }
            : []
        defer { viewportRepairs.forEach { $0() } }
        let retainedSiblingResults = searchResults
        if searchInspector != nil {
            dismissFindBar()
            // Reduce Motion finishes dismissal synchronously, before the
            // ordinary Find bar below exists. Preserve the sibling session
            // across that handoff just as the animated path does naturally.
            if searchResults == nil { searchResults = retainedSiblingResults }
        }

        let bar: FindBarView
        if let findBar {
            bar = findBar
        } else {
            let created = PerformanceTrace.span("ui.search.phase", "open.prepare") {
                let created = PerformanceTrace.span("ui.search.phase", "open.init") {
                    let created = FindBarView(styleSheet: activeStyleSheet, presentation: .bar)
                    created.delegate = self
                    created.showsReplace = replace
                    return created
                }
                findBar = created
                PerformanceTrace.span("ui.search.phase", "open.attach") {
                    created.prepareForLiquidEntrance()
                    created.translatesAutoresizingMaskIntoConstraints = false
                    rootView.addSubview(created, positioned: .above, relativeTo: nil)
                    // Search floats above a stable document. Opening transient chrome
                    // must not move the page under the reader.
                    let width = created.widthAnchor.constraint(
                        equalToConstant: FindBarDensity.barWidth
                    )
                    width.priority = .defaultHigh
                    NSLayoutConstraint.activate([
                        width,
                        created.widthAnchor.constraint(
                            lessThanOrEqualTo: rootView.widthAnchor,
                            constant: -2 * PanelMetrics.inset
                        ),
                        created.centerXAnchor.constraint(equalTo: rootView.centerXAnchor),
                        created.topAnchor.constraint(
                            equalTo: rootView.safeAreaLayoutGuide.topAnchor,
                            constant: 14
                        ),
                    ])
                    created.wantsLayer = true
                }
                let widthValue = min(
                    FindBarDensity.barWidth,
                    max(1, rootView.bounds.width - 2 * PanelMetrics.inset)
                )
                PerformanceTrace.span("ui.search.phase", "open.layout") {
                    if rootView.bounds.width > 1, rootView.bounds.height > 1 {
                        let height = created.intrinsicContentSize.height
                        let top = rootView.safeAreaInsets.top + 14
                        let y = rootView.isFlipped
                            ? top
                            : rootView.bounds.height - top - height
                        created.frame = NSRect(
                            x: (rootView.bounds.width - widthValue) / 2,
                            y: y,
                            width: widthValue,
                            height: height
                        )
                        created.layoutSubtreeIfNeeded()
                    }
                }
                let source = toolbarFindButton.map {
                    $0.convert(NSPoint(x: $0.bounds.midX, y: $0.bounds.midY), to: nil)
                }
                PerformanceTrace.span("ui.search.phase", "open.entrance") {
                    created.playLiquidEntrance(fromWindowPoint: source)
                }
                return created
            }
            bar = created
        }

        bar.showsReplace = replace
        // Keep ⌘F and ⌘E distinct: Find opens a clean search field, while Use
        // Selection for Find explicitly supplies the selected query. AppKit
        // can seed a newly focused field from the document selection, so the
        // normal path must not inherit either selection or a stale query.
        // Toggling Replace augments an existing search; clearing the query here
        // left stale highlights and a stale match count beside an empty field.
        // A newly summoned ordinary Find starts clean unless the previous
        // visible bar was dismissed without opening a new document.
        PerformanceTrace.span("ui.search.phase", "open.focus") {
            setFindSelectionScope(scope)
            bar.setQuery(requestedQuery, selectionScope: scope)
            bar.focusSearchField(selectAll: false)
            bar.setQueryText(requestedQuery.text, notify: false)
            let queryRevision = bar.queryRevision
            runFind(
                requestedQuery.resolvingScope(scope),
                scrollToMatch: queryAfterFocus?.isEmpty == false
            )
            // AppKit may seed the field once more as first responder activation
            // settles. Reassert the field text only while this invocation still
            // owns it, so an edit or a second Find command wins.
            DispatchQueue.main.async { [weak self, weak bar] in
                guard let self, let bar, self.visibleFindBar === bar,
                      bar.window != nil, bar.queryRevision == queryRevision else { return }
                if bar.currentQuery.text != requestedQuery.text {
                    bar.setQueryText(requestedQuery.text, notify: false)
                }
            }
        }
        PerformanceTrace.span("ui.search.phase", "open.toolbar") {
            refreshFindButtonState()
        }
        }
    }

    private func refreshFindButtonState() {
        if let button = toolbarFindButton {
            if button.styleSheet != activeStyleSheet { button.styleSheet = activeStyleSheet }
            button.isOn = findBar != nil
        }
    }

    func showFindInspector(replace: Bool) {
        PerformanceTrace.span(
            "ui.search", "open",
            metadata: ["presentation": "inspector", "replace": replace ? "true" : "false"]
        ) {
        let selection = selectionForFind()
        let transferredQuery = searchInspector == nil ? visibleFindBar?.currentQuery : nil
        let previousScope = findSelectionScope
        let retainedSiblingResults = searchResults
        if searchInspector == nil, findBar != nil {
            dismissFindBar()
            // The Reduce Motion path completes before the sibling inspector
            // below is installed. Keep the retained panel alive so reopening
            // can reattach it instead of silently starting a new session.
            if searchResults == nil { searchResults = retainedSiblingResults }
        }

        let inspector: SearchInspectorView
        if let searchInspector { inspector = searchInspector }
        else {
            let created = SearchInspectorView(styleSheet: activeStyleSheet)
            created.findBar.delegate = self
            searchInspector = created
            findBar = created.findBar
            inspector = created
        }
        let scope = selection ?? (transferredQuery != nil ? previousScope : inspector.findBar.selectionScope)
        setFindSelectionScope(scope)
        if let transferredQuery {
            inspector.findBar.setQuery(transferredQuery, selectionScope: scope)
        }
        inspector.showsReplace = replace
        showInInspector(inspector, section: .search)
        inspector.findBar.focusSearchField()
        }
    }

    func dismissFindBar() {
        let exitStartedAt = PerformanceTrace.now()
        let presentation = searchInspector != nil ? "inspector" : "bar"
        cancelSiblingSearch()
        guard let leaving = findBar else { return }
        lastVisibleFindQuery = leaving.currentQuery

        findBarExitGeneration &+= 1
        let generation = findBarExitGeneration
        let leavingInspector = searchInspector
        exitingFindBar = leaving
        exitingSearchInspector = leavingInspector

        // Retire Find immediately while the pill and its inspector shell
        // remain mounted for the exit animation.
        findBar = nil
        searchInspector = nil
        suspendFindPresentation(leaving)
        leaving.prepareForLiquidExit()

        let finish = { [weak self, weak leaving, weak leavingInspector] in
            guard let self, let leaving else { return }
            self.finishFindBarDismissal(
                leaving,
                inspector: leavingInspector,
                generation: generation
            )
            PerformanceTrace.measure(
                "ui.search", "close",
                duration: exitStartedAt.duration(to: PerformanceTrace.now()),
                metadata: ["presentation": presentation]
            )
        }
        if activeStyleSheet.reduceMotion || leaving.superview == nil {
            finish()
        } else {
            animateFindBarExit(leaving, completion: finish)
        }
    }

    private func animateFindBarExit(_ bar: FindBarView, completion: @escaping () -> Void) {
        guard let layer = bar.layer else {
            completion()
            return
        }
        let transform = CAKeyframeAnimation(keyPath: "transform")
        let destination = findBarSourceTransform(for: bar)
        transform.values = [
            layer.presentation()?.transform ?? CATransform3DIdentity,
            CATransform3DConcat(
                CATransform3DMakeTranslation(0, 2, 0),
                CATransform3DMakeScale(0.985, 0.98, 1)
            ),
            destination,
        ]
        transform.keyTimes = [0, 0.24, 1]
        transform.timingFunctions = [Motion.timing(.easeOut), Motion.timing(.structural)]
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [layer.presentation()?.opacity ?? 1, 0.8, 0]
        opacity.keyTimes = [0, 0.28, 1]
        opacity.timingFunctions = [Motion.timing(.easeOut), Motion.timing(.structural)]
        let group = CAAnimationGroup()
        group.animations = [transform, opacity]
        group.duration = Motion.deliberate
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        layer.opacity = 0
        layer.add(group, forKey: "find-bar-exit")
        CATransaction.commit()
    }

    private func finishFindBarDismissal(
        _ bar: FindBarView,
        inspector: SearchInspectorView?,
        generation: Int
    ) {
        guard generation == findBarExitGeneration, exitingFindBar === bar else { return }
        // Removing the focused search field can make AppKit reveal the live
        // editor selection. Capture at the last exit frame, not when dismissal
        // starts, so any scrolling during the animation remains intentional.
        let panes = documentPanes
        let viewportRepairs = panes.map { $0.textView.makeViewportRepair() }
        let viewportXs = panes.map { $0.scrollView.contentView.bounds.origin.x }
        let restoreHorizontalPosition = {
            for (pane, x) in zip(panes, viewportXs) {
                let clip = pane.scrollView.contentView
                clip.scroll(to: NSPoint(x: x, y: clip.bounds.origin.y))
                pane.scrollView.reflectScrolledClipView(clip)
            }
        }
        defer {
            viewportRepairs.forEach { $0() }
            restoreHorizontalPosition()
        }
        retire(bar)
        if let inspector,
           exitingSearchInspector === inspector,
           inspectorHost?.content(for: .search) === inspector {
            inspectorHost?.removeContent(section: .search)
            if inspectorHost?.hasContent != true { closeInspector(restoringFocus: false) }
        }
        if exitingSearchInspector === inspector { exitingSearchInspector = nil }
        if findBar == nil, searchInspector == nil {
            searchResults = nil
        }
        exitingFindBar = nil
        refreshToolbarSelectionState()
    }

    private func findBarSourceTransform(for bar: FindBarView) -> CATransform3D {
        guard let button = toolbarFindButton,
              button.window === bar.window,
              bar.bounds.width > 1,
              bar.bounds.height > 1
        else {
            return CATransform3DConcat(
                CATransform3DMakeTranslation(0, 9, 0),
                CATransform3DMakeScale(0.93, 0.84, 1)
            )
        }
        let source = button.convert(
            NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil
        )
        let destination = bar.convert(
            NSPoint(x: bar.bounds.midX, y: bar.bounds.midY), to: nil
        )
        // Avoid a 10-12x backdrop stretch. It looks viscous at first, then
        // forces the glass compositor to catch up. The button still supplies
        // the exact origin while the lens begins at a stable optical width.
        // Native glass lags when stretched sixfold in one frame. Begin as a
        // compact lens, still centred on the invoking button, then let the
        // material travel and widen together.
        let scaleX = max(0.28, min(0.34, button.bounds.width / bar.bounds.width))
        let scaleY = max(0.78, min(0.94, button.bounds.height / bar.bounds.height))
        return CATransform3DConcat(
            CATransform3DMakeTranslation(
                source.x - destination.x,
                source.y - destination.y,
                0
            ),
            CATransform3DMakeScale(scaleX, scaleY, 1)
        )
    }

    /// Removes the transient overlay. Repeated close commands are harmless
    /// because the state is cleared before the exit animation starts.
    private func retire(_ bar: FindBarView) {
        bar.removeFromSuperview()
        bar.alphaValue = 1
        bar.layer?.removeAllAnimations()
        bar.layer?.transform = CATransform3DIdentity
        bar.layer?.setAffineTransform(.identity)
    }

    var currentFindQuery: FindQuery { findSession.query }

    func applyFindQuery(_ query: FindQuery) {
        setFindSelectionScope(query.scope)
        runFind(query)
    }

    private func updateFindSession(_ query: FindQuery, preservingCurrentMatch: Bool = false) {
        findSession.update(
            query: query, in: markdownDocument.text, caret: containerTextView.topVisibleOffset,
            preservingCurrentMatch: preservingCurrentMatch
        )
    }

    private func presentFindResults(revealingMatches: Bool) {
        let matches = findSession.matches
        let currentMatch = findSession.currentMatch
        let highlightChanged = documentPanes.contains {
            $0.textView.searchHits != matches || $0.textView.currentSearchHit != currentMatch
        }
        for pane in documentPanes {
            pane.textView.setSearchHits(matches, revealingMatches: revealingMatches)
            pane.textView.currentSearchHit = currentMatch
        }
        visibleFindBar?.statusText = findSession.statusText
        visibleFindBar?.isQueryValid = FindEngine.isValid(currentFindQuery)
        if highlightChanged { refreshDensityBands() }
    }

    private func clearFindHighlights() {
        for pane in documentPanes {
            pane.textView.searchHits = []
            pane.textView.currentSearchHit = nil
        }
    }

    private func suspendFindPresentation(_ bar: FindBarView) {
        cancelFindWork()
        // A typed query may still be debouncing when the bar is dismissed.
        // Remember it for Find Next without painting it or moving the page.
        if bar.currentQuery != currentFindQuery {
            updateFindSession(bar.currentQuery, preservingCurrentMatch: true)
        }
        clearFindHighlights()
        refreshDensityBands()
    }

    func runFind(_ query: FindQuery, scrollToMatch: Bool = true) {
        cancelFindWork()
        updateFindSession(query, preservingCurrentMatch: !scrollToMatch)
        if scrollToMatch || visibleFindBar != nil {
            presentFindResults(revealingMatches: scrollToMatch)
        }
        refreshSiblingSearch(for: query)
        if scrollToMatch, let match = findSession.currentMatch {
            revealFindMatch(match, animated: false)
        }
    }

    func advanceFind(forward: Bool) {
        let query = visibleFindBar?.currentQuery ?? currentFindQuery.resolvingScope(findSelectionScope)
        guard !query.isEmpty else { return }
        let queryWasPending = findQueryWorkItem != nil
        cancelFindWork()
        // Navigation always reads current source, even inside either debounce.
        updateFindSession(query, preservingCurrentMatch: true)
        if queryWasPending { refreshSiblingSearch(for: query) }
        let match = findSession.advance(forward: forward)
        if let match { recordJump(to: match.location, label: "Search hit") }
        if visibleFindBar != nil { presentFindResults(revealingMatches: true) }
        else {
            for pane in documentPanes { pane.textView.currentSearchHit = match }
        }
        guard let match else { return }
        revealFindMatch(match, animated: true)
    }

    private func revealFindMatch(_ match: NSRange, animated: Bool) {
        prepareForExplicitNavigation()
        let source = containerTextView
        // After an edit TextKit may still estimate the lines above a distant hit.
        // Resolve the height within the renderer's layout budget before choosing the scroll target.
        if let rect = source.rect(forOffset: match.location), !source.visibleRect.intersects(rect) {
            source.resizeToFitContent()
        }
        source.scroll(toOffset: match.location, position: .center, animated: animated)
        synchronizePanes(from: source)
    }

    // MARK: - Navigation

    func readingHistoryEntry(label: String) -> JumpHistory.Entry {
        markdownDocument.ensureParsedCurrent()
        let offset = containerTextView.topVisibleOffset
        return JumpHistory.Entry(
            url: markdownDocument.url, offset: offset, label: label,
            anchor: ScrollAnchoring.anchor(for: offset, in: markdownDocument.parsed)
        )
    }

    func recordJump(to offset: Int, label: String) {
        jumpHistory.record(
            from: readingHistoryEntry(label: "Reading position"),
            to: JumpHistory.Entry(
                url: markdownDocument.url, offset: offset, label: label,
                anchor: ScrollAnchoring.anchor(for: offset, in: markdownDocument.parsed)
            )
        )
    }

    func cancelInitialReadingRestore() {
        initialRestoreGeneration &+= 1
        pendingInitialRestoreOffset = nil
        deferredInitialRestoreOffset = nil
        initialRestoreViewportY = nil
    }

    func prepareForExplicitNavigation() {
        let needsInitialGeometry = pendingInitialRestoreOffset != nil || deferredInitialRestoreOffset != nil
        cancelInitialReadingRestore()
        guard needsInitialGeometry else { return }
        // A link or history hop can arrive before the scheduled first display.
        // Establish the new document's height before scrolling clamps against
        // the old buffer's short frame. Large documents keep estimated height
        // through resizeToFitContent's existing lazy-layout budget.
        window?.layoutIfNeeded()
        rootView.layoutSubtreeIfNeeded()
        for pane in documentPanes {
            pane.layoutSubtreeIfNeeded()
            pane.textView.resizeToFitContent()
        }
    }

    func jump(to offset: Int, label: String, animated: Bool = true) {
        recordJump(to: offset, label: label)
        prepareForExplicitNavigation()
        let source = containerTextView
        // `.visible`: a jump to a target that is already on screen (a task in the
        // panel, a heading in the outline, a footnote below) must not move the
        // page at all — centring it yanks everything the reader was looking at
        // out from under them.  Off-screen targets get the minimal scroll that
        // brings them in, not a reframe.  Back/Forward keep `.center`: those
        // restore a *recorded* reading position, which is a deliberate reframe.
        source.scroll(toOffset: offset, position: .visible, animated: animated)
        synchronizePanes(from: source)
        refreshBreadcrumb()
    }

    private func restoreHistoryEntry(_ entry: JumpHistory.Entry) -> Bool {
        let changesDocument = entry.url.map { url in
            markdownDocument.url.map { !FileIdentity.sameFile($0, url) } ?? true
        } ?? false
        let destination: DocumentWindowController
        if changesDocument, let url = entry.url {
            guard let opened = openInPlace(url, recordingHistory: false) else { return false }
            destination = opened
        } else {
            destination = self
        }
        destination.restoreHistoryAnchor(entry, changesDocument: changesDocument)
        // A tab switch leaves each tab's trail at its own current document.
        return destination === self
    }

    private func restoreHistoryAnchor(_ entry: JumpHistory.Entry, changesDocument: Bool) {
        markdownDocument.ensureParsedCurrent()
        prepareForExplicitNavigation()
        let offset = entry.anchor.map { ScrollAnchoring.offset(for: $0, in: markdownDocument.parsed) }
            ?? entry.offset
        let source = containerTextView
        source.scroll(toOffset: offset, position: .top, animated: false)
        synchronizePanes(from: source, viewport: changesDocument)
    }

    func goBack() {
        jumpHistory.updateCurrent(readingHistoryEntry(label: "Reading position"))
        _ = jumpHistory.goBack(accept: restoreHistoryEntry)
    }

    func goForward() {
        jumpHistory.updateCurrent(readingHistoryEntry(label: "Reading position"))
        _ = jumpHistory.goForward(accept: restoreHistoryEntry)
    }

    // MARK: - Split view (§9.3)

    func setSplitView(_ enabled: Bool) {
        if (splitContainer != nil) != enabled { toggleSplitView() }
    }

    func toggleSplitView() {
        if let split = splitViewContainer {
            // Preserve the pane the user was actually working in. Removing a
            // focused split pane without handing its caret and camera back to
            // the primary leaves the window with no text first responder, so
            // the next native key command appears to do nothing.
            let active = containerTextView
            let anchor = active.captureViewportAnchor()
            synchronizePanes(from: active, selection: true)
            focusDimmingViews.removeAll { view in
                if view.superview === splitContainer {
                    view.removeFromSuperview()
                    return true
                }
                return false
            }
            primaryContainer.removeFromSuperview()
            split.removeFromSuperview()
            splitViewContainer = nil
            splitContainer = nil
            primaryContainer.translatesAutoresizingMaskIntoConstraints = false
            documentArea.addSubview(primaryContainer)
            NSLayoutConstraint.activate([
                primaryContainer.leadingAnchor.constraint(equalTo: documentArea.leadingAnchor),
                primaryContainer.trailingAnchor.constraint(equalTo: documentArea.trailingAnchor),
                primaryContainer.topAnchor.constraint(equalTo: documentArea.topAnchor),
                primaryContainer.bottomAnchor.constraint(equalTo: documentArea.bottomAnchor),
            ])
            rootView.layoutSubtreeIfNeeded()
            primaryContainer.textView.resizeToFitContent()
            // Reflowing from half-width back to full-width changes physical Y
            // geometry. Restore by source anchor after that reflow, not only
            // while both panes still had their split widths.
            primaryContainer.textView.restoreReadingPosition(anchor)
            markdownDocument.state.splitViewEnabled = false
            notePresentationStateChanged()
            window?.makeFirstResponder(primaryContainer.textView)
            return
        }

        // Two panes over the same buffer — the second primaryContainer shares the
        // document's storage, so an edit in one appears in the other with no
        // synchronisation code at all (§3.1 paying off).
        let source = containerTextView
        let sourceViewportOffset = source.topVisibleOffset
        let second = MarkdownContainerView(
            storage: markdownDocument.storage,
            styleSheet: activeStyleSheet,
            sharingPresentationOf: source
        )
        second.textView.markdownDelegate = self
        wireKeyEventHandler(second.textView)
        configureLocalAssetAccess(for: second.textView, documentURL: markdownDocument.url)
        second.textView.setSourceSelectedRanges(source.sourceSelectedRanges)
        splitContainer = second

        let split = ThemedSplitView(
            styleSheet: activeStyleSheet,
            minimumPaneLength: RenderMetrics.minimumProseWidth + RenderMetrics.codeBleed
                + RenderMetrics.gutterWidth + RenderMetrics.revealSlack
        )
        split.translatesAutoresizingMaskIntoConstraints = false

        primaryContainer.removeFromSuperview()
        primaryContainer.translatesAutoresizingMaskIntoConstraints = true
        second.translatesAutoresizingMaskIntoConstraints = true
        split.addArrangedSubview(primaryContainer)
        split.addArrangedSubview(second)
        documentArea.addSubview(split)
        NSLayoutConstraint.activate([
            split.leadingAnchor.constraint(equalTo: documentArea.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: documentArea.trailingAnchor),
            split.topAnchor.constraint(equalTo: documentArea.topAnchor),
            split.bottomAnchor.constraint(equalTo: documentArea.bottomAnchor),
        ])
        rootView.layoutSubtreeIfNeeded()
        split.setPosition(max(1, split.bounds.width / 2), ofDividerAt: 0)
        // A detached text view has no viewport geometry, so scrolling it before
        // `addArrangedSubview` silently lands at the document start. Establish
        // the final pane widths first, then restore the source-space reading
        // position the user was at when they opened the split.
        split.layoutSubtreeIfNeeded()
        second.textView.resizeToFitContent()
        second.textView.scroll(toOffset: sourceViewportOffset, position: .top, animated: false)
        splitViewContainer = split
        markdownDocument.state.splitViewEnabled = true
        notePresentationStateChanged()
        if isFocusModeEnabled { installFocusDimmingView(in: second) }
        synchronizePanes(from: source)
    }

    private func installFocusDimmingView(in container: MarkdownContainerView) {
        guard !focusDimmingViews.contains(where: { $0.superview === container }) else { return }
        let overlay = FocusDimmingView()
        overlay.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(overlay, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: container.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        overlay.alphaValue = activeStyleSheet.reduceMotion ? 1 : 0
        focusDimmingViews.append(overlay)
        Motion.run(reduceMotion: activeStyleSheet.reduceMotion, duration: Motion.quick) { _ in
            overlay.alphaValue = 1
        }
    }

    private func removeFocusDimmingViews(animated: Bool) {
        let views = focusDimmingViews
        focusDimmingViews.removeAll()
        let finish = {
            views.forEach { $0.removeFromSuperview() }
        }
        guard animated, !activeStyleSheet.reduceMotion else {
            finish()
            return
        }
        Motion.run(reduceMotion: false, duration: Motion.quick) { _ in
            views.forEach { $0.alphaValue = 0 }
        } completion: {
            finish()
        }
    }

    func updateFocusDimmingViews() {
        guard isFocusModeEnabled, !focusDimmingViews.isEmpty else { return }
        for overlay in focusDimmingViews {
            guard let container = overlay.superview else { continue }
            let textView = container.subviews.compactMap { $0 as? NSScrollView }
                .first?.documentView as? MarkdownTextView
            guard let textView else { continue }
            overlay.highlightRect = focusRect(for: textView, in: container)
        }
        focusDimmingViews.forEach { $0.needsDisplay = true }
    }

    private func focusRect(for textView: MarkdownTextView, in container: NSView) -> NSRect? {
        let storage = markdownDocument.text as NSString
        guard storage.length > 0 else { return nil }
        let offset = min(max(0, textView.sourceSelectedRange.location), storage.length - 1)
        let paragraph = storage.paragraphRange(for: NSRange(location: offset, length: 0))
        guard let start = textView.rect(forOffset: paragraph.location) else { return nil }
        let end = textView.rect(forOffset: max(paragraph.location, paragraph.upperBound - 1)) ?? start
        return textView.convert(start.union(end).insetBy(dx: -8, dy: -4), to: container)
    }

    // MARK: - Window lifecycle

    @discardableResult
    func confirmPendingChangesBeforeClose(markDiscardForWindowClose: Bool) -> Bool {
        discardChangesOnClose = false
        // The prompt runs a modal loop during which main-queue work items still
        // drain.  A pending autosave firing here would write the buffer before
        // the user has even answered "Save changes?", so retire it up front.
        autosaveWorkItem?.cancel()
        guard markdownDocument.isDirty, markdownDocument.url != nil else { return true }

        let alert = NSAlert()
        alert.messageText = L10n.tr("Save changes to %@?", markdownDocument.displayName)
        alert.informativeText = L10n.tr("Your changes will be lost if you don't save them.")
        alert.addButton(withTitle: L10n.tr("Save"))
        alert.addButton(withTitle: L10n.tr("Discard"))
        alert.addButton(withTitle: L10n.tr("Cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return saveDocument()
        case .alertSecondButtonReturn:
            discardChangesOnClose = markDiscardForWindowClose
            implicitSaveSuppressed = true
            if !markDiscardForWindowClose {
                markdownDocument.discardUnsavedChanges()
                if pendingConflict != nil { dismissConflictBar() }
            }
            return true
        default:
            return false
        }
    }

    @discardableResult
    func documentWillClose() -> Bool {
        guard discardChangesOnClose || !markdownDocument.isDirty || saveDocument() else { return false }
        WindowTrace.closed(window)
        // A restored document that was never shown has no views, observers or
        // selection state to retire.
        if pendingOpen != nil {
            pathResolution.unbindSurface()
            endInterfaceSession()
            NotificationCenter.default.removeObserver(self)
            themeObservation?.cancel()
            return true
        }
        if primaryContainer == nil {
            // The interface was released while this document was inactive:
            // the model still owns the file, watcher and persisted state.
            pathResolution.unbindSurface()
            pathResolution.cancelClearingDisabledState()
            endInterfaceSession()
            themeObservation?.cancel()
            markdownDocument.close()
            NotificationCenter.default.removeObserver(self)
            return true
        }
        discardChangesOnClose = false
        stopSpeaking()
        projectRefreshTimer?.invalidate()
        projectRefreshTimer = nil
        derivedUIRefreshWorkItem?.cancel()
        cancelFindWork()
        cancelSiblingSearch()
        autosaveWorkItem?.cancel()
        removeFocusDimmingViews(animated: false)
        removeFloatingSurface()
        let selection = primaryContainer.textView.sourceSelectedRange
        markdownDocument.state.selectionLocation = selection.location
        markdownDocument.state.selectionLength = selection.length
        markdownDocument.state.splitViewEnabled = splitViewContainer != nil
        pathResolution.unbindSurface()
        pathResolution.cancelClearingDisabledState()
        endInterfaceSession()
        for pane in documentPanes {
            pane.tearDownForInterfaceRelease()
        }
        markdownDocument.close()
        themeObservation?.cancel()
        NotificationCenter.default.removeObserver(self)
        return true
    }

    var isWindowPinned: Bool { isPinned }

    func togglePin() {
        isPinned.toggle()
        window?.level = isPinned ? .floating : .normal
    }

    func toggleFocusMode() {
        Preferences.shared.update { $0.focusMode.toggle() }
    }

    func applyFocusMode(_ enabled: Bool, animated: Bool) {
        if enabled {
            if !focusModeApplied {
                focusModeApplied = true
            }
            closeTaskPanel()
            window?.toolbar?.isVisible = false
            toolbarGlassBand?.isHidden = true
            densityGutterView.isHidden = true
            breadcrumbView.isHidden = true
            refreshChangeSummaryTopInset()
            documentPanes.forEach { installFocusDimmingView(in: $0) }
            updateFocusDimmingViews()
        } else {
            guard focusModeApplied else {
                window?.toolbar?.isVisible = true
                toolbarGlassBand?.isHidden = false
                densityGutterView.isHidden = false
                breadcrumbView.isHidden = false
                refreshChangeSummaryTopInset()
                return
            }
            removeFocusDimmingViews(animated: animated)
            window?.toolbar?.isVisible = true
            toolbarGlassBand?.isHidden = false
            densityGutterView.isHidden = false
            breadcrumbView.isHidden = false
            refreshChangeSummaryTopInset()
            focusModeApplied = false
        }
        refreshToolbarSelectionState()
    }
}

// MARK: - Window delegate

extension DocumentWindowController: NSWindowDelegate {
    func windowDidBecomeKey(_ notification: Notification) {
        // The switch itself is finished by DocumentActivationService, which
        // observes the same notification so both tab surfaces share one path.
        if let window { WindowTrace.shown(window) }
        refreshThemeResolution()
        restoreInitialReadingPositionIfReady()
        restoreFloatingPanelWindow()
        refreshToolbarSelectionState()
        if Preferences.shared.values.groupVerticalTabsByProject,
           Preferences.shared.values.verticalSidebarRefreshOnFocus {
            verticalTabsSidebar?.reloadProjects(withFeedback: false)
        }
    }

    /// Ordinary app switching is not dismissal. The surface keeps its state
    /// while another document is active, and its responder is restored when
    /// this window becomes key again.
    func windowDidResignKey(_ notification: Notification) {
        // Intentionally empty. Explicit close, Esc, the ring, or an outside
        // click owns dismissal; Cmd-Tab must not destroy work-in-progress.
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        markdownDocument.undoManager
    }

    func windowDidResize(_ notification: Notification) {
        updateSidebarForWindowWidth()
        // A resize reflows both presentations, so a swipe in flight is holding
        // stills that no longer describe the document. Ground it first.
        presentationSwipe.cancelInFlight()
        historySwipe.cancelInFlight()
        updateFocusDimmingViews()
        refitFloatingSurface()
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        if !isFocusModeEnabled { window?.toolbar?.isVisible = true }
        resettleDocumentSurface()
    }

    /// Leaving full screen restores the chrome the transition owns, and — like
    /// entering — resettles the document.  Without this the toolbar could come
    /// back hidden after a focus-mode round trip inside full screen.
    func windowDidExitFullScreen(_ notification: Notification) {
        if !isFocusModeEnabled { window?.toolbar?.isVisible = true }
        resettleDocumentSurface()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        resettleDocumentSurface()
    }

    func windowDidChangeBackingProperties(_ notification: Notification) {
        resettleDocumentSurface()
    }

    /// Re-primes the document after a transition that changed the window's
    /// size or surface out from under TextKit.
    ///
    /// TextKit 2 lays out lazily against a viewport it is told about.  A
    /// full-screen transition or a de-miniaturise hands the view a new bounds
    /// without a scroll gesture, so the viewport controller can be left
    /// holding fragments for geometry that no longer exists — which is how a
    /// window comes back from the Dock, or out of full screen, showing a blank
    /// or half-drawn page while the breadcrumb still names the right heading.
    /// A native scroll fixes it, which is precisely the tell that the layout
    /// pass, not the offset, is what went stale.
    private func resettleDocumentSurface() {
        rootView.layoutSubtreeIfNeeded()
        for pane in documentPanes {
            pane.layoutSubtreeIfNeeded()
            pane.textView.resizeToFitContent()
            pane.textView.prepareForDisplay()
            pane.textView.needsDisplay = true
            pane.scrollView.contentView.needsDisplay = true
        }
        updateBreadcrumbAndGutter()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        confirmPendingChangesBeforeClose(markDiscardForWindowClose: true)
    }

    func windowWillClose(_ notification: Notification) {
        projectRefreshTimer?.invalidate()
        projectRefreshTimer = nil
        // The window is gone regardless of what torn down; deregistration must
        // always run or AppDelegate.`windowControllers` keeps a dead controller
        // that can never be removed (§ Adapts the session registry).
        defer { onClose?() }
        _ = documentWillClose()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard window?.occlusionState.contains(.visible) == false else { return }
        // Occlusion is an implicit save, so it belongs to the autosave feature:
        // with the setting off (the default) a covered or miniaturized window
        // must never write, because an agent may be editing the same file.  A
        // discarded buffer is equally ineligible — the user just said no.
        guard Preferences.shared.values.autosaveEnabled,
              !implicitSaveSuppressed else { return }
        markdownDocument.saveIfNeeded()
    }
}

@MainActor
private final class FocusDimmingView: NSView {
    var highlightRect: NSRect?

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds)
        if let highlightRect {
            let cutout = NSBezierPath(roundedRect: highlightRect, xRadius: 6, yRadius: 6)
            path.append(cutout)
            path.windingRule = .evenOdd
        }
        NSColor.black.withAlphaComponent(0.18).setFill()
        path.fill()
    }
}

/// Document chrome is laid out top-to-bottom.  Keeping the root flipped makes
/// its frame coordinates agree with the flipped Markdown container and avoids
/// inverted bar/document constraints.
/// The transient bar stack above the document. An empty NSStackView has no
/// intrinsic height, so Auto Layout could let it absorb the window height on
/// an ambiguous pass and shove the document row to the bottom. Reporting the
/// edge-inset height while empty keeps the layout deterministic without adding
/// a fake arranged subview the bar bookkeeping would have to account for.
private final class FloatingBarStackView: NSStackView {
    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        if arrangedSubviews.isEmpty {
            // The top 14 pt inset is clearance above a transient bar, not a
            // permanent band below the header. With no bar mounted the stack
            // must take no height so the content row meets the safe area.
            size.height = 0
        }
        return size
    }
}

private final class DocumentRootView: NSView {
    var backgroundColor: NSColor {
        didSet { needsDisplay = true }
    }

    init(backgroundColor: NSColor) {
        self.backgroundColor = backgroundColor
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        backgroundColor = .windowBackgroundColor
        super.init(coder: coder)
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        backgroundColor.setFill()
        dirtyRect.fill()
    }
}
