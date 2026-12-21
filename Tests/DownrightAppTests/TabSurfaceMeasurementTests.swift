import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// A tab surface is a list, not a window width. Only the surface the placement
/// shows carries rows: a hidden strip's chips still report their combined
/// fitting width, and AppKit sizes the window to the content when a document is
/// installed, so a workspace grew to the sum of its tabs.
@Suite("Tab surface measurement", .serialized)
@MainActor
struct TabSurfaceMeasurementTests {
    /// The 1020 pt workspace width, clamped by whatever display runs the test.
    private static var expectedWindowWidth: CGFloat {
        min(1020, (NSScreen.main ?? NSScreen.screens[0]).visibleFrame.width)
    }

    private func withWorkspace(
        placement: TabPlacement,
        documents count: Int,
        _ body: (DocumentWorkspace) throws -> Void
    ) throws {
        let previousPreferences = Preferences.shared.values
        let previousDocuments = OpenDocumentsModel.openDocuments
        defer {
            Preferences.shared.update { $0 = previousPreferences }
            OpenDocumentsModel.openDocuments = previousDocuments
            OpenDocumentsModel.shared.refresh()
        }
        Preferences.shared.update { $0.tabPlacement = placement }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tabs-surface-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 1020, height: 780))
        defer { workspace.window?.orderOut(nil) }
        for index in 0..<count {
            let url = root.appendingPathComponent(
                "doc-\(index)-with-a-long-session-name-to-mimic-a-real-sidebar-row.md"
            )
            try Data("# Doc \(index)\n\nBody.\n".utf8).write(to: url)
            let document = DocumentWindowController(workspace: workspace, url: url, mode: .live)
            workspace.add(document, activate: false)
        }
        OpenDocumentsModel.openDocuments = { workspace.documents }
        workspace.window?.orderFront(nil)
        workspace.activate(workspace.documents[0])
        OpenDocumentsModel.shared.refresh()
        workspace.window?.layoutIfNeeded()
        workspace.window?.contentView?.layoutSubtreeIfNeeded()
        try body(workspace)
    }

    @Test func aVerticalWorkspaceStaysTheWidthItWasOpened() throws {
        try withWorkspace(placement: .verticalLeading, documents: 82) { workspace in
            let window = try #require(workspace.window)
            let sidebar = try #require(workspace.documents[0].verticalTabsSidebar)
            let bar = try #require(workspace.documents[0].horizontalTabsBar)

            #expect(sidebar.rowCountForTesting == 82)
            #expect(bar.chipCountForTesting == 0, "the hidden strip carries no chips")
            #expect(bar.fittingSize.width < 100)
            #expect(window.frame.width == Self.expectedWindowWidth, "tabs must not widen the window")
        }
    }

    @Test func aHorizontalWorkspaceStaysTheWidthItWasOpened() throws {
        try withWorkspace(placement: .horizontal, documents: 82) { workspace in
            let window = try #require(workspace.window)
            let sidebar = try #require(workspace.documents[0].verticalTabsSidebar)
            let bar = try #require(workspace.documents[0].horizontalTabsBar)

            #expect(sidebar.rowCountForTesting == 0, "the hidden sidebar carries no rows")
            #expect(bar.chipCountForTesting == 82)
            #expect(window.frame.width == Self.expectedWindowWidth, "chips must scroll, not widen the window")
        }
    }
}
