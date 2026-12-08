import AppKit

/// One implementation of "show this document" for every surface that can ask.
///
/// The vertical sidebar asks by row id; `down` (or opening an already-open
/// file) asks by window; the native horizontal tab bar is switched by AppKit
/// itself, so it arrives here as a focus change. All three end in the same two
/// methods: `orderFront` moves the window, `focusChanged` refreshes the
/// projection the sidebar draws and closes the click → key measurement.
///
/// Views never order windows themselves. A tab surface that wants a different
/// behaviour changes this service, not one of the call sites.
@MainActor
final class DocumentActivationService {
    /// Who asked for the document. Kept in the log line so a sidebar click is
    /// distinguishable from `down` asking for an already-open file.
    enum Origin: String {
        /// A click on a vertical sidebar row.
        case sidebar
        /// `down`, or opening a file that is already open.
        case existingDocument
    }

    /// Production instance. Tests substitute one whose presenter is a spy, so
    /// no fixture asks the WindowServer for focus.
    static var shared = DocumentActivationService()

    private let present: @MainActor (NSWindow) -> Void
    private let refresh: @MainActor () -> Void
    private var observers: [NSObjectProtocol] = []

    init(
        present: @escaping @MainActor (NSWindow) -> Void = DocumentActivationService.orderFront,
        refresh: @escaping @MainActor () -> Void = { OpenDocumentsModel.shared.refresh() }
    ) {
        self.present = present
        self.refresh = refresh
    }

    /// The single way a document window is brought forward. Selecting the
    /// tab-group member is the tab switch; `makeKeyAndOrderFront` covers a
    /// window that is not part of any group.
    static func orderFront(_ window: NSWindow) {
        if let group = window.tabGroup, group.selectedWindow !== window {
            group.selectedWindow = window
        }
        if !window.isKeyWindow {
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// A window came forward or went away. AppKit posts these for both tab
    /// surfaces, so this is where the native bar's switch joins the same path
    /// the sidebar takes.
    func installObservers() {
        guard observers.isEmpty else { return }
        TabSwitchTrace.installClickMonitor()
        let center = NotificationCenter.default
        for name in [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.didBecomeMainNotification,
            NSWindow.didResignMainNotification,
        ] {
            observers.append(center.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let window = notification.object as? NSWindow else { return }
                    self?.focusChanged(
                        window,
                        becameKey: name == NSWindow.didBecomeKeyNotification
                    )
                }
            })
        }
    }

    func activate(
        _ id: ObjectIdentifier,
        from source: NSWindow? = nil,
        origin: Origin = .sidebar
    ) {
        guard let window = OpenDocumentsModel.shared.items.first(where: { $0.id == id })?.window else {
            AppLog.write(
                .debug,
                "tabs",
                "activate missed origin=\(origin.rawValue) rows=\(OpenDocumentsModel.shared.items.count)"
            )
            return
        }
        activate(window: window, from: source, origin: origin)
    }

    /// `source` is the window the request came from — the one holding the tab
    /// bar that was clicked. A vertical placement shows one window, so the
    /// target takes the source's frame before it is ordered front: the window
    /// the reader moved is the window that displays the document they picked.
    func activate(window: NSWindow, from source: NSWindow? = nil, origin: Origin) {
        let groupSize = window.tabGroup?.windows.count ?? 0
        let wasSelected = window.tabGroup?.selectedWindow === window
        let placement = Preferences.shared.values.tabPlacement
        if placement.isVertical,
           let source,
           source !== window,
           source.isVisible,
           !source.styleMask.contains(.fullScreen),
           source.frame != window.frame {
            window.setFrame(source.frame, display: false)
        }
        present(window)
        if placement.isVertical {
            // One visible window: the document being left stays open, ordered
            // out, so the app still looks like a single window with tabs.
            TabGrouping.reveal(window, windows: documentWindows())
        }
        focusChanged(window, becameKey: true)
        // The state line that separates "the click did nothing" from "the
        // click was never delivered".
        AppLog.write(
            .debug,
            "tabs",
            "activate origin=\(origin.rawValue) group=\(groupSize)"
                + " wasSelected=\(wasSelected) keyIsTarget=\(window.isKeyWindow)"
        )
    }

    /// Refreshes the projection and, on a becoming-key event, finishes a
    /// pending tab click. Called by `activate` and by AppKit's notifications.
    func focusChanged(_ window: NSWindow, becameKey: Bool) {
        refresh()
        guard becameKey,
              OpenDocumentsModel.shared.items.contains(where: { $0.window === window })
        else { return }
        TabSwitchTrace.becameKey(window)
    }

    func activateNextDocument() { cycle(by: 1) }

    func activatePreviousDocument() { cycle(by: -1) }

    /// Cycles the open documents in open order. The tab surfaces never relied
    /// on a tab group for this, so it behaves the same for both placements.
    private func cycle(by offset: Int) {
        let items = OpenDocumentsModel.shared.items
        guard items.count > 1 else { return }
        let current = items.firstIndex(where: \.isActive) ?? 0
        let next = (current + offset + items.count) % items.count
        activate(items[next].id, from: NSApp.keyWindow, origin: .sidebar)
    }

    /// Closing goes through the window so unsaved-changes prompts keep their
    /// normal path; the projection refreshes when the window actually closes.
    func close(_ id: ObjectIdentifier) {
        guard let window = OpenDocumentsModel.shared.items.first(where: { $0.id == id })?.window
        else { return }
        // A prompt belongs to a window the reader can see.
        if !window.isVisible { window.orderFront(nil) }
        window.performClose(nil)
    }

    private func documentWindows() -> [NSWindow] {
        OpenDocumentsModel.openDocuments().compactMap(\.window)
    }
}
