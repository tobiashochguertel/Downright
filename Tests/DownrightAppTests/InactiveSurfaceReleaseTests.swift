import AppKit
import Foundation
import MarkdownCore
import Testing

@testable import DownrightApp

/// Inactive documents release their view hierarchies after an idle timeout,
/// keeping their document model and reading state so switching back rebuilds.
@Suite("Inactive surface release", .serialized)
@MainActor
struct InactiveSurfaceReleaseTests {
    private func fixture(_ name: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data("# \(name)\n\nParagraph for \(name).\n".utf8).write(to: url)
        return url
    }

    private func workspaceWithTwoDocuments() throws -> (DocumentWorkspace, DocumentWindowController, DocumentWindowController) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("inactive-surfaces-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
        workspace.inactiveReleaseDelay = 0.05
        let first = DocumentWindowController(workspace: workspace)
        try first.open(try fixture("first.md", in: root), mode: .live)
        workspace.add(first, activate: true)
        let second = DocumentWindowController(workspace: workspace)
        try second.open(try fixture("second.md", in: root), mode: .live)
        workspace.add(second, activate: true)
        return (workspace, first, second)
    }

    @Test func inactiveDocumentReleasesAndRebuildsOnActivation() async throws {
        let (workspace, first, second) = try workspaceWithTwoDocuments()
        defer {
            workspace.window?.orderOut(nil)
            _ = first.documentWillClose()
            _ = second.documentWillClose()
        }
        #expect(first.hasLoadedInterface)
        #expect(second.hasLoadedInterface)

        let released = await waitForAppKitState("the inactive document releases its interface") {
            !first.hasLoadedInterface
        }
        #expect(released)
        #expect(first.hostedContentViewController == nil)
        #expect(first.documentToolbar == nil)
        #expect(first.markdownDocument.text.contains("Paragraph for first.md."))
        #expect(second.hasLoadedInterface, "the active document keeps its interface")

        workspace.activate(first)
        #expect(first.hasLoadedInterface)
        #expect(first.hostedContentViewController != nil)
        #expect(workspace.window?.contentView === first.hostedContentViewController?.view)
        #expect(first.markdownDocument.text.contains("Paragraph for first.md."))
    }

    @Test func dirtyTextAndReadingStateSurviveReleaseAndRebuild() async throws {
        let (workspace, first, second) = try workspaceWithTwoDocuments()
        defer {
            workspace.window?.orderOut(nil)
            first.markdownDocument.discardUnsavedChanges()
            _ = first.documentWillClose()
            _ = second.documentWillClose()
        }
        #expect(first.markdownDocument.replace(
            NSRange(location: 2, length: 0),
            with: "Edited ",
            actionName: "Typing"
        ))
        first.markdownDocument.state.selectionLocation = 5
        first.markdownDocument.state.selectionLength = 3
        let released = await waitForAppKitState("dirty inactive document releases its interface") {
            !first.hasLoadedInterface
        }
        #expect(released)
        #expect(first.markdownDocument.text.hasPrefix("# Edited first.md"))

        workspace.activate(first)
        #expect(first.hasLoadedInterface)
        #expect(first.markdownDocument.text.hasPrefix("# Edited first.md"))
        #expect(first.markdownDocument.isDirty)
        #expect(first.markdownDocument.state.selectionLocation == 5)
        #expect(first.markdownDocument.state.selectionLength == 3)
    }

    @Test func aReleasedInactiveDocumentCanStillBeClosed() async throws {
        let (workspace, first, second) = try workspaceWithTwoDocuments()
        defer {
            workspace.window?.orderOut(nil)
            _ = second.documentWillClose()
        }
        let released = await waitForAppKitState("the inactive document releases its interface") {
            !first.hasLoadedInterface
        }
        #expect(released)
        #expect(workspace.closeDocument(first, confirm: { _ in true }))
        #expect(workspace.documents == [second])
        #expect(workspace.active === second)
    }
}
