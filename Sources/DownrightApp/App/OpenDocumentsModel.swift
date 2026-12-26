import AppKit

/// The open documents of the front workspace, in the order they were opened.
///
/// Documents are not windows: an item is identified by its controller, and the
/// active one is the document its workspace installed in the window. Switching
/// and closing are use cases and live in `DocumentActivationService` /
/// `DocumentWorkspace`, so both tab surfaces share one implementation.
@MainActor
final class OpenDocumentsModel {
    struct Item: Identifiable {
        /// The document controller, not its window.
        let id: ObjectIdentifier
        let title: String
        let subtitle: String
        let url: URL?
        let isActive: Bool
        /// Stable opening order, shown as the sidebar badge and available to
        /// the document sort. Zero for a fixture that does not care.
        let openOrder: Int
        /// Unread external-change marks, used by the project activity badge.
        let unreadChangeCount: Int

        init(
            id: ObjectIdentifier, title: String, subtitle: String,
            url: URL?, isActive: Bool, openOrder: Int = 0,
            unreadChangeCount: Int = 0
        ) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.url = url
            self.isActive = isActive
            self.openOrder = openOrder
            self.unreadChangeCount = unreadChangeCount
        }
    }

    static let shared = OpenDocumentsModel()
    static let didChange = Notification.Name("com.ezzy.downright.openDocumentsDidChange")

    /// The documents the tab surface lists. Production asks the front
    /// workspace; tests register their own controllers.
    static var openDocuments: @MainActor () -> [DocumentWindowController] = {
        (NSApp.delegate as? AppDelegate)?.activeWorkspace?.documents ?? []
    }

    private(set) var controllers: [DocumentWindowController] = []
    private(set) var items: [Item] = []

    private init() {}

    func refresh() {
        let nextControllers = Self.openDocuments()
        let next = nextControllers.map { controller in
            Item(
                id: ObjectIdentifier(controller),
                title: controller.displayTitle,
                subtitle: controller.displaySubtitle,
                url: controller.documentURL,
                isActive: controller.isActiveDocument,
                openOrder: controller.openOrder ?? 0,
                unreadChangeCount: controller.markdownDocument.changes.unreadCount
            )
        }
        controllers = nextControllers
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
            && lhs.openOrder == rhs.openOrder
            && lhs.unreadChangeCount == rhs.unreadChangeCount
    }
}
