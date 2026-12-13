import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// The tab placement is reachable from the View menu with the current value
/// checked, and a workspace with many documents can shed them in two gestures.
@Suite(.serialized)
@MainActor
struct TabPlacementMenuTests {
    private func menuItems() -> [NSMenuItem] {
        let menu = NSMenu(title: "Tab Placement")
        TabPlacementMenuDelegate.shared.menuNeedsUpdate(menu)
        return menu.items
    }

    @Test func everyPlacementIsInTheMenu() {
        let items = menuItems()
        #expect(items.count == TabPlacement.allCases.count)
        let represented = items.compactMap { $0.representedObject as? String }
        #expect(represented == TabPlacement.allCases.map(\.rawValue))
    }

    @Test func theCurrentPlacementIsChecked() {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }

        for placement in TabPlacement.allCases {
            Preferences.shared.update { $0.tabPlacement = placement }
            let checked = menuItems().filter { $0.state == .on }
            #expect(checked.count == 1, "exactly one placement is current")
            #expect(checked.first?.representedObject as? String == placement.rawValue)
        }
    }

    @Test func choosingAPlacementWritesTheOneSetting() {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update { $0.tabPlacement = .horizontal }

        let vertical = menuItems().first { ($0.representedObject as? String) == TabPlacement.verticalLeading.rawValue }
        guard let item = vertical, let app = NSApp?.delegate as? AppDelegate ?? Optional(AppDelegate()) else {
            Issue.record("no item")
            return
        }
        app.selectTabPlacement(item)

        #expect(Preferences.shared.values.tabPlacement == .verticalLeading)
    }
}

/// Close Others and Close All on a workspace with several documents.
@Suite(.serialized)
@MainActor
struct CloseDocumentsTests {
    private func workspace(with count: Int) throws -> (DocumentWorkspace, [URL]) {
        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 620))
        var urls: [URL] = []
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("close-docs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for index in 0..<count {
            let url = directory.appendingPathComponent("doc-\(index).md")
            try Data("# Doc \(index)\n\nText.\n".utf8).write(to: url)
            let document = DocumentWindowController(workspace: workspace, url: url, mode: .read)
            workspace.add(document, activate: index == 0)
            urls.append(url)
        }
        return (workspace, urls)
    }

    @Test func closeAllDocumentsIsInTheFileMenuWithAChord() {
        #expect(Command.closeAllDocuments.menu == .file)
        #expect(Command.closeOtherDocuments.menu == .file)
        let bindings = KeybindingDefaults.table[.closeAllDocuments] ?? []
        #expect(bindings.contains { $0.key == "w" && $0.modifiers == [.command, .option] })
    }

    @Test func closeOthersKeepsTheActiveDocument() throws {
        let (workspace, _) = try workspace(with: 4)
        defer { workspace.window?.orderOut(nil) }
        let keep = try #require(workspace.active)

        #expect(workspace.closeOtherDocuments(than: keep))

        #expect(workspace.documents.count == 1)
        #expect(workspace.active === keep)
        #expect(workspace.window?.isVisible == true, "the workspace stays open with its one document")
    }

    @Test func closeAllEmptiesTheWorkspaceAndClosesIt() throws {
        let (workspace, _) = try workspace(with: 3)
        var closed = false
        workspace.onEmpty = { closed = true }

        #expect(workspace.closeAllDocuments())

        #expect(workspace.documents.isEmpty)
        #expect(closed, "a workspace that held documents closes when they all go")
        workspace.window?.orderOut(nil)
    }

    @Test func aRefusedPromptStopsTheSweep() throws {
        let (workspace, _) = try workspace(with: 3)
        defer { workspace.window?.orderOut(nil) }
        let keep = try #require(workspace.active)

        // A confirm that refuses: nothing is closed.
        for document in workspace.documents where document !== keep {
            #expect(!workspace.closeDocument(document, confirm: { _ in false }))
        }
        #expect(workspace.documents.count == 3)
    }
}
