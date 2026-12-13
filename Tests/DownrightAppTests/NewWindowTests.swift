import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// New Window makes a second workspace, and quitting with several of them
/// restores every one — including a window that holds no document yet.
@Suite(.serialized)
@MainActor
struct NewWindowTests {
    private func backingUpSession<T>(_ body: () throws -> T) rethrows -> T {
        let file = AppPaths.sessionFile
        let saved = try? Data(contentsOf: file)
        defer {
            if let saved {
                try? saved.write(to: file, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: file)
            }
        }
        return try body()
    }

    private func sampleDocument() throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("new-window-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("doc.md")
        try Data("# Doc\n\nOne paragraph.\n".utf8).write(to: url)
        return url
    }

    @Test func theCommandIsInTheFileMenuWithItsOwnShortcut() {
        #expect(Command.newWindow.menu == .file)
        #expect(Command.newWindow.requires == .always)
        #expect(Command.newWindow.title == "New Window")
        let windowBindings = KeybindingDefaults.table[.newWindow] ?? []
        #expect(windowBindings.contains { $0.key == "n" && $0.modifiers == [.command, .shift] })
        // New… keeps Cmd-N, so nothing the reader already knows moves.
        let documentBindings = KeybindingDefaults.table[.newDocument] ?? []
        #expect(documentBindings.contains { $0.key == "n" && $0.modifiers == [.command] })
    }

    @Test func aNewWindowIsEmptyAndShowsTheWayIn() {
        let app = AppDelegate()
        let workspace = app.newWorkspace()

        #expect(app.workspaceCountForTesting >= 1)
        #expect(workspace.documents.isEmpty)
        #expect(!workspace.hasEverHeldDocument)
        #expect(workspace.window?.contentView is WorkspaceEmptyView)
        workspace.window?.orderOut(nil)
    }

    @Test func closingTheLastDocumentStillClosesATwoDocumentWorkspace() throws {
        // The empty-workspace exception must not change the old behaviour:
        // a workspace whose only document leaves still closes.
        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 620))
        let url = try sampleDocument()
        let document = DocumentWindowController(workspace: workspace, url: url, mode: .read)
        workspace.add(document, activate: false)
        #expect(workspace.hasEverHeldDocument)

        var closed = false
        workspace.onEmpty = { closed = true }
        workspace.closeDocument(document, confirm: { _ in true })

        #expect(closed, "a workspace that held a document still closes when its last one leaves")
        workspace.window?.orderOut(nil)
    }

    @Test func quittingSavesEveryWorkspaceIncludingAnEmptyOne() throws {
        try backingUpSession {
            let app = AppDelegate()
            let empty = app.newWorkspace()
            let url = try sampleDocument()
            let withDocument = app.newWorkspace()
            _ = try app.open(url, mode: .read, disposition: .tab, tabbingWith: withDocument.window)
            #expect(app.workspaceCountForTesting >= 2)

            app.saveSession()

            let data = try #require(try? Data(contentsOf: AppPaths.sessionFile))
            let saved = try JSONDecoder().decode([SessionWorkspace].self, from: data)
            #expect(saved.count == 2, "both windows are written, not just the front one")
            #expect(saved.contains { $0.documents.isEmpty }, "the empty window is part of the session")
            #expect(saved.contains { $0.documents.count == 1 })

            empty.window?.orderOut(nil)
            withDocument.window?.orderOut(nil)
        }
    }

    @Test func restoringBringsEveryWorkspaceBack() throws {
        try backingUpSession {
            let writing = AppDelegate()
            let empty = writing.newWorkspace()
            let url = try sampleDocument()
            let hosting = writing.newWorkspace()
            _ = try writing.open(url, mode: .read, disposition: .tab, tabbingWith: hosting.window)
            writing.saveSession()
            empty.window?.orderOut(nil)
            hosting.window?.orderOut(nil)

            let reading = AppDelegate()
            let restored = reading.restoreSession()

            #expect(restored)
            #expect(reading.workspaceCountForTesting == 2, "one window per saved workspace")
            #expect(reading.documentControllers.count == 1)
            for workspace in reading.workspacesForTesting { workspace.window?.orderOut(nil) }
        }
    }
}
