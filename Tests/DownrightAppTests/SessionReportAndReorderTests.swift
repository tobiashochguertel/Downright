import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// A session that lost files says so once, and a very large one is reported as
/// large. The restore itself stays lazy — only the active document is built.
@Suite(.serialized)
@MainActor
struct SessionReportTests {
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

    private func directory() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("session-report-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeSession(_ workspaces: [SessionWorkspace]) throws {
        try JSONEncoder().encode(workspaces).write(to: AppPaths.sessionFile, options: .atomic)
    }

    private func entry(_ paths: [String]) -> SessionWorkspace {
        SessionWorkspace(
            frame: NSStringFromRect(NSRect(x: 0, y: 0, width: 900, height: 620)),
            fullScreen: nil,
            activeIndex: 0,
            documents: paths.map { SessionDocument(path: $0, mode: "read") },
            tabGroup: nil
        )
    }

    @Test func aMissingFileIsExplainedInOneWarning() throws {
        try backingUpSession {
            let root = try directory()
            let present = root.appendingPathComponent("present.md")
            try Data("# Here\n".utf8).write(to: present)
            let goneA = root.appendingPathComponent("gone-a.md")
            let goneB = root.appendingPathComponent("gone-b.md")
            try writeSession([entry([present.path, goneA.path, goneB.path])])

            let app = AppDelegate()
            #expect(app.restoreSession())

            #expect(app.warningsRaisedForTesting == 1, "one explanation, not one per file")
            let message = try #require(app.lastWarningForTesting?.message)
            #expect(message.contains("gone-a.md"))
            #expect(message.contains("gone-b.md"))
            #expect(app.documentControllers.count == 1, "the file that exists still opens")
            for workspace in app.workspacesForTesting { workspace.window?.orderOut(nil) }
        }
    }

    @Test func aLargeSessionIsNamedAndRestoredLazily() throws {
        #expect(AppDelegate.largeSessionDocumentCount == 50)
        try backingUpSession {
            let root = try directory()
            var paths: [String] = []
            for index in 0..<6 {
                let url = root.appendingPathComponent("doc-\(index).md")
                try Data("# Doc \(index)\n".utf8).write(to: url)
                paths.append(url.path)
            }
            try writeSession([entry(paths)])

            let app = AppDelegate()
            #expect(app.restoreSession())

            let documents = app.documentControllers
            #expect(documents.count == 6, "every document is registered")
            #expect(documents.filter { $0.hostedContentViewController != nil }.count == 1,
                    "only the active document is built")
            for workspace in app.workspacesForTesting { workspace.window?.orderOut(nil) }
        }
    }
}

/// The tab order is the reader's: it can be moved, and the session keeps it.
@Suite(.serialized)
@MainActor
struct ReorderDocumentsTests {
    private func workspace(with count: Int) throws -> (DocumentWorkspace, [URL]) {
        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 620))
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("reorder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var urls: [URL] = []
        for index in 0..<count {
            let url = directory.appendingPathComponent("doc-\(index).md")
            try Data("# Doc \(index)\n".utf8).write(to: url)
            let document = DocumentWindowController(workspace: workspace, url: url, mode: .read)
            workspace.add(document, activate: index == 0)
            urls.append(url)
        }
        return (workspace, urls)
    }

    @Test func movingATabChangesTheOrderAndKeepsTheActiveDocument() throws {
        let (workspace, urls) = try workspace(with: 3)
        defer { workspace.window?.orderOut(nil) }
        let active = try #require(workspace.active)

        #expect(workspace.move(active, by: 1))

        #expect(workspace.documents[1] === active)
        #expect(workspace.active === active, "the same document stays in front")
        #expect(workspace.documents[0].documentURL?.path == urls[1].path)
    }

    @Test func movingPastTheEdgeDoesNothing() throws {
        let (workspace, _) = try workspace(with: 3)
        defer { workspace.window?.orderOut(nil) }
        let active = try #require(workspace.active)
        let before = workspace.documents.map { $0.documentURL?.path }

        #expect(!workspace.move(active, by: -1))
        #expect(workspace.documents.map { $0.documentURL?.path } == before)
    }

    @Test func theShortcutsAreInTheViewMenu() {
        #expect(Command.moveTabLeft.menu == .view)
        #expect(Command.moveTabRight.menu == .view)
        #expect(KeybindingDefaults.table[.moveTabLeft]?.first?.modifiers == [.control, .command])
        #expect(KeybindingDefaults.table[.moveTabRight]?.first?.modifiers == [.control, .command])
    }

    @Test func theSessionKeepsTheNewOrder() throws {
        let file = AppPaths.sessionFile
        let saved = try? Data(contentsOf: file)
        defer {
            if let saved { try? saved.write(to: file, options: .atomic) }
            else { try? FileManager.default.removeItem(at: file) }
        }

        let app = AppDelegate()
        let workspace = app.newWorkspace()
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("reorder-session-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var urls: [URL] = []
        for index in 0..<3 {
            let url = root.appendingPathComponent("doc-\(index).md")
            try Data("# Doc \(index)\n".utf8).write(to: url)
            urls.append(url)
            _ = try app.open(url, mode: .read, disposition: .tab, tabbingWith: workspace.window)
        }
        let first = try #require(workspace.documents.first)
        #expect(workspace.move(first, by: 1))
        #expect(workspace.move(first, by: 1), "two presses take the first tab last")

        app.saveSession()

        let data = try #require(try? Data(contentsOf: AppPaths.sessionFile))
        let savedWorkspaces = try JSONDecoder().decode([SessionWorkspace].self, from: data)
        let paths = try #require(savedWorkspaces.first?.documents.map(\.path))
        #expect(paths == [urls[1].path, urls[2].path, urls[0].path], "the session writes the order the reader set")
        workspace.window?.orderOut(nil)
    }
}
