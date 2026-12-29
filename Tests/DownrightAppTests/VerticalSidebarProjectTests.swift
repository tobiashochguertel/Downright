import AppKit
import Foundation
import MarkdownRender
import Testing

@testable import DownrightApp

/// Project grouping for the vertical sidebar: the Git root resolver, the
/// section model and the sidebar's rendering/reconciliation.
@Suite("Vertical sidebar projects", .serialized)
@MainActor
struct VerticalSidebarProjectTests {
    private let fileManager = FileManager.default

    private func makeRoot() throws -> URL {
        let url = fileManager.temporaryDirectory
            .appendingPathComponent("downright-projects-\(UUID().uuidString)")
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func makeProject(_ name: String, in root: URL, git: Bool = true) throws -> URL {
        let project = root.appendingPathComponent(name)
        try fileManager.createDirectory(at: project, withIntermediateDirectories: true)
        if git {
            try fileManager.createDirectory(
                at: project.appendingPathComponent(".git"), withIntermediateDirectories: true
            )
        }
        return project
    }

    @discardableResult
    private func writeDocument(_ name: String, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try "# A document\n".write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func item(
        _ url: URL?,
        tokens: inout [NSObject],
        title: String = "doc.md",
        active: Bool = false,
        unreadChanges: Int = 0
    ) -> OpenDocumentsModel.Item {
        let token = NSObject()
        tokens.append(token)
        return OpenDocumentsModel.Item(
            id: ObjectIdentifier(token), title: title, subtitle: "",
            url: url, isActive: active, unreadChangeCount: unreadChanges
        )
    }

    // MARK: - Resolver

    @Test func theNearestGitRootWins() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let outer = try makeProject("Alpha", in: root)
        let inner = try makeProject("Nested", in: outer)
        let outerDocument = try writeDocument("docs/plan.md", in: outer)
        let innerDocument = try writeDocument("docs/spec.md", in: inner)

        let resolver = GitProjectResolver()
        #expect(
            resolver.projectRoot(forDocumentAt: outerDocument)?.path
                == outer.resolvingSymlinksInPath().path
        )
        #expect(
            resolver.projectRoot(forDocumentAt: innerDocument)?.path
                == inner.resolvingSymlinksInPath().path
        )
    }

    @Test func aGitFileMarksAWorktree() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let worktree = root.appendingPathComponent("Worktree")
        try fileManager.createDirectory(at: worktree, withIntermediateDirectories: true)
        try "gitdir: /somewhere/.git/worktrees/x\n".write(
            to: worktree.appendingPathComponent(".git"), atomically: true, encoding: .utf8
        )
        let document = try writeDocument("plan.md", in: worktree)

        let found = try #require(GitProjectResolver().projectRoot(forDocumentAt: document))
        #expect(found.name == "Worktree")
        #expect(found.path == worktree.resolvingSymlinksInPath().path)
    }

    @Test func aSymlinkedDocumentResolvesToTheRealProject() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let project = try makeProject("Real", in: root)
        let link = root.appendingPathComponent("Link")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: project)
        let document = try writeDocument("plan.md", in: link)

        let found = try #require(GitProjectResolver().projectRoot(forDocumentAt: document))
        #expect(found.path == project.resolvingSymlinksInPath().path)
    }

    @Test func missingAndTemporaryPathsHaveNoProject() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let project = try makeProject("Alpha", in: root)
        let existing = try writeDocument("plan.md", in: project)
        try fileManager.removeItem(at: existing)

        let resolver = GitProjectResolver()
        #expect(resolver.projectRoot(forDocumentAt: existing) == nil)
        #expect(resolver.projectRoot(forDocumentAt: root.appendingPathComponent("scratch.md")) == nil)

        let loose = try writeDocument("loose.md", in: root)
        #expect(resolver.projectRoot(forDocumentAt: loose) == nil)
    }

    // MARK: - Tree model

    @Test func sectionsDefaultToFirstOpenedOrderAndNonProjectLast() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let alpha = try makeProject("Alpha", in: root)
        let beta = try makeProject("Beta", in: root)
        let betaDocument = try writeDocument("b.md", in: beta)
        let alphaDocument = try writeDocument("a.md", in: alpha)
        let alphaSecond = try writeDocument("a2.md", in: alpha)
        var tokens: [NSObject] = []
        let items = [
            item(betaDocument, tokens: &tokens, title: "b.md"),
            item(alphaDocument, tokens: &tokens, title: "a.md"),
            item(nil, tokens: &tokens, title: "scratch.md"),
            item(alphaSecond, tokens: &tokens, title: "a2.md"),
        ]

        let fifo = VerticalSidebarTree.sections(items: items)
        #expect(fifo.map(\.title) == ["Beta", "Alpha", "Non-project"])
        #expect(fifo.last?.items.map(\.title) == ["scratch.md"])
        #expect(fifo[1].items.map(\.title) == ["a.md", "a2.md"], "child order is open order")

        let alphabetical = VerticalSidebarTree.sections(items: items, sortOrder: .alphabetical)
        #expect(alphabetical.map(\.title) == ["Alpha", "Beta", "Non-project"])
    }

    @Test func sameBasenameProjectsStayDistinct() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let one = try makeProject("One", in: root).appendingPathComponent("Shared")
        let two = try makeProject("Two", in: root).appendingPathComponent("Shared")
        try fileManager.createDirectory(at: one.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: two.appendingPathComponent(".git"), withIntermediateDirectories: true)
        var tokens: [NSObject] = []
        let items = [
            item(try writeDocument("a.md", in: one), tokens: &tokens, title: "a.md"),
            item(try writeDocument("b.md", in: two), tokens: &tokens, title: "b.md"),
        ]

        let sections = VerticalSidebarTree.sections(items: items)
        #expect(sections.count == 2)
        #expect(sections.allSatisfy { $0.title == "Shared" })
        #expect(Set(sections.map(\.id)).count == 2)
    }

    @Test func aSingleDocumentProjectKeepsItsHeaderAndFlatModeDoesNotGroup() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let project = try makeProject("Alpha", in: root)
        var tokens: [NSObject] = []
        let items = [item(try writeDocument("only.md", in: project), tokens: &tokens)]

        let grouped = VerticalSidebarTree.sections(items: items)
        #expect(grouped.count == 1)
        #expect(grouped[0].isProject)
        #expect(grouped[0].items.count == 1)

        let flat = VerticalSidebarTree.sections(items: items, grouping: false)
        #expect(flat.count == 1)
        #expect(!flat[0].isProject)
        #expect(flat[0].items.count == 1)
    }

    // MARK: - Sidebar rendering

    @Test func groupingRendersHeadersAndCollapsesChildren() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let project = try makeProject("Alpha", in: root)
        var tokens: [NSObject] = []
        let items = [
            item(try writeDocument("one.md", in: project), tokens: &tokens, title: "one.md"),
            item(try writeDocument("two.md", in: project), tokens: &tokens, title: "two.md"),
        ]

        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.groupsByProject = true
        sidebar.update(items: items)

        let section = try #require(sidebar.sections.first)
        #expect(section.title == "Alpha")
        #expect(sidebar.sectionHeaderViewForTesting(section.id) != nil)

        sidebar.toggleSectionForTesting(section.id)
        #expect(sidebar.rowViewForTesting(items[0].id)?.isHidden == true)
        #expect(sidebar.rowViewForTesting(items[1].id)?.isHidden == true)

        sidebar.toggleSectionForTesting(section.id)
        #expect(sidebar.rowViewForTesting(items[0].id)?.isHidden == false)
    }

    @Test func collapsedProjectStateIsPersistedAndSurvivesNewDocuments() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let project = try makeProject("Alpha", in: root)
        var tokens: [NSObject] = []
        let first = item(try writeDocument("one.md", in: project), tokens: &tokens, title: "one.md")
        let second = item(try writeDocument("two.md", in: project), tokens: &tokens, title: "two.md")
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update { $0.verticalSidebarCollapsedSections = [] }

        let firstSidebar = VerticalTabsSidebarView(styleSheet: .current)
        firstSidebar.groupsByProject = true
        firstSidebar.onCollapsedSectionsChange = { ids in
            Preferences.shared.update { $0.verticalSidebarCollapsedSections = ids.sorted() }
        }
        firstSidebar.update(items: [first, second])
        let sectionID = try #require(firstSidebar.sections.first?.id)
        #expect(!firstSidebar.isSectionCollapsed(sectionID))

        firstSidebar.toggleSectionForTesting(sectionID)
        #expect(firstSidebar.isSectionCollapsed(sectionID))
        #expect(Preferences.shared.values.verticalSidebarCollapsedSections == [sectionID])

        // A fresh sidebar (a relaunch or a rebuilt window) restores the fold,
        // and a newly opened document in that project does not force it open.
        let restored = VerticalTabsSidebarView(styleSheet: .current)
        restored.groupsByProject = true
        restored.restoreCollapsedSections(
            Set(Preferences.shared.values.verticalSidebarCollapsedSections)
        )
        let third = item(
            try writeDocument("three.md", in: project), tokens: &tokens, title: "three.md", active: true
        )
        restored.update(items: [first, second, third])
        #expect(restored.isSectionCollapsed(sectionID))
        #expect(restored.rowViewForTesting(first.id)?.isHidden == true)
        #expect(restored.rowViewForTesting(third.id)?.isHidden == true)

        // Preferences round-trip keeps the folded project ids.
        var values = Preferences.Values()
        values.verticalSidebarCollapsedSections = [sectionID]
        let data = try JSONEncoder().encode(values)
        let decoded = try JSONDecoder().decode(Preferences.Values.self, from: data)
        #expect(decoded.verticalSidebarCollapsedSections == [sectionID])
    }

    @Test func autoExpandUnfoldsOnlyWhenEnabledAndOnlyForNewOrActivatedDocuments() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let project = try makeProject("Alpha", in: root)
        var tokens: [NSObject] = []
        let first = item(try writeDocument("one.md", in: project), tokens: &tokens, title: "one.md", active: true)
        let second = item(try writeDocument("two.md", in: project), tokens: &tokens, title: "two.md")
        let off = VerticalTabsSidebarView(styleSheet: .current)
        off.groupsByProject = true
        off.autoExpandProjectOnOpen = false
        off.update(items: [first])
        let sectionID = try #require(off.sections.first?.id)
        off.toggleSectionForTesting(sectionID)
        off.update(items: [first, second])
        #expect(off.isSectionCollapsed(sectionID), "default must keep the reader's fold")

        let on = VerticalTabsSidebarView(styleSheet: .current)
        on.groupsByProject = true
        on.autoExpandProjectOnOpen = true
        var reported: Set<String> = []
        on.onCollapsedSectionsChange = { reported = $0 }
        on.update(items: [first])
        on.toggleSectionForTesting(sectionID)
        #expect(on.isSectionCollapsed(sectionID))
        on.update(items: [first, second])
        #expect(!on.isSectionCollapsed(sectionID), "a newly opened document unfolds its project")
        #expect(!reported.contains(sectionID))

        // Collapsing again must stick across a refresh until activation moves.
        on.toggleSectionForTesting(sectionID)
        on.update(items: [first, second])
        #expect(on.isSectionCollapsed(sectionID))
        func active(_ item: OpenDocumentsModel.Item, _ value: Bool) -> OpenDocumentsModel.Item {
            OpenDocumentsModel.Item(
                id: item.id, title: item.title, subtitle: item.subtitle,
                url: item.url, isActive: value
            )
        }
        on.update(items: [active(first, false), active(second, true)])
        #expect(!on.isSectionCollapsed(sectionID))
    }

    @Test func projectActivityBadgeCountsNewAndUpdatedDocsAndClearsOnHeaderClick() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let alpha = try makeProject("Alpha", in: root)
        let beta = try makeProject("Beta", in: root)
        var tokens: [NSObject] = []
        let first = item(try writeDocument("a1.md", in: alpha), tokens: &tokens, title: "a1.md", active: true)
        let betaItem = item(try writeDocument("b1.md", in: beta), tokens: &tokens, title: "b1.md")

        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.groupsByProject = true
        sidebar.showsProjectActivityBadges = true
        sidebar.update(items: [first, betaItem])
        let alphaID = try #require(sidebar.sections.first { $0.title == "Alpha" }?.id)
        let betaID = try #require(sidebar.sections.first { $0.title == "Beta" }?.id)
        #expect(sidebar.activityCountForTesting(alphaID) == 0)
        #expect(sidebar.sectionActivityBadgeForTesting(alphaID) == nil)

        let second = item(try writeDocument("a2.md", in: alpha), tokens: &tokens, title: "a2.md", active: true)
        sidebar.update(items: [first, betaItem, second])
        #expect(sidebar.activityCountForTesting(alphaID) == 1)
        #expect(sidebar.sectionActivityBadgeForTesting(alphaID) == "1")
        #expect(sidebar.activityCountForTesting(betaID) == 0)
        #expect(sidebar.sectionActivityBadgeForTesting(betaID) == nil)

        // Acknowledging/viewing the project header clears its badge.
        sidebar.toggleSectionForTesting(alphaID)
        #expect(sidebar.activityCountForTesting(alphaID) == 0)
        #expect(sidebar.sectionActivityBadgeForTesting(alphaID) == nil)

        let updatedFirst = item(
            first.url, tokens: &tokens, title: first.title, unreadChanges: 1
        )
        // Keep identity of the original document for the unread update.
        let updated = OpenDocumentsModel.Item(
            id: first.id, title: first.title, subtitle: first.subtitle,
            url: first.url, isActive: false, openOrder: first.openOrder, unreadChangeCount: 1
        )
        _ = updatedFirst
        sidebar.update(items: [updated, betaItem, second])
        #expect(sidebar.activityCountForTesting(alphaID) == 1)
        #expect(sidebar.sectionActivityBadgeForTesting(alphaID) == "1")

        sidebar.showsProjectActivityBadges = false
        #expect(sidebar.sectionActivityBadgeForTesting(alphaID) == nil)
        #expect(sidebar.activityCountForTesting(alphaID) == 0)
    }

    @Test func refreshMovesADocumentIntoANewProject() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        var tokens: [NSObject] = []
        let items = [item(try writeDocument("plan.md", in: root), tokens: &tokens)]

        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.groupsByProject = true
        sidebar.update(items: items)
        #expect(sidebar.sections.map(\.title) == ["Non-project"])

        try fileManager.createDirectory(
            at: root.appendingPathComponent(".git"), withIntermediateDirectories: true
        )
        sidebar.refreshProjects()
        #expect(sidebar.sections.map(\.title) == [root.lastPathComponent])
        #expect(sidebar.sections.first?.isProject == true)
    }

    @Test func theActionStripIsIconOnlyAndSortsFromTheSidebar() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let alpha = try makeProject("Alpha", in: root)
        let beta = try makeProject("Beta", in: root)
        var tokens: [NSObject] = []
        let items = [
            item(try writeDocument("b.md", in: beta), tokens: &tokens, title: "b.md"),
            item(try writeDocument("a.md", in: alpha), tokens: &tokens, title: "a.md"),
        ]

        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.groupsByProject = true
        sidebar.update(items: items)
        #expect(sidebar.sections.map(\.title) == ["Beta", "Alpha"])
        #expect(sidebar.actionButtonCountForTesting == 6)
        let titles = sidebar.actionButtonTitlesForTesting
        #expect(titles.allSatisfy { $0.isEmpty },
                "the actions are icons, not text")
        #expect(!sidebar.actionStripIsHiddenForTesting)

        var reported: ProjectSortOrder?
        sidebar.onSortOrderChange = { reported = $0 }
        sidebar.toggleSortForTesting()
        #expect(sidebar.projectSortOrder == .alphabetical)
        #expect(reported == .alphabetical)
        #expect(sidebar.sections.map(\.title) == ["Alpha", "Beta"])

        // The rail has no room for actions and stays flat.
        sidebar.isCollapsed = true
        #expect(sidebar.actionStripIsHiddenForTesting)
        sidebar.isCollapsed = false
        sidebar.groupsByProject = false
        #expect(!sidebar.actionStripIsHiddenForTesting, "clear-order remains available in the flat list")
    }

    @Test func collapseAllAndExpandAllFoldEverySectionInOneGo() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let alpha = try makeProject("Alpha", in: root)
        let beta = try makeProject("Beta", in: root)
        var tokens: [NSObject] = []
        let alphaItem = item(try writeDocument("a.md", in: alpha), tokens: &tokens, title: "a.md")
        let betaItem = item(try writeDocument("b.md", in: beta), tokens: &tokens, title: "b.md")
        let looseItem = item(try writeDocument("loose.md", in: root), tokens: &tokens, title: "loose.md")

        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.groupsByProject = true
        var reported: Set<String> = []
        sidebar.onCollapsedSectionsChange = { reported = $0 }
        sidebar.update(items: [alphaItem, betaItem, looseItem])
        let sectionIDs = Set(sidebar.sections.map(\.id))
        #expect(sectionIDs.count == 3)

        sidebar.collapseAllSectionsForTesting()
        #expect(sidebar.collapsedSectionIDsForTesting == sectionIDs)
        #expect(reported == sectionIDs)
        #expect(sidebar.rowViewForTesting(alphaItem.id)?.isHidden == true)
        #expect(sidebar.rowViewForTesting(betaItem.id)?.isHidden == true)
        #expect(sidebar.rowViewForTesting(looseItem.id)?.isHidden == true)

        sidebar.expandAllSectionsForTesting()
        #expect(sidebar.collapsedSectionIDsForTesting.isEmpty)
        #expect(reported.isEmpty)
        #expect(sidebar.rowViewForTesting(alphaItem.id)?.isHidden == false)
        #expect(sidebar.rowViewForTesting(betaItem.id)?.isHidden == false)
        #expect(sidebar.rowViewForTesting(looseItem.id)?.isHidden == false)

        // Project controls hide when grouping is off; clear-order remains.
        sidebar.groupsByProject = false
        #expect(!sidebar.actionStripIsHiddenForTesting)
        #expect(sidebar.actionButtonCountForTesting == 6)
    }

    @Test func clearOpeningOrderActionFiresAndDisablesOnceCleared() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let project = try makeProject("Alpha", in: root)
        var tokens: [NSObject] = []
        func ordered(_ item: OpenDocumentsModel.Item, _ order: Int) -> OpenDocumentsModel.Item {
            OpenDocumentsModel.Item(
                id: item.id, title: item.title, subtitle: item.subtitle,
                url: item.url, isActive: item.isActive, openOrder: order
            )
        }
        let first = ordered(item(try writeDocument("one.md", in: project), tokens: &tokens), 1)
        let second = ordered(item(try writeDocument("two.md", in: project), tokens: &tokens), 2)

        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        var clears = 0
        sidebar.onClearOpeningOrder = { clears += 1 }
        sidebar.update(items: [first, second])
        #expect(sidebar.rowBadgeTextForTesting(first.id) == "1")
        #expect(sidebar.clearOrderButtonIsEnabledForTesting)

        sidebar.clearOpeningOrderForTesting()
        #expect(clears == 1)

        // Once the host clears the orders, badges disappear and the action disables.
        sidebar.update(items: [
            ordered(first, 0), ordered(second, 0),
        ])
        #expect(sidebar.rowBadgeTextForTesting(first.id) == "")
        #expect(!sidebar.clearOrderButtonIsEnabledForTesting)
    }

    @Test func headersAndRowsReachTheSidebarEdge() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let project = try makeProject("Alpha", in: root)
        var tokens: [NSObject] = []
        let items = [item(try writeDocument("one.md", in: project), tokens: &tokens, title: "one.md")]

        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.frame = NSRect(x: 0, y: 0, width: 220, height: 400)
        sidebar.groupsByProject = true
        sidebar.update(items: items)
        sidebar.layoutSubtreeIfNeeded()

        let section = try #require(sidebar.sections.first)
        let header = try #require(sidebar.sectionHeaderViewForTesting(section.id))
        let headerFrame = header.convert(header.bounds, to: sidebar)
        #expect(abs(headerFrame.maxX - sidebar.bounds.maxX) < 1,
                "a 6 pt sliver shows between the header and the sidebar border")

        let row = try #require(sidebar.rowViewForTesting(items[0].id))
        let rowFrame = row.convert(row.bounds, to: sidebar)
        #expect(abs(rowFrame.maxX - sidebar.bounds.maxX) < 1)
    }

    @Test func settingsExposeGroupingOptionsOnlyWhenEnabled() {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }

        Preferences.shared.update {
            $0.groupVerticalTabsByProject = false
            $0.verticalSidebarRefreshAfterTimer = false
        }
        #expect(PreferencesForms.projectGrouping().count == 2)

        Preferences.shared.update {
            $0.groupVerticalTabsByProject = true
            $0.verticalSidebarRefreshAfterTimer = true
        }
        let rows = PreferencesForms.projectGrouping()
        // Header, opt-in, nested folders, project order, document order,
        // auto-expand, activity badges, compact order, button position, focus,
        // timer, visual, sound, interval.
        #expect(rows.count == 14)
        #expect(rows.contains {
            if case .toggle(let title, _, _, _) = $0 {
                return title == L10n.tr("Show nested project folders")
            }
            return false
        })
        #expect(rows.contains {
            if case .stepper(let title, _, _, _, _, _) = $0 { return title == L10n.tr("Refresh interval") }
            return false
        })
    }

    @Test func flatAndRailModesKeepTheFlatList() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let project = try makeProject("Alpha", in: root)
        var tokens: [NSObject] = []
        let items = [item(try writeDocument("one.md", in: project), tokens: &tokens)]

        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.groupsByProject = true
        sidebar.update(items: items)
        #expect(sidebar.sections.first?.isProject == true)

        // The 46 pt rail has no room for headers: it stays a flat icon list.
        sidebar.isCollapsed = true
        #expect(sidebar.sections.count == 1)
        #expect(sidebar.sections.first?.isProject == false)
        #expect(sidebar.sectionHeaderViewForTesting(VerticalSidebarSection.nonProjectID) == nil)

        sidebar.isCollapsed = false
        sidebar.groupsByProject = false
        #expect(sidebar.sections.count == 1)
        #expect(sidebar.sections.first?.isProject == false)
    }
    @Test func refreshNeverLosesOrReordersOpenDocuments() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let alpha = try makeProject("Alpha", in: root)
        let beta = try makeProject("Beta", in: root)
        let loose = root.appendingPathComponent("Loose")
        try fileManager.createDirectory(at: loose, withIntermediateDirectories: true)
        var tokens: [NSObject] = []
        let items = [
            item(try writeDocument("a1.md", in: alpha), tokens: &tokens, title: "a1.md", active: true),
            item(try writeDocument("loose.md", in: loose), tokens: &tokens, title: "loose.md"),
            item(try writeDocument("b.md", in: beta), tokens: &tokens, title: "b.md"),
            item(try writeDocument("a2.md", in: alpha), tokens: &tokens, title: "a2.md"),
        ]
        let expected = items.map(\.id)

        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.groupsByProject = true
        sidebar.update(items: items)

        func flattenedIDs() -> [ObjectIdentifier] {
            sidebar.sections.flatMap { $0.items.map(\.id) }
        }
        #expect(Set(flattenedIDs()) == Set(expected))
        #expect(sidebar.items.map(\.id) == expected, "grouping must not touch the source list")
        #expect(sidebar.sections.flatMap(\.items).first { $0.isActive }?.id == expected[0])

        // A project that loses its marker moves to Non-project, it does not vanish.
        try fileManager.removeItem(at: alpha.appendingPathComponent(".git"))
        sidebar.refreshProjects()
        #expect(Set(flattenedIDs()) == Set(expected))
        let nonProject = try #require(sidebar.sections.first { !$0.isProject })
        #expect(Set(nonProject.items.map(\.id)).isSuperset(of: [expected[0], expected[3]]))

        // A directory that gains one is detected on the next refresh.
        try fileManager.createDirectory(
            at: loose.appendingPathComponent(".git"), withIntermediateDirectories: true
        )
        sidebar.refreshProjects()
        #expect(Set(flattenedIDs()) == Set(expected))
        #expect(sidebar.sections.contains { $0.isProject && $0.title == "Loose" })
    }

    @Test func activatingARowClearsThePreviousRowsHoverHighlight() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let project = try makeProject("Alpha", in: root)
        var tokens: [NSObject] = []
        let items = [
            item(try writeDocument("one.md", in: project), tokens: &tokens, title: "one.md", active: true),
            item(try writeDocument("two.md", in: project), tokens: &tokens, title: "two.md"),
        ]
        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.update(items: items)

        sidebar.setRowHoveredForTesting(items[0].id, true)
        #expect(sidebar.isRowHoveredForTesting(items[0].id))

        func reactivated(_ item: OpenDocumentsModel.Item, _ active: Bool) -> OpenDocumentsModel.Item {
            OpenDocumentsModel.Item(
                id: item.id, title: item.title, subtitle: item.subtitle,
                url: item.url, isActive: active
            )
        }
        sidebar.update(items: [reactivated(items[0], false), reactivated(items[1], true)])

        #expect(!sidebar.isRowHoveredForTesting(items[0].id),
                "the previous row kept its grey hover fill beside the new active row")
        sidebar.setRowHoveredForTesting(items[0].id, true)
        #expect(sidebar.isRowHoveredForTesting(items[0].id), "hover still works after the switch")
    }

    @Test func refreshFeedbackIsConfigurableAndManualOnly() {
        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        var sounds = 0
        sidebar.playRefreshSound = { sounds += 1 }
        sidebar.refreshVisualFeedbackEnabled = true
        sidebar.refreshSoundEnabled = false

        sidebar.reloadProjects(withFeedback: true)
        #expect(sidebar.refreshFeedbackShownForTesting)
        #expect(sounds == 0, "sound is off by default")

        sidebar.refreshSoundEnabled = true
        sidebar.reloadProjects(withFeedback: true)
        #expect(sounds == 1)

        sidebar.reloadProjects(withFeedback: false)
        #expect(sounds == 1, "automatic refreshes stay quiet")

        sidebar.clearRefreshFeedbackForTesting()
        sidebar.refreshVisualFeedbackEnabled = false
        sidebar.reloadProjects(withFeedback: true)
        #expect(!sidebar.refreshFeedbackShownForTesting, "visual feedback can be turned off")
    }
    @Test func theOpeningOrderBadgeAndDocumentSortFollowTheStableOrdinal() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let project = try makeProject("Alpha", in: root)
        var tokens: [NSObject] = []
        func document(_ name: String, order: Int) throws -> OpenDocumentsModel.Item {
            let base = item(try writeDocument(name, in: project), tokens: &tokens, title: name)
            return OpenDocumentsModel.Item(
                id: base.id, title: base.title, subtitle: base.subtitle,
                url: base.url, isActive: base.isActive, openOrder: order
            )
        }
        let first = try document("first.md", order: 1)
        let second = try document("second.md", order: 2)

        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.groupsByProject = true
        sidebar.update(items: [second, first])
        #expect(sidebar.rowBadgeTextForTesting(second.id) == "2")

        sidebar.documentSortOrder = .openOrder
        #expect(sidebar.sections.first?.items.map(\.title) == ["first.md", "second.md"])
        sidebar.documentSortOrder = .openOrderDescending
        #expect(sidebar.sections.first?.items.map(\.title) == ["second.md", "first.md"])
        sidebar.documentSortOrder = .title
        #expect(sidebar.sections.first?.items.map(\.title) == ["first.md", "second.md"])

        var reported: DocumentSortOrder?
        sidebar.onDocumentSortOrderChange = { reported = $0 }
        sidebar.documentSortOrder = .workspace
        sidebar.cycleDocumentSortForTesting()
        #expect(reported == .openOrder)
    }

    @Test func actionBarGlyphsAreDistinctAndSemantic() throws {
        #expect(VerticalTabsSidebarView.collapseAllSymbol == "rectangle.compress.vertical")
        #expect(VerticalTabsSidebarView.expandAllSymbol == "rectangle.expand.vertical")
        #expect(VerticalTabsSidebarView.collapseAllSymbol != VerticalTabsSidebarView.expandAllSymbol)

        let documentSymbols = DocumentSortOrder.allCases.map {
            VerticalTabsSidebarView.documentSortSymbol(for: $0)
        }
        #expect(Set(documentSymbols).count == DocumentSortOrder.allCases.count,
                "each document order needs its own glyph")
        #expect(!documentSymbols.contains(VerticalTabsSidebarView.collapseAllSymbol))
        #expect(!documentSymbols.contains(VerticalTabsSidebarView.expandAllSymbol))

        let projectSymbols = ProjectSortOrder.allCases.map {
            VerticalTabsSidebarView.projectSortActionSymbol(for: $0)
        }
        #expect(Set(projectSymbols).count == 2)
        #expect(Set(documentSymbols).isDisjoint(with: Set(projectSymbols)),
                "project and document sort must not show the same glyph")
        #expect(!projectSymbols.contains("textformat.abc"),
                "alphabetical project sort must not duplicate the Name glyph")

        for symbol in documentSymbols + projectSymbols + [
            VerticalTabsSidebarView.collapseAllSymbol,
            VerticalTabsSidebarView.expandAllSymbol,
        ] {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil,
                    "\(symbol) must exist")
        }

        // The sidebar action strip still updates the document sort button's
        // tooltip/accessibility label for every mode.
        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        for order in DocumentSortOrder.allCases {
            sidebar.documentSortOrder = order
            let button = try #require(
                sidebar.actionButtonViewsForTesting.first { $0.toolTip == L10n.tr("Document order: %@", order.localizedTitle) }
            )
            #expect(button.accessibilityLabel() == L10n.tr("Document order: %@", order.localizedTitle))
        }
    }

    @Test func headerDocumentCountUsesARedDockStyleBadge() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let project = try makeProject("Alpha", in: root)
        var tokens: [NSObject] = []
        let items = [
            item(try writeDocument("one.md", in: project), tokens: &tokens, title: "one.md"),
            item(try writeDocument("two.md", in: project), tokens: &tokens, title: "two.md"),
        ]
        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.groupsByProject = true
        sidebar.showsProjectActivityBadges = true
        sidebar.update(items: items)
        let sectionID = try #require(sidebar.sections.first?.id)

        #expect(sidebar.sectionCountBadgeForTesting(sectionID) == "2")
        #expect(sidebar.sectionCountBadgeCornerRadiusForTesting(sectionID) == 7)
        let countColor = try #require(sidebar.sectionCountBadgeBackgroundColorForTesting(sectionID))
        #expect(countColor == StyleSheet.current.calloutColor(.danger).cgColor)
        let header = try #require(sidebar.sectionHeaderViewForTesting(sectionID))
        #expect(header.accessibilityLabel()?.contains("2 open documents") == true)

        // The optional activity badge uses the theme accent so a new-document
        // badge cannot be mistaken for the total document-count badge.
        let second = item(try writeDocument("three.md", in: project), tokens: &tokens, title: "three.md")
        sidebar.update(items: items + [second])
        #expect(sidebar.sectionActivityBadgeForTesting(sectionID) == "1")
        let activityColor = try #require(sidebar.sectionActivityBadgeBackgroundColorForTesting(sectionID))
        #expect(activityColor != StyleSheet.current.calloutColor(.danger).cgColor)
        #expect(activityColor == StyleSheet.current.accent.cgColor)
    }

}
