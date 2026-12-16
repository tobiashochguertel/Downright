import AppKit
import Foundation
import NativeUITestSupport
import Testing

@testable import DownrightApp

/// Both tab surfaces ask the same service, and the service installs the chosen
/// document in its workspace window. A click on a row is a real AppKit event.
@Suite("Document activation", .serialized)
@MainActor
struct DocumentActivationServiceTests {
    private func withWorkspace(
        _ names: [String],
        placement: TabPlacement = .verticalLeading,
        _ body: (DocumentWorkspace, [DocumentWindowController], URL) throws -> Void
    ) throws {
        let previousPreferences = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previousPreferences } }
        Preferences.shared.update { $0.tabPlacement = placement }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("activation-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let previousDocuments = OpenDocumentsModel.openDocuments
        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
        defer {
            OpenDocumentsModel.openDocuments = previousDocuments
            workspace.window?.orderOut(nil)
            OpenDocumentsModel.shared.refresh()
        }

        var documents: [DocumentWindowController] = []
        for (index, name) in names.enumerated() {
            let url = root.appendingPathComponent(name)
            try Data("# \(name)\n\nBody.\n".utf8).write(to: url)
            let document = DocumentWindowController(workspace: workspace)
            try document.open(url, mode: .live)
            workspace.add(document, activate: index == 0)
            documents.append(document)
        }
        OpenDocumentsModel.openDocuments = { documents }
        OpenDocumentsModel.shared.refresh()
        try body(workspace, documents, root)
    }

    @Test func activatingSwapsTheDocumentInsideTheSameWindow() throws {
        try withWorkspace(["One.md", "Two.md"]) { workspace, documents, _ in
            let window = try #require(workspace.window)
            window.layoutIfNeeded()
            window.contentView?.layoutSubtreeIfNeeded()
            let frame = window.frame

            DocumentActivationService.shared.activate(ObjectIdentifier(documents[1]))

            #expect(workspace.active === documents[1])
            #expect(window.contentView === documents[1].hostedContentViewController?.view)
            #expect(window.toolbar === documents[1].documentToolbar)
            #expect(window.frame == frame)
        }
    }

    @Test func theKeyboardCycleWalksTheOpenDocuments() throws {
        try withWorkspace(["One.md", "Two.md"]) { workspace, documents, _ in
            workspace.activate(documents[0])

            DocumentActivationService.shared.activateNextDocument()
            #expect(workspace.active === documents[1])

            DocumentActivationService.shared.activateNextDocument()
            #expect(workspace.active === documents[0], "cycling wraps")

            DocumentActivationService.shared.activatePreviousDocument()
            #expect(workspace.active === documents[1])
        }
    }

    @Test func anUnknownDocumentIsIgnored() throws {
        try withWorkspace(["One.md"]) { workspace, documents, _ in
            DocumentActivationService.shared.activate(ObjectIdentifier(NSObject()))

            #expect(workspace.active === documents[0])
        }
    }

    @Test func closingThroughTheServiceLeavesTheOtherDocuments() throws {
        try withWorkspace(["One.md", "Two.md"]) { workspace, documents, _ in
            #expect(DocumentActivationService.shared.close(ObjectIdentifier(documents[0])))

            #expect(workspace.documents.count == 1)
            #expect(workspace.active === documents[1])
            #expect(workspace.window?.isVisible == true)
        }
    }

    @Test func clickingAVerticalRowActivatesItsDocument() throws {
        try withWorkspace(["One.md", "Two.md"]) { workspace, documents, _ in
            let window = try #require(workspace.window)
            window.layoutIfNeeded()
            window.contentView?.layoutSubtreeIfNeeded()
            let sidebar = try #require(documents[0].verticalTabsSidebar)
            sidebar.layoutSubtreeIfNeeded()
            #expect(sidebar.rowCountForTesting == 2)
            let second = ObjectIdentifier(documents[1])
            let clickedRow = try #require(sidebar.rowViewForTesting(second))
            let point = try #require(sidebar.rowClickPointForTesting(second))

            try WindowInput(window).click(at: point)

            #expect(workspace.active === documents[1])
            #expect(
                sidebar.rowViewForTesting(second) === clickedRow,
                "activation must update the clicked row, not rebuild it during mouse-down"
            )
            #expect(clickedRow.superview != nil, "the clicked row stays in the hierarchy")
        }
    }
}
