import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// The row's right-click menu acts on the document under the pointer, not on
/// whichever document happens to be active.
@Suite("Sidebar document context menu", .serialized)
@MainActor
struct SidebarDocumentContextMenuTests {
    private func withWorkspace(
        _ body: (DocumentWorkspace, DocumentWindowController, DocumentWindowController) throws -> Void
    ) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("context-menu-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let one = root.appendingPathComponent("one.md")
        let two = root.appendingPathComponent("two.md")
        try Data("# One\n".utf8).write(to: one)
        try Data("# Two\n".utf8).write(to: two)

        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 620))
        defer { workspace.window?.orderOut(nil) }
        let first = DocumentWindowController(workspace: workspace, url: one, mode: .live)
        let second = DocumentWindowController(workspace: workspace, url: two, mode: .live)
        workspace.add(first, activate: true)
        workspace.add(second, activate: false)
        try body(workspace, first, second)
    }

    @Test func theMenuTargetsTheClickedDocument() throws {
        try withWorkspace { workspace, first, second in
            let menu = try #require(first.documentContextMenu(for: ObjectIdentifier(second)))
            func item(_ title: String) throws -> NSMenuItem {
                try #require(menu.items.first { $0.title == title }, "missing \(title)")
            }

            for title in [
                L10n.tr("Open"), L10n.tr("Close"), L10n.tr("Close Others"),
                L10n.tr("Close All"), L10n.tr("Reveal in Finder"),
                L10n.tr("Copy File Path"), L10n.tr("Refresh Project Groups"),
            ] {
                _ = try item(title)
            }
            // The second document is last: it can move left, not right.
            #expect(try item(L10n.tr("Move Tab Left")).isEnabled)
            #expect(!(try item(L10n.tr("Move Tab Right")).isEnabled))
            #expect(try item(L10n.tr("Copy File Path")).isEnabled)
            #expect(workspace.active === first, "building a menu does not switch documents")

            let firstMenu = try #require(first.documentContextMenu(for: ObjectIdentifier(first)))
            let firstLeft = try #require(firstMenu.items.first { $0.title == L10n.tr("Move Tab Left") })
            #expect(!firstLeft.isEnabled)
        }
    }
}
