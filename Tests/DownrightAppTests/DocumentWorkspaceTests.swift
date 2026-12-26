import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// One window hosts the documents. A document never gets a window of its own,
/// and activating one installs its content and toolbar into the same window, so
/// the window keeps its frame, size and screen position.
@Suite("Document workspace", .serialized)
@MainActor
struct DocumentWorkspaceTests {
    private func makeWorkspace() -> DocumentWorkspace {
        DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
    }

    private func open(
        _ name: String, in workspace: DocumentWorkspace, root: URL
    ) throws -> DocumentWindowController {
        let url = root.appendingPathComponent(name)
        try Data("# \(name)\n\nBody of \(name).\n".utf8).write(to: url)
        let document = DocumentWindowController(workspace: workspace)
        try document.open(url, mode: .live)
        workspace.add(document, activate: workspace.documents.isEmpty)
        return document
    }

    private func withRoot(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("workspace-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    @Test func documentsShareTheWorkspaceWindow() throws {
        try withRoot { root in
            let workspace = makeWorkspace()
            defer { workspace.window?.orderOut(nil) }
            let first = try open("One.md", in: workspace, root: root)
            let second = try open("Two.md", in: workspace, root: root)

            #expect(first.window === workspace.window)
            #expect(second.window === workspace.window)
            #expect(workspace.documents.count == 2)
            #expect(workspace.active === first, "the first document is active, the second is not")
        }
    }

    @Test func activatingInstallsContentAndToolbarInTheSameWindow() throws {
        try withRoot { root in
            let workspace = makeWorkspace()
            defer { workspace.window?.orderOut(nil) }
            let first = try open("One.md", in: workspace, root: root)
            let second = try open("Two.md", in: workspace, root: root)
            let window = try #require(workspace.window)
            window.layoutIfNeeded()
            window.contentView?.layoutSubtreeIfNeeded()

            workspace.activate(second)

            #expect(window.contentView === second.hostedContentViewController?.view)
            #expect(window.toolbar === second.documentToolbar)
            #expect(window.title == "Two.md")
            #expect(workspace.active === second)
            #expect(window.contentView !== first.hostedContentViewController?.view)
        }
    }

    @Test func theWindowKeepsTheFrameTheReaderGaveIt() throws {
        try withRoot { root in
            let workspace = makeWorkspace()
            defer { workspace.window?.orderOut(nil) }
            let first = try open("One.md", in: workspace, root: root)
            let second = try open("Two.md", in: workspace, root: root)
            let window = try #require(workspace.window)
            let moved = NSRect(x: 220, y: 170, width: 940, height: 690)
            window.setFrame(moved, display: false)

            workspace.activate(second)

            #expect(window.frame == moved, "the window is the workspace; its frame never belongs to a document")
            #expect(workspace.active === second)
            _ = first
        }
    }

    @Test func closingTheActiveDocumentKeepsTheWindowAndActivatesTheNext() throws {
        try withRoot { root in
            let workspace = makeWorkspace()
            defer { workspace.window?.orderOut(nil) }
            let first = try open("One.md", in: workspace, root: root)
            let second = try open("Two.md", in: workspace, root: root)
            let window = try #require(workspace.window)
            workspace.activate(first)

            let closed = workspace.closeDocument(first, confirm: { _ in true })

            #expect(closed)
            #expect(workspace.documents == [second])
            #expect(workspace.active === second)
            #expect(window.isVisible)
            #expect(window.contentView === second.hostedContentViewController?.view)
        }
    }

    @Test func aDeclinedPromptKeepsTheDocument() throws {
        try withRoot { root in
            let workspace = makeWorkspace()
            defer { workspace.window?.orderOut(nil) }
            let first = try open("One.md", in: workspace, root: root)
            let second = try open("Two.md", in: workspace, root: root)

            let closed = workspace.closeDocument(first, confirm: { _ in false })

            #expect(!closed)
            #expect(workspace.documents.count == 2)
            #expect(workspace.active === first)
            _ = second
        }
    }

    @Test func closingTheLastDocumentEmptiesTheWorkspace() throws {
        try withRoot { root in
            let workspace = makeWorkspace()
            defer { workspace.window?.orderOut(nil) }
            let only = try open("One.md", in: workspace, root: root)
            var emptied = false
            workspace.onEmpty = { emptied = true }

            #expect(workspace.closeDocument(only, confirm: { _ in true }))

            #expect(workspace.documents.isEmpty)
            #expect(workspace.active == nil)
            #expect(emptied)
        }
    }
    /// The source-test host must never pull the keyboard away from the user.
    /// `Scripts/test.sh` sets DOWNRIGHT_TEST_HOST; a direct developer run may
    /// intentionally show real windows, so the check only runs under the gate.
    @Test(.enabled(
        if: ProcessInfo.processInfo.environment["DOWNRIGHT_TEST_HOST"] == "1",
        "Only the source-test host suppresses activation"
    ))
    func activatingADocumentDoesNotActivateTheApp() throws {
        try withRoot { root in
            let workspace = makeWorkspace()
            defer { workspace.window?.orderOut(nil) }
            _ = try open("One.md", in: workspace, root: root)
            let second = try open("Two.md", in: workspace, root: root)
            workspace.activate(second)
            #expect(!NSApp.isActive, "the test host took the user's focus")
        }
    }
    @Test func openingOrderIsStableAcrossTabReordering() throws {
        try withRoot { root in
            let workspace = makeWorkspace()
            defer { workspace.window?.orderOut(nil) }
            let first = try open("One.md", in: workspace, root: root)
            let second = try open("Two.md", in: workspace, root: root)
            #expect(first.openOrder == 1)
            #expect(second.openOrder == 2)

            workspace.move(second, to: 0)
            #expect(second.openOrder == 2, "reordering tabs is not opening again")
            #expect(first.openOrder == 1)
        }
    }

    @Test func compactOpeningOrderAfterViewingDecrementsAndReindexesWhenEnabled() throws {
        try withRoot { root in
            let previous = Preferences.shared.values.compactOpeningOrderAfterViewing
            defer { Preferences.shared.update { $0.compactOpeningOrderAfterViewing = previous } }
            Preferences.shared.update { $0.compactOpeningOrderAfterViewing = true }
            let workspace = makeWorkspace()
            defer { workspace.window?.orderOut(nil) }
            let first = try open("One.md", in: workspace, root: root)
            let second = try open("Two.md", in: workspace, root: root)
            let third = try open("Three.md", in: workspace, root: root)
            #expect([first.openOrder, second.openOrder, third.openOrder] == [1, 2, 3])

            workspace.activate(third)
            #expect([first.openOrder, third.openOrder, second.openOrder] == [1, 2, 3])
            workspace.activate(third)
            #expect([third.openOrder, first.openOrder, second.openOrder] == [1, 2, 3])
            workspace.activate(third)
            #expect([third.openOrder, first.openOrder, second.openOrder] == [1, 2, 3],
                    "#1 stays first when viewed again")

            // Restored activation and disabled preference leave orders alone.
            Preferences.shared.update { $0.compactOpeningOrderAfterViewing = false }
            workspace.activate(second)
            #expect([third.openOrder, first.openOrder, second.openOrder] == [1, 2, 3])
            Preferences.shared.update { $0.compactOpeningOrderAfterViewing = true }
            workspace.activate(second, recordView: false)
            #expect([third.openOrder, first.openOrder, second.openOrder] == [1, 2, 3])
        }
    }

    @Test func clearingOpeningOrdersHidesNumbersAndRestartsAtOne() throws {
        try withRoot { root in
            let workspace = makeWorkspace()
            defer { workspace.window?.orderOut(nil) }
            let first = try open("One.md", in: workspace, root: root)
            let second = try open("Two.md", in: workspace, root: root)
            #expect([first.openOrder, second.openOrder] == [1, 2])

            workspace.clearOpeningOrders()
            #expect(workspace.documents.map(\.openOrder) == [nil, nil])
            #expect(workspace.documents.count == 2, "documents stay open")

            let third = try open("Three.md", in: workspace, root: root)
            #expect(third.openOrder == 1)
            #expect(workspace.documents.map(\.openOrder) == [nil, nil, 1])
        }
    }
}
