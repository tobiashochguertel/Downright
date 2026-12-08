import AppKit

/// The open documents, in the order they were opened, for the vertical tab
/// sidebar. AppKit still owns the windows and native tab groups; this is a
/// read-only projection plus the two actions a tab row needs.
@MainActor
final class OpenDocumentsModel {
    struct Item: Identifiable {
        let id: ObjectIdentifier
        let title: String
        let subtitle: String
        let url: URL?
        let isActive: Bool
        weak var window: NSWindow?
    }

    static let shared = OpenDocumentsModel()
    static let didChange = Notification.Name("com.ezzy.downright.openDocumentsDidChange")

    /// Brings one document window to the front. Selecting the tab-group member
    /// first is what swaps a tab; `makeKeyAndOrderFront` then covers a window
    /// that is not part of any group. Test seam: an offscreen fixture replaces
    /// this so a click never asks the WindowServer for focus.
    static var present: @MainActor (NSWindow) -> Void = { window in
        if let group = window.tabGroup, group.selectedWindow !== window {
            group.selectedWindow = window
        }
        if !window.isKeyWindow {
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// The open documents, in open order. Production asks the app delegate;
    /// tests register their own controllers instead of building an app.
    static var openDocuments: @MainActor () -> [DocumentWindowController] = {
        (NSApp.delegate as? AppDelegate)?.documentControllers ?? []
    }

    private(set) var items: [Item] = []
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        for name in [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.didBecomeMainNotification,
            NSWindow.didResignMainNotification,
        ] {
            observers.append(center.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
    }

    func refresh() {
        let key = NSApp.keyWindow
        let next = Self.openDocuments().compactMap { controller -> Item? in
            guard let window = controller.window, window.isVisible else { return nil }
            let url = controller.markdownDocument.url
            return Item(
                id: ObjectIdentifier(window),
                title: window.title.isEmpty
                    ? (url?.lastPathComponent ?? L10n.tr("Untitled"))
                    : window.title,
                subtitle: window.subtitle,
                url: url,
                isActive: window === key || (key == nil && window === NSApp.mainWindow),
                window: window
            )
        }
        items = next
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    func activate(_ id: ObjectIdentifier) {
        guard let window = items.first(where: { $0.id == id })?.window else {
            AppLog.write(.debug, "tabs", "activate missed rows=\(items.count)")
            return
        }
        let start = ContinuousClock.now
        // Recorded before the switch: whether the target was already the
        // selected tab, and whether the app ended up with it as key window, is
        // what separates "the click did nothing" from "the click was never
        // delivered".
        let groupSize = window.tabGroup?.windows.count ?? 0
        let wasSelected = window.tabGroup?.selectedWindow === window
        Self.present(window)
        refresh()
        AppLog.timing(
            "tabs",
            "activate rows=\(items.count) group=\(groupSize) wasSelected=\(wasSelected)"
                + " keyIsTarget=\(window.isKeyWindow)",
            start.duration(to: .now)
        )
    }

    /// Closing goes through the window so unsaved-changes prompts keep their
    /// normal path; the sidebar refreshes when the window actually closes.
    func close(_ id: ObjectIdentifier) {
        items.first(where: { $0.id == id })?.window?.performClose(nil)
    }
}
