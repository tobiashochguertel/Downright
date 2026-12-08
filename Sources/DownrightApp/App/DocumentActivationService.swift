import AppKit

/// One implementation of "show this document" for every surface that can ask:
/// the vertical sidebar, the horizontal bar, and the Window menu's cycling.
///
/// A document is not a window. The workspace owns the window and installs the
/// document's content and toolbar into it, so the window keeps its position,
/// size, full-screen state and Space while the document behind it changes.
@MainActor
final class DocumentActivationService {
    /// Who asked for the document. Kept in the log line.
    enum Origin: String {
        /// A click on a vertical sidebar row.
        case sidebar
        /// A click on a horizontal tab.
        case horizontalBar
        /// Ctrl-Tab / Ctrl-Shift-Tab.
        case keyboard
        /// `down`, or opening a file that is already open.
        case existingDocument
    }

    /// Production instance. Tests substitute one whose workspace is a fixture.
    static var shared = DocumentActivationService()

    func activate(
        _ id: ObjectIdentifier,
        origin: Origin = .sidebar
    ) {
        guard let document = OpenDocumentsModel.shared.controllers.first(where: {
            ObjectIdentifier($0) == id
        }) else {
            AppLog.write(
                .debug,
                "tabs",
                "activate missed origin=\(origin.rawValue) rows=\(OpenDocumentsModel.shared.controllers.count)"
            )
            return
        }
        activate(document: document, origin: origin)
    }

    /// The one activation path. The sidebar and the horizontal bar reach it by
    /// id; `down` and a link to an already-open file reach it by document.
    func activate(document: DocumentWindowController, origin: Origin) {
        guard let workspace = document.workspace else { return }
        workspace.activate(document)
        TabSwitchTrace.finish(activated: ObjectIdentifier(document))
        AppLog.write(
            .debug,
            "tabs",
            "activate origin=\(origin.rawValue) documents=\(workspace.documents.count)"
                + " active=\(workspace.active === document)"
        )
    }

    func activateNextDocument() { cycle(by: 1) }

    func activatePreviousDocument() { cycle(by: -1) }

    /// Cycles the open documents in open order. Both tab surfaces use the same
    /// list, so this behaves identically for either placement.
    private func cycle(by offset: Int) {
        let documents = OpenDocumentsModel.shared.controllers
        guard documents.count > 1,
              let workspace = documents.first?.workspace,
              let current = workspace.active.flatMap({ active in
                  documents.firstIndex { $0 === active }
              })
        else { return }
        let next = (current + offset + documents.count) % documents.count
        activate(
            ObjectIdentifier(documents[next]),
            origin: .keyboard
        )
    }

    /// Closes one document; the workspace keeps the window for the others.
    @discardableResult
    func close(_ id: ObjectIdentifier) -> Bool {
        guard let document = OpenDocumentsModel.shared.controllers.first(where: {
            ObjectIdentifier($0) == id
        }), let workspace = document.workspace else { return false }
        return workspace.closeDocument(document)
    }
}
