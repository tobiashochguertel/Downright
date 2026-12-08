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
                url: controller.markdownDocument.url,
                isActive: controller.isActiveDocument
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
    }
}
