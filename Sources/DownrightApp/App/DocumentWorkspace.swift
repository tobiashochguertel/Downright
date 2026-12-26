import AppKit
import MarkdownRender

/// One window and the documents it shows.
///
/// A workspace owns the `NSWindow`, the toolbar slot and the document list.
/// Documents are hosted view controllers plus their document model — not
/// windows. Activating a document installs its content view controller and
/// toolbar into the same window, which is why moving the window, resizing it,
/// entering full screen or switching Spaces never depends on which document is
/// showing.
///
/// Native macOS window tabs are therefore free for what they are for: the user
/// can merge two workspaces (two windows) into one tab group. Downright never
/// puts documents in a window tab group, and never hides a tab strip.
@MainActor
final class DocumentWorkspace: NSWindowController, NSWindowDelegate {
    private(set) var documents: [DocumentWindowController] = []
    private(set) var active: DocumentWindowController?

    /// Whether a document has ever been shown here. An empty workspace is a
    /// legitimate state once New Window exists; a workspace whose *last*
    /// document just left still closes, as it always has.
    private(set) var hasEverHeldDocument = false
    private var emptyView: WorkspaceEmptyView?
    /// How long an inactive document keeps its view hierarchy after another
    /// document becomes active. Overridable in tests.
    var inactiveReleaseDelay: TimeInterval = 300
    private var inactiveReleaseWorkItem: DispatchWorkItem?

    /// The document list changed (added, removed, activated).
    var onDocumentsChanged: (() -> Void)?
    /// The last document left the workspace; the window is about to close.
    var onEmpty: (() -> Void)?
    /// The window closed; the app drops the workspace from its registry.
    var onClose: (() -> Void)?
    /// Frame, screen or full-screen state changed. The session snapshot is
    /// written from this without waiting for quit.
    var onGeometryChanged: (() -> Void)?

    /// Set while `windowWillClose` tears the workspace down, so a document
    /// closing cannot be mistaken for a user closing the workspace.
    private(set) var isClosing = false

    /// The number this workspace is known by when it has no document to name
    /// it, so two empty windows are not both "New Window".
    var ordinal: Int = 1

    init(frame: NSRect) {
        let window = DocumentWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // AppKit's window-transform animations cannot settle in a source host
        // without NSApplication.run(); a running app keeps the normal policy.
        if NSApp?.isRunning != true { window.animationBehavior = .none }
        // `.preferred` here is about *workspaces*: the user may join two
        // Downright windows into native macOS tabs. Documents never reach this
        // window as tabs of their own.
        window.tabbingMode = .preferred
        // Session restoration is owned by DocumentStateStore, not by AppKit
        // window archives.
        window.isRestorable = false
        window.minSize = NSSize(width: 520, height: 400)
        super.init(window: window)
        window.applyThemeAppearance(for: ThemeStore.shared.current)
        window.backgroundColor = AppTheme.styleSheet().background
        window.delegate = self
        window.setContentSize(NSSize(width: 1020, height: 728))
        AppLog.write(
            .debug,
            "layout",
            "workspace created frame=\(window.frame.size) min=\(window.minSize)"
        )
        if let screen = window.screen ?? NSScreen.main {
            _ = window.cascadeTopLeft(
                from: NSPoint(x: screen.visibleFrame.minX + 80, y: screen.visibleFrame.maxY - 60)
            )
        } else {
            window.center()
        }
    }

    required init?(coder: NSCoder) { nil }

    // MARK: - Documents

    /// Monotonic opening ordinal; a restored document brings its own.
    private var nextOpenOrder = 1

    @discardableResult
    func add(_ document: DocumentWindowController, activate: Bool = true) -> DocumentWindowController {
        if document.openOrder == nil {
            document.openOrder = nextOpenOrder
        }
        nextOpenOrder = max(nextOpenOrder, (document.openOrder ?? 0) + 1)
        hasEverHeldDocument = true
        emptyView?.removeFromSuperview()
        emptyView = nil
        documents.append(document)
        if activate { self.activate(document) }
        onDocumentsChanged?()
        return document
    }

    /// Clears every document's opening-order badge and restarts ordinals at 1
    /// for the next opened document.
    func clearOpeningOrders() {
        nextOpenOrder = 1
        for document in documents { document.openOrder = nil }
        OpenDocumentsModel.shared.refresh()
        onDocumentsChanged?()
    }

    /// Installs one document into the window. Both tab surfaces call this; it
    /// is the only place a document becomes visible.
    func activate(_ document: DocumentWindowController, recordView: Bool = true) {
        guard documents.contains(where: { $0 === document }) else { return }
        guard let window else { return }
        // Every document controller is initialised on this shared window and
        // AppKit makes the newest NSWindowController its responder target.
        // Restore the workspace as the window's command target so menu
        // validation and shortcuts always reach the *active* document.
        if window.windowController !== self { window.windowController = self }
        if window.nextResponder !== self { window.nextResponder = self }
        do {
            try document.materializeIfNeeded()
        } catch {
            AppLog.write(.error, "document", "restore failed: \(error.localizedDescription)")
            return
        }
        let previous = active
        active = document
        if let content = document.hostedContentViewController?.view,
           window.contentView !== content {
            // Install the *view*, not the view controller. Assigning a content
            // view controller lets AppKit size the window to the new content's
            // fitting width — which for a tab surface is the sum of its rows —
            // so a workspace with many documents grew past the screen. A plain
            // content view is resized to the window instead, never the reverse.
            let frame = window.frame
            window.contentViewController = nil
            window.contentView = content
            window.setFrame(frame, display: false)
        }
        if let toolbar = document.documentToolbar, window.toolbar !== toolbar {
            window.toolbar = toolbar
        }
        document.didBecomeActiveDocument()
        window.delegate = self
        if !window.isKeyWindow { Self.present(window) }
        previous?.didResignActiveDocument()
        if recordView { compactOpeningOrderIfNeeded(for: document) }
        OpenDocumentsModel.shared.refresh()
        onDocumentsChanged?()
        scheduleInactiveInterfaceRelease()
    }

    /// When the opt-in preference is on, looking at an ordered document moves
    /// it one place earlier and re-indexes the ordered documents from 1.
    func compactOpeningOrderIfNeeded(for document: DocumentWindowController) {
        guard Preferences.shared.values.compactOpeningOrderAfterViewing,
              let currentOrder = document.openOrder, currentOrder > 1 else { return }
        let ordered = documents.enumerated()
            .filter { ($0.element.openOrder ?? 0) > 0 }
            .sorted {
                let lhs = $0.element.openOrder ?? 0
                let rhs = $1.element.openOrder ?? 0
                return lhs == rhs ? $0.offset < $1.offset : lhs < rhs
            }
            .map(\.element)
        guard let position = ordered.firstIndex(where: { $0 === document }), position > 0 else { return }
        var reordered = ordered
        let moved = reordered.remove(at: position)
        reordered.insert(moved, at: position - 1)
        var changed = false
        for (index, entry) in reordered.enumerated() where entry.openOrder != index + 1 {
            entry.openOrder = index + 1
            changed = true
        }
        guard changed else { return }
        nextOpenOrder = max(nextOpenOrder, reordered.count + 1)
    }

    /// Releases view hierarchies of documents that have been idle since the
    /// active document took the shared window. Their models keep running so
    /// switching back reconstructs the interface from persisted state.
    private func scheduleInactiveInterfaceRelease() {
        inactiveReleaseWorkItem?.cancel()
        guard documents.count > 1 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.inactiveReleaseWorkItem = nil
            self.releaseInactiveInterfaces()
        }
        inactiveReleaseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + inactiveReleaseDelay, execute: work)
    }

    /// Test seam and timer body: release every non-active document interface.
    func releaseInactiveInterfaces() {
        guard let active else { return }
        for document in documents where document !== active {
            document.releaseInterfaceForInactivity()
        }
    }

    /// Shows the empty surface. Called for a workspace created by New Window
    /// and for one restored from a session that had no documents.
    func showEmptySurface() {
        guard let window, documents.isEmpty else { return }
        if emptyView == nil {
            let view = WorkspaceEmptyView(styleSheet: .current)
            view.translatesAutoresizingMaskIntoConstraints = false
            view.onOpen = { [weak self] in self?.requestOpen() }
            view.onBrowse = { [weak self] in self?.requestOpen() }
            view.onOpenRecent = { [weak self] url in self?.onEmptySurfaceOpenRecent?(url) }
            view.recents = DocumentStateStore.shared.recents(limit: 8)
            let frame = window.frame
            window.contentViewController = nil
            window.contentView = view
            window.setFrame(frame, display: false)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor),
                view.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
                view.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor),
            ])
            window.title = L10n.tr("Window %lld", ordinal)
            window.subtitle = ""
            window.toolbar = nil
            emptyView = view
        }
        Self.present(window)
    }

    /// Shows a workspace window without taking the user's focus in a test host.
    ///
    /// `WindowInput` uses the same pair: become key inside this process, order
    /// behind, never ask the WindowServer to activate. A source-test host does
    /// not run `NSApplication.run()`, so `makeKeyAndOrderFront` only succeeds in
    /// pulling the keyboard away from whatever the user is doing.
    private static func present(_ window: NSWindow) {
        if ProcessInfo.processInfo.environment["DOWNRIGHT_TEST_HOST"] == "1" {
            window.becomeKey()
            window.orderBack(nil)
        } else {
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// Asks the app to run its open flow for this workspace.
    var onEmptySurfaceOpen: (() -> Void)?
    /// Asks the app to open one recent document into this workspace.
    var onEmptySurfaceOpenRecent: ((URL) -> Void)?

    private func requestOpen() {
        onEmptySurfaceOpen?()
    }

    /// Closes one document, leaving the window and the other documents alone.
    /// `confirm` is the save/discard prompt; tests pass their own decision.
    @discardableResult
    func closeDocument(
        _ document: DocumentWindowController,
        confirm: @escaping @MainActor (DocumentWindowController) -> Bool = {
            $0.confirmPendingChangesBeforeClose(markDiscardForWindowClose: false)
        }
    ) -> Bool {
        guard let index = documents.firstIndex(where: { $0 === document }) else { return false }
        guard confirm(document) else { return false }
        let wasActive = active === document
        documents.remove(at: index)
        document.didResignActiveDocument()
        _ = document.documentWillClose()
        if wasActive {
            active = nil
            if documents.indices.contains(index) {
                activate(documents[index])
            } else if let neighbour = documents.last {
                activate(neighbour)
            }
        }
        // The empty decision belongs to the *list*, not to which document was
        // showing: closing the last document of a restored workspace used to
        // leave a window with nothing in it, because that document was never
        // the active one.
        guard !documents.isEmpty else {
            OpenDocumentsModel.shared.refresh()
            if hasEverHeldDocument {
                onEmpty?()
            } else {
                showEmptySurface()
            }
            return true
        }
        OpenDocumentsModel.shared.refresh()
        onDocumentsChanged?()
        return true
    }

    /// Moves a document within the tab order, keeping the active document
    /// active. The order is the tab surfaces' order and the session's order, so
    /// it needs no separate storage.
    @discardableResult
    func move(_ document: DocumentWindowController, by offset: Int) -> Bool {
        guard let index = documents.firstIndex(where: { $0 === document }) else { return false }
        let target = index + offset
        guard documents.indices.contains(target) else { return false }
        documents.swapAt(index, target)
        OpenDocumentsModel.shared.refresh()
        onDocumentsChanged?()
        return true
    }

    /// Moves a document to an explicit position, which is what a drag reports.
    /// Clamped, so a drop past the last chip lands last rather than failing.
    @discardableResult
    func move(_ document: DocumentWindowController, to index: Int) -> Bool {
        guard let from = documents.firstIndex(where: { $0 === document }) else { return false }
        let target = min(max(index, 0), documents.count - 1)
        guard from != target else { return false }
        documents.remove(at: from)
        documents.insert(document, at: target)
        OpenDocumentsModel.shared.refresh()
        onDocumentsChanged?()
        return true
    }

    /// Closes every document except `keep` — the "I have twenty tabs and want
    /// one" move. A cancelled prompt leaves the rest alone.
    @discardableResult
    func closeOtherDocuments(than keep: DocumentWindowController) -> Bool {
        for document in documents where document !== keep {
            // `closeDocument` prompts and refuses on cancel; a refusal stops
            // the sweep rather than silently skipping one tab.
            guard closeDocument(document) else { return false }
        }
        return true
    }

    /// Closes every document in the workspace. The window closes too, the way
    /// closing the last document always has.
    @discardableResult
    func closeAllDocuments() -> Bool {
        for document in documents {
            guard closeDocument(document) else { return false }
        }
        return true
    }

    /// Closes the window without prompting. Callers have already resolved
    /// dirty documents (for example while replacing the live session).
    func closeImmediately() {
        isClosing = true
        window?.close()
    }

    /// Closes every document, then the window. A cancelled prompt keeps the
    /// workspace open with the documents that were not closed.
    @discardableResult
    func closeWorkspace() -> Bool {
        for document in documents where document.markdownDocument.isDirty {
            guard document.confirmPendingChangesBeforeClose(markDiscardForWindowClose: true) else {
                return false
            }
        }
        isClosing = true
        window?.close()
        return true
    }

    /// Logged because a window that refuses to shrink is otherwise invisible:
    /// this is the exact size AppKit proposes, and what we hand back.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        AppLog.write(
            .debug,
            "layout",
            "will resize to=\(frameSize) min=\(sender.minSize)"
                + " contentMin=\(sender.contentMinSize) frame=\(sender.frame.size)"
        )
        return frameSize
    }

    // MARK: - Window delegate: one window, forwarded to the active document

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if isClosing { return true }
        for document in documents where document.markdownDocument.isDirty {
            guard document.confirmPendingChangesBeforeClose(markDiscardForWindowClose: true) else {
                return false
            }
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        inactiveReleaseWorkItem?.cancel()
        inactiveReleaseWorkItem = nil
        isClosing = true
        let closing = documents
        documents.removeAll()
        active = nil
        for document in closing { _ = document.documentWillClose() }
        OpenDocumentsModel.shared.refresh()
        onClose?()
    }

    func windowDidBecomeKey(_ notification: Notification) { active?.windowDidBecomeKey(notification) }
    func windowDidResignKey(_ notification: Notification) { active?.windowDidResignKey(notification) }
    func windowDidMove(_ notification: Notification) { onGeometryChanged?() }
    func windowDidResize(_ notification: Notification) {
        active?.windowDidResize(notification)
        onGeometryChanged?()
    }
    func windowDidEndLiveResize(_ notification: Notification) { onGeometryChanged?() }
    func windowDidChangeScreen(_ notification: Notification) { onGeometryChanged?() }
    func windowDidEnterFullScreen(_ notification: Notification) {
        active?.windowDidEnterFullScreen(notification)
        onGeometryChanged?()
    }
    func windowDidExitFullScreen(_ notification: Notification) {
        active?.windowDidExitFullScreen(notification)
        onGeometryChanged?()
    }
    func windowDidDeminiaturize(_ notification: Notification) {
        active?.windowDidDeminiaturize(notification)
    }
    func windowDidChangeBackingProperties(_ notification: Notification) {
        active?.windowDidChangeBackingProperties(notification)
    }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        active?.windowDidChangeOcclusionState(notification)
    }
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        active?.windowWillReturnUndoManager(window)
    }
}

extension DocumentWorkspace: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let active { return active.validateMenuItem(menuItem) }
        return MainMenu.validate(
            menuItem,
            in: .applicationOnly(canCheckForUpdates: UpdateCoordinator.shared.canCheckForUpdates)
        )
    }
}

extension DocumentWorkspace: CommandResponder {
    @objc func performDownrightCommand(_ sender: Any?) {
        if let active {
            active.performDownrightCommand(sender)
            return
        }
        guard let item = sender as? NSMenuItem, let command = MainMenu.command(for: item) else { return }
        _ = (NSApp.delegate as? AppDelegate)?.handleApplicationCommand(command)
    }
}
