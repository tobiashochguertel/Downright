import AppKit

/// The open documents, in the order they were opened, for the vertical tab
/// sidebar. AppKit still owns the windows and native tab groups; this is a
/// read-only projection. Switching and closing are use cases and live in
/// `DocumentActivationService`, so both tab surfaces share one implementation.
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

    /// The open documents, in open order. Production asks the app delegate;
    /// tests register their own controllers instead of building an app.
    static var openDocuments: @MainActor () -> [DocumentWindowController] = {
        (NSApp.delegate as? AppDelegate)?.documentControllers ?? []
    }

    private(set) var items: [Item] = []

    private init() {}

    func refresh() {
        let key = NSApp.keyWindow
        // A vertical placement keeps one window visible and the rest ordered
        // out; those documents are still open and must stay in the list.
        let listsHiddenWindows = Preferences.shared.values.tabPlacement.isVertical
        let next = Self.openDocuments().compactMap { controller -> Item? in
            guard let window = controller.window,
                  window.isVisible || listsHiddenWindows
            else { return nil }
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
        guard next != items else { return }
        items = next
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}

extension OpenDocumentsModel.Item: Equatable {
    /// Identity, text and active state: what a row draws. A refresh that finds
    /// nothing new must not rebuild every row, because a rebuild during a
    /// mouse-down destroys the view AppKit is still tracking.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
            && lhs.title == rhs.title
            && lhs.subtitle == rhs.subtitle
            && lhs.url == rhs.url
            && lhs.isActive == rhs.isActive
    }
}
