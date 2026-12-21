import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// Native macOS window tabs are for *workspaces*, and nothing else.
///
/// Two workspaces are two windows and the system may join them into one tab
/// group. Documents are view controllers inside a window, so they must never
/// reach AppKit's tab bar, and a tabbed pair must behave like two windows for
/// activation, closing and the session.
@Suite(.serialized)
@MainActor
struct NativeWindowTabsTests {
    private func document(in workspace: DocumentWorkspace) throws -> (URL, DocumentWindowController) {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("native-tabs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("doc.md")
        try Data("# Doc\n\nA paragraph.\n".utf8).write(to: url)
        let controller = DocumentWindowController(workspace: workspace, url: url, mode: .read)
        return (url, controller)
    }

    @Test func twoWorkspacesCanBeJoinedIntoOneTabGroup() throws {
        let first = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 620))
        let second = DocumentWorkspace(frame: NSRect(x: 120, y: 80, width: 900, height: 620))
        defer {
            first.window?.orderOut(nil)
            second.window?.orderOut(nil)
        }
        let (_, firstDocument) = try document(in: first)
        let (_, secondDocument) = try document(in: second)
        first.add(firstDocument, activate: true)
        second.add(secondDocument, activate: true)

        // What Window → Merge All Windows does.
        first.window?.addTabbedWindow(try #require(second.window), ordered: .above)

        let tabs = try #require(first.window?.tabbedWindows)
        #expect(tabs.count == 2, "two workspaces, two tabs")
        #expect(tabs.contains { $0 === first.window })
        #expect(tabs.contains { $0 === second.window })
    }

    @Test func aDocumentNeverBecomesAWindowTab() throws {
        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 620))
        defer { workspace.window?.orderOut(nil) }
        let (_, document) = try document(in: workspace)
        workspace.add(document, activate: true)

        // A document is hosted content in the workspace's window: it shares
        // that window, it does not own a second one, so AppKit has nothing of
        // its own to put in a tab.
        #expect(document.window === workspace.window)
        #expect(document.hostedContentViewController != nil)
        #expect(workspace.window?.tabbedWindows?.count ?? 0 <= 1)
        #expect(workspace.window?.tabbingMode == .preferred, "workspaces may tab together")
    }

    @Test(.interactive) func activatingADocumentInABackgroundTabBringsItForward() throws {
        let first = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 620))
        let second = DocumentWorkspace(frame: NSRect(x: 120, y: 80, width: 900, height: 620))
        defer {
            first.window?.orderOut(nil)
            second.window?.orderOut(nil)
        }
        let (_, firstDocument) = try document(in: first)
        let (_, secondDocument) = try document(in: second)
        first.add(firstDocument, activate: true)
        second.add(secondDocument, activate: true)
        first.window?.addTabbedWindow(try #require(second.window), ordered: .above)
        first.window?.makeKeyAndOrderFront(nil)

        DocumentActivationService.shared.activate(document: secondDocument, origin: .horizontalBar)

        #expect(second.active === secondDocument)
        // The test host has no running app, so `isKeyWindow` is not a reliable
        // signal; visibility and the workspace's own state are.
        #expect(second.window?.isVisible == true)
    }

    @Test func closingOneTabLeavesTheOtherWorkspace() throws {
        let app = AppDelegate()
        let first = app.newWorkspace()
        let second = app.newWorkspace()
        let (_, firstDocument) = try document(in: first)
        let (_, secondDocument) = try document(in: second)
        first.add(firstDocument, activate: true)
        second.add(secondDocument, activate: true)
        first.window?.addTabbedWindow(try #require(second.window), ordered: .above)

        #expect(app.workspaceCountForTesting >= 2)
        first.window?.close()

        #expect(app.workspaceCountForTesting >= 1, "the other tab is still open")
        second.window?.orderOut(nil)
    }
}

/// A joined pair of workspaces comes back joined.
///
/// The session writes one record per workspace; without the group number the
/// pair reopened as two loose windows and the reader's arrangement was lost.
@Suite(.serialized)
@MainActor
struct NativeWindowTabSessionTests {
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
            .appendingPathComponent("tab-session-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("doc.md")
        try Data("# Doc\n\nOne paragraph.\n".utf8).write(to: url)
        return url
    }

    @Test func aTabbedPairIsSavedAsOneGroupAndRestoredJoined() throws {
        try backingUpSession {
            let writing = AppDelegate()
            let first = writing.newWorkspace()
            let second = writing.newWorkspace()
            let url = try sampleDocument()
            _ = try writing.open(url, mode: .read, disposition: .tab, tabbingWith: first.window)
            first.window?.addTabbedWindow(try #require(second.window), ordered: .above)
            writing.saveSession()

            let data = try #require(try? Data(contentsOf: AppPaths.sessionFile))
            let saved = try JSONDecoder().decode([SessionWorkspace].self, from: data)
            #expect(saved.count == 2)
            let groups = Set(saved.compactMap(\.tabGroup))
            #expect(groups.count == 1, "both windows carry the same group number")

            let reading = AppDelegate()
            #expect(reading.restoreSession())
            #expect(reading.workspaceCountForTesting == 2)
            let windows = reading.workspacesForTesting.compactMap(\.window)
            let counts = windows.map { $0.tabbedWindows?.count ?? -1 }
            let anchorTabs = windows.first?.tabbedWindows?.count ?? -1
            #expect(anchorTabs == 2, "the pair is one tab group again; per-window tab counts \(counts)")
            for workspace in reading.workspacesForTesting { workspace.window?.orderOut(nil) }
        }
    }
}
