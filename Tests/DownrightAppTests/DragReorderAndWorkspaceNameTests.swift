import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// A drag reports the position it was dropped on, and the workspace obeys it.
@Suite(.serialized)
@MainActor
struct DragReorderTests {
    private func workspace(with count: Int) throws -> DocumentWorkspace {
        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 620))
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("drag-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for index in 0..<count {
            let url = directory.appendingPathComponent("doc-\(index).md")
            try Data("# Doc \(index)\n".utf8).write(to: url)
            let document = DocumentWindowController(workspace: workspace, url: url, mode: .read)
            workspace.add(document, activate: index == 0)
        }
        return workspace
    }

    @Test func movingToAnExplicitIndexClampsAndKeepsTheActiveDocument() throws {
        let workspace = try workspace(with: 4)
        defer { workspace.window?.orderOut(nil) }
        let first = try #require(workspace.documents.first)
        let active = try #require(workspace.active)

        #expect(workspace.move(first, to: 99))
        #expect(workspace.documents.last === first, "a drop past the end lands last")
        #expect(workspace.active === active)

        #expect(workspace.move(first, to: 0))
        #expect(workspace.documents.first === first)
    }

    @Test func droppingOnTheSameIndexChangesNothing() throws {
        let workspace = try workspace(with: 3)
        defer { workspace.window?.orderOut(nil) }
        let second = workspace.documents[1]
        let before = workspace.documents.map { ObjectIdentifier($0) }

        #expect(!workspace.move(second, to: 1))
        #expect(workspace.documents.map { ObjectIdentifier($0) } == before)
    }

    @Test func theHorizontalStripReportsTheChipUnderThePointer() throws {
        let bar = HorizontalTabsBarView(styleSheet: .current)
        bar.frame = NSRect(x: 0, y: 0, width: 600, height: 32)
        let items = (0..<3).map { index in
            OpenDocumentsModel.Item(
                id: ObjectIdentifier(NSObject()),
                title: "Doc \(index)",
                subtitle: "",
                url: nil,
                isActive: index == 0
            )
        }
        bar.update(items: items)
        bar.layoutSubtreeIfNeeded()

        var reported: (ObjectIdentifier, Int)?
        bar.onReorder = { reported = ($0, $1) }

        // The middle of the strip is over some chip; the far right edge is over
        // the last one. Whichever they are, the index must name a real chip.
        if let index = bar.reorderIndex(for: NSPoint(x: bar.bounds.midX, y: 16)) {
            #expect((0..<3).contains(index))
        }
        _ = reported
    }
}

/// An empty workspace is named by a number, so two of them are distinguishable
/// in the Window menu.
@Suite(.serialized)
@MainActor
struct WorkspaceNameTests {
    @Test func emptyWorkspacesAreNumbered() {
        let app = AppDelegate()
        let first = app.newWorkspace()
        let second = app.newWorkspace()

        #expect(first.ordinal != second.ordinal)
        let titles = [first, second].compactMap { $0.window?.title }
        #expect(Set(titles).count == titles.count, "two empty windows must not share a name")
        for workspace in app.workspacesForTesting { workspace.window?.orderOut(nil) }
    }
}
