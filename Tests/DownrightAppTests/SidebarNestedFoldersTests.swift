import AppKit
import Foundation
import MarkdownRender
import Testing

@testable import DownrightApp

/// Opt-in nested folders inside project sections: tree model, row depth and
/// folding, action-bar toggle, and preference/sidebar wiring.
@Suite("Sidebar nested folders", .serialized)
@MainActor
struct SidebarNestedFoldersTests {
    private let fileManager = FileManager.default

    private func makeProjectFixture() throws -> (root: URL, project: URL, tokens: [NSObject], items: [OpenDocumentsModel.Item]) {
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("nested-folders-\(UUID().uuidString)")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let project = root.appendingPathComponent("Alpha")
        try fileManager.createDirectory(
            at: project.appendingPathComponent(".git"), withIntermediateDirectories: true
        )
        var tokens: [NSObject] = []
        var items: [OpenDocumentsModel.Item] = []
        for relative in ["root.md", "src/a.md", "src/deep/b.md", "docs/c.md"] {
            let url = project.appendingPathComponent(relative)
            try fileManager.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try "# Doc\n".write(to: url, atomically: true, encoding: .utf8)
            let token = NSObject()
            tokens.append(token)
            items.append(OpenDocumentsModel.Item(
                id: ObjectIdentifier(token), title: url.lastPathComponent, subtitle: "",
                url: url, isActive: relative == "root.md"
            ))
        }
        return (root, project, tokens, items)
    }

    @Test func outlineBuildsFoldersDeterministicallyWithDepthsAndHiddenChildren() throws {
        let fixture = try makeProjectFixture()
        defer { try? fileManager.removeItem(at: fixture.root) }
        let sections = VerticalSidebarTree.sections(items: fixture.items)
        let section = try #require(sections.first)
        let entries = VerticalSidebarTree.outline(section: section)

        let folderTitles = entries.compactMap { entry -> String? in
            if case .folder(let folder) = entry { return folder.title }
            return nil
        }
        #expect(folderTitles == ["docs", "src", "deep"])

        let docsFolder = try #require(entries.compactMap { entry -> SidebarFolderRow? in
            if case .folder(let folder) = entry, folder.title == "docs" { return folder }
            return nil
        }.first)
        #expect(docsFolder.depth == 0)
        #expect(docsFolder.documentCount == 1)
        #expect(docsFolder.isCollapsed == false)

        let deepFolder = try #require(entries.compactMap { entry -> SidebarFolderRow? in
            if case .folder(let folder) = entry, folder.title == "deep" { return folder }
            return nil
        }.first)
        #expect(deepFolder.depth == 1)
        #expect(deepFolder.documentCount == 1)

        let depthByTitle = Dictionary(uniqueKeysWithValues: entries.compactMap { entry -> (String, Int)? in
            if case .document(_, let depth, _) = entry {
                let id = entry.itemID
                let title = fixture.items.first { $0.id == id }?.title ?? ""
                return (title, depth)
            }
            return nil
        })
        #expect(depthByTitle["root.md"] == 0)
        #expect(depthByTitle["a.md"] == 1)
        #expect(depthByTitle["b.md"] == 2)
        #expect(depthByTitle["c.md"] == 1)

        let srcID = VerticalSidebarTree.folderID(sectionID: section.id, relativePath: "src")
        let collapsed = VerticalSidebarTree.outline(section: section, collapsedFolders: [srcID])
        let collapsedSrc = try #require(collapsed.compactMap { entry -> SidebarFolderRow? in
            if case .folder(let folder) = entry, folder.id == srcID { return folder }
            return nil
        }.first)
        #expect(collapsedSrc.isCollapsed)
        let bEntry = try #require(collapsed.first { entry in
            if case .document(let id, _, _) = entry { return id == fixture.items[2].id }
            return false
        })
        if case .document(_, _, let hidden) = bEntry {
            #expect(hidden, "descendants of a collapsed folder are hidden")
        }
    }

    @Test func sidebarShowsNestedFoldersAndFoldActionWhenEnabled() throws {
        let fixture = try makeProjectFixture()
        defer { try? fileManager.removeItem(at: fixture.root) }
        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.groupsByProject = true
        sidebar.update(items: fixture.items)
        #expect(sidebar.actionButtonCountForTesting == 6)
        #expect(!sidebar.foldersButtonIsPresentForTesting)

        var reportedVisibility: Bool?
        var reportedCollapsed: Set<String>?
        sidebar.onFoldersVisibleChange = { reportedVisibility = $0 }
        sidebar.onCollapsedFoldersChange = { reportedCollapsed = $0 }
        sidebar.nestedFoldersEnabled = true
        sidebar.update(items: fixture.items)

        let sectionID = try #require(sidebar.sections.first?.id)
        let srcID = VerticalSidebarTree.folderID(sectionID: sectionID, relativePath: "src")
        let deepID = VerticalSidebarTree.folderID(sectionID: sectionID, relativePath: "src/deep")
        #expect(sidebar.foldersButtonIsPresentForTesting)
        #expect(sidebar.actionButtonCountForTesting == 7)
        #expect(sidebar.folderHeaderViewForTesting(srcID) != nil)
        #expect(sidebar.folderHeaderViewForTesting(deepID) != nil)
        #expect(sidebar.rowIndentationForTesting(fixture.items[0].id) == 14)
        #expect(sidebar.rowIndentationForTesting(fixture.items[1].id) == 26)
        #expect(sidebar.rowIndentationForTesting(fixture.items[2].id) == 38)

        sidebar.toggleFolderForTesting(srcID)
        #expect(sidebar.collapsedFolderIDsForTesting == [srcID])
        #expect(reportedCollapsed == [srcID])
        #expect(sidebar.rowViewForTesting(fixture.items[1].id)?.isHidden == true)
        #expect(sidebar.rowViewForTesting(fixture.items[2].id)?.isHidden == true)
        #expect(sidebar.folderHeaderViewForTesting(deepID)?.isHidden == true)
        #expect(sidebar.rowViewForTesting(fixture.items[0].id)?.isHidden == false)

        sidebar.toggleFoldersVisibleForTesting()
        #expect(reportedVisibility == false)
        #expect(sidebar.collapsedFolderIDsForTesting == [srcID])
        #expect(sidebar.rowViewForTesting(fixture.items[1].id)?.isHidden == false)
        #expect(sidebar.rowIndentationForTesting(fixture.items[1].id) == 14)
        #expect(sidebar.folderHeaderViewForTesting(srcID) == nil)
        #expect(sidebar.foldersButtonIsPresentForTesting)

        sidebar.toggleFoldersVisibleForTesting()
        #expect(reportedVisibility == true)
        #expect(sidebar.folderHeaderViewForTesting(srcID) != nil)
        #expect(sidebar.rowViewForTesting(fixture.items[1].id)?.isHidden == true,
                "the folder's collapsed state returns when folders are shown again")
    }

    @Test func preferencesRoundTripNestedFolderFieldsAndReachTheSidebar() throws {
        let defaults = try JSONDecoder().decode(Preferences.Values.self, from: Data("{}".utf8))
        #expect(defaults.verticalSidebarNestedFolders == false)
        #expect(defaults.verticalSidebarFoldersVisible == true)
        #expect(defaults.verticalSidebarCollapsedFolders.isEmpty)

        var values = Preferences.Values()
        values.verticalSidebarNestedFolders = true
        values.verticalSidebarFoldersVisible = false
        values.verticalSidebarCollapsedFolders = ["/tmp/Alpha::src"]
        let decoded = try JSONDecoder().decode(
            Preferences.Values.self, from: JSONEncoder().encode(values)
        )
        #expect(decoded.verticalSidebarNestedFolders)
        #expect(!decoded.verticalSidebarFoldersVisible)
        #expect(decoded.verticalSidebarCollapsedFolders == ["/tmp/Alpha::src"])

        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.groupVerticalTabsByProject = true
            $0.verticalSidebarNestedFolders = true
            $0.verticalSidebarFoldersVisible = true
            $0.verticalSidebarCollapsedFolders = []
        }
        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.layoutIfNeeded()
        let sidebar = try #require(controller.verticalTabsSidebar)
        #expect(sidebar.nestedFoldersEnabled)
        #expect(sidebar.foldersVisible)
        #expect(sidebar.foldersButtonIsPresentForTesting)
        #expect(sidebar.actionButtonCountForTesting == 7)
    }
}

private extension SidebarOutlineEntry {
    var itemID: ObjectIdentifier? {
        if case .document(let id, _, _) = self { return id }
        return nil
    }
}
