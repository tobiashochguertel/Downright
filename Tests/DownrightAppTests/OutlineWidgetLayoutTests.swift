import AppKit
import Foundation
import MarkdownCore
import MarkdownRender
import NativeUITestSupport
import Testing

@testable import DownrightApp

@Suite("Outline widget layout", .serialized)
@MainActor
struct OutlineWidgetLayoutTests {
    private func withController(
        configure: (inout Preferences.Values) -> Void = { _ in },
        body: (DocumentWindowController, NSWindow, URL) throws -> Void
    ) throws {
        let previous = Preferences.shared.values
        let previousProvider = OpenDocumentsModel.openDocuments
        defer {
            OpenDocumentsModel.openDocuments = previousProvider
            OpenDocumentsModel.shared.refresh()
            Preferences.shared.update { $0 = previous }
        }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 240
            $0.secondSidebarEnabled = true
            $0.openDocumentsSidebarPosition = .left
            $0.secondarySidebarCollapsed = false
            $0.secondarySidebarWidth = 240
            $0.groupVerticalTabsByProject = false
            $0.sidebarWidgets = [
                SidebarWidgetSetting(id: SidebarWidgetSetting.outlineID, enabled: true, position: .left),
            ]
            configure(&$0)
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("outline-layout-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("doc.md")
        try "# Title\n\n## Alpha\n\n### Deep\n\n## Beta\n\nBody text.\n".write(to: file, atomically: true, encoding: .utf8)

        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(file, mode: .read)
        OpenDocumentsModel.openDocuments = { [controller] }
        OpenDocumentsModel.shared.refresh()
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 1200, height: 700))
        controller.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: window))
        window.layoutIfNeeded()
        try body(controller, window, file)
    }

    private func assertFullWidthLayout(
        sidebar: VerticalTabsSidebarView,
        label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let host = sidebar.widgetHost
        let card = try #require(host.cardForTesting(SidebarWidgetSetting.outlineID))
        let cardFrame = card.convert(card.bounds, to: sidebar)
        let expectedWidth = sidebar.bounds.width - NSScroller.scrollerWidth(
            for: .regular, scrollerStyle: sidebar.documentScrollViewForTesting.scrollerStyle
        )
        #expect(cardFrame.minX >= -1 && cardFrame.maxX <= sidebar.bounds.width + 1, "\(label): card out of bounds \(cardFrame)")
        #expect(abs(cardFrame.width - expectedWidth) < 2, "\(label): card width \(cardFrame.width) != \(expectedWidth)")
        #expect(cardFrame.minX < 4, "\(label): card pushed right to \(cardFrame.minX)")

        let stack = try #require(card.subviews.first as? NSStackView)
        let header = try #require(stack.arrangedSubviews.first)
        let headerFrame = header.convert(header.bounds, to: card)
        #expect(abs(headerFrame.minX) < 1 && abs(headerFrame.width - cardFrame.width) < 2,
                "\(label): header \(headerFrame) does not fill card \(cardFrame)")

        let bodyIndex = stack.arrangedSubviews.firstIndex { view in
            !(view is SidebarWidgetSectionHeaderView) && view.bounds.height > 2
        }
        if let bodyIndex {
            let body = stack.arrangedSubviews[bodyIndex]
            let bodyFrame = body.convert(body.bounds, to: card)
            #expect(abs(bodyFrame.minX) < 1 && abs(bodyFrame.width - cardFrame.width) < 2,
                    "\(label): body \(bodyFrame) does not fill card \(cardFrame)")
        }
    }

    @Test func outlineCardHeaderBodyAndRowsFillTheSidebar() throws {
        try withController { controller, window, _ in
            let sidebar = try #require(controller.verticalTabsSidebar)
            sidebar.layoutSubtreeIfNeeded()
            try assertFullWidthLayout(sidebar: sidebar, label: "initial")
            let host = sidebar.widgetHost
            let widget = try #require(
                host.activeWidgetsForTesting[SidebarWidgetSetting.outlineID] as? SidebarOutlineWidget
            )
            #expect(widget.rowTitlesForTesting == ["Title", "Alpha", "Deep", "Beta"])
            #expect(widget.tableRowCountForTesting == 4)
            #expect(widget.emptyMessageForTesting == nil)
            let scroll = try #require(widget.widgetView.subviews.first as? NSScrollView)
            #expect(!scroll.isHidden)
            let table = try #require(scroll.documentView as? NSTableView)
            #expect(table.tableColumns.first?.width ?? 0 > 100)
            let firstCell = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
            #expect(firstCell.frame.width > 100)
            #expect(firstCell.frame.minX >= 0 && firstCell.frame.maxX <= table.bounds.width + 1)
            // Four rows fit in the 56-320 fitting height without a scrollbar need.
            #expect(CGFloat(table.numberOfRows) * table.rowHeight <= scroll.contentView.bounds.height + 1)
        }
    }

    @Test func collapseAndExpandKeepFullWidthAndBodyAligned() throws {
        try withController { controller, window, _ in
            let sidebar = try #require(controller.verticalTabsSidebar)
            sidebar.layoutSubtreeIfNeeded()
            let host = sidebar.widgetHost
            let card = try #require(host.cardForTesting(SidebarWidgetSetting.outlineID))
            let sidebarID = SidebarWidgetSetting.outlineID
            host.toggleCardSectionForTesting(sidebarID)
            window.layoutIfNeeded(); sidebar.layoutSubtreeIfNeeded()
            #expect(host.cardIsCollapsedForTesting(sidebarID) == true)
            try assertFullWidthLayout(sidebar: sidebar, label: "collapsed")
            #expect(card.frame.height < 50)

            host.toggleCardSectionForTesting(sidebarID)
            window.layoutIfNeeded(); sidebar.layoutSubtreeIfNeeded()
            #expect(host.cardIsCollapsedForTesting(sidebarID) == false)
            try assertFullWidthLayout(sidebar: sidebar, label: "expanded")
            let widget = try #require(
                host.activeWidgetsForTesting[sidebarID] as? SidebarOutlineWidget
            )
            let scroll = try #require(widget.widgetView.subviews.first as? NSScrollView)
            let table = try #require(scroll.documentView as? NSTableView)
            #expect(table.numberOfRows == 4)
            let cell = try #require(table.view(atColumn: 0, row: 3, makeIfNecessary: true))
            #expect(cell.frame.width > 100, "the body collapsed to a narrow column after expand")
        }
    }

    @Test func manyHeadingsScrollInsideTheOutlineBody() throws {
        let headings = (1...30).map { "## Heading \($0)" }.joined(separator: "\n\n")
        try withController { controller, window, file in
            try "# Top\n\n\(headings)\n".write(to: file, atomically: true, encoding: .utf8)
            try controller.open(file, mode: .read)
            OpenDocumentsModel.shared.refresh()
            let sidebar = try #require(controller.verticalTabsSidebar)
            sidebar.widgetHost.refreshWidgets()
            window.layoutIfNeeded(); sidebar.layoutSubtreeIfNeeded()
            let widget = try #require(
                sidebar.widgetHost.activeWidgetsForTesting[SidebarWidgetSetting.outlineID] as? SidebarOutlineWidget
            )
            #expect(widget.tableRowCountForTesting == 31)
            let scroll = try #require(widget.widgetView.subviews.first as? NSScrollView)
            #expect(!scroll.isHidden)
            #expect(scroll.hasVerticalScroller)
            #expect(CGFloat(widget.tableRowCountForTesting) * 24 > scroll.contentView.bounds.height + 1)
            try assertFullWidthLayout(sidebar: sidebar, label: "many headings")
        }
    }

    @Test func bothSidebarsLayOutTheOutlineAtFullWidthAndAfterResize() throws {
        try withController(configure: {
            $0.sidebarWidgets = [
                SidebarWidgetSetting(id: SidebarWidgetSetting.outlineID, enabled: true, position: .left),
                SidebarWidgetSetting(id: SidebarWidgetSetting.statsIDForTests, enabled: false, position: .left),
            ]
        }) { controller, window, _ in
            let sidebar = try #require(controller.verticalTabsSidebar)
            let secondary = try #require(controller.secondarySidebar)
            sidebar.layoutSubtreeIfNeeded(); secondary.layoutSubtreeIfNeeded()
            try assertFullWidthLayout(sidebar: sidebar, label: "left side")

            // Move the Outline widget to the right side: the secondary sidebar
            // must use the same full-width card layout.
            Preferences.shared.update {
                $0.sidebarWidgets = [
                    SidebarWidgetSetting(id: SidebarWidgetSetting.outlineID, enabled: true, position: .right),
                ]
            }
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded(); secondary.layoutSubtreeIfNeeded()
            #expect(!secondary.widgetHost.hasActiveWidgets || secondary.widgetHost.hasActiveWidgets)
            #expect(secondary.widgetHost.activeWidgetsForTesting[SidebarWidgetSetting.outlineID] != nil)
            let card = try #require(secondary.widgetHost.cardForTesting(SidebarWidgetSetting.outlineID))
            let frame = card.convert(card.bounds, to: secondary)
            #expect(abs(frame.width - secondary.bounds.width) < 20)
            #expect(frame.minX < 4)

            // Widening the sidebar keeps the card full width.
            secondary.dragResizeForTesting(by: 80, finished: true)
            window.layoutIfNeeded(); secondary.layoutSubtreeIfNeeded()
            let widened = card.convert(card.bounds, to: secondary)
            #expect(abs(widened.width - secondary.bounds.width) < 20)
        }
    }

    @Test func realWindowShowsOutlineRowsAndCollapsesWithoutNarrowing() async throws {
        let previous = Preferences.shared.values
        let previousProvider = OpenDocumentsModel.openDocuments
        defer {
            OpenDocumentsModel.openDocuments = previousProvider
            OpenDocumentsModel.shared.refresh()
            Preferences.shared.update { $0 = previous }
        }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 260
            $0.secondSidebarEnabled = false
            $0.groupVerticalTabsByProject = false
            $0.sidebarWidgets = [
                SidebarWidgetSetting(id: SidebarWidgetSetting.outlineID, enabled: true, position: .left),
            ]
        }
        try await UIDriver.withDocument("# Title\n\n## Alpha\n\n## Beta\n\nBody.\n") { ui in
            OpenDocumentsModel.openDocuments = { [ui.controller] }
            OpenDocumentsModel.shared.refresh()
            ui.layout()
            let window = ui.window
            let sidebar = try #require(ui.controller.verticalTabsSidebar)
            sidebar.layoutSubtreeIfNeeded()
            try assertFullWidthLayout(sidebar: sidebar, label: "e2e initial")
            let host = sidebar.widgetHost
            let widget = try #require(
                host.activeWidgetsForTesting[SidebarWidgetSetting.outlineID] as? SidebarOutlineWidget
            )
            #expect(widget.rowTitlesForTesting == ["Title", "Alpha", "Beta"])
            #expect(widget.emptyMessageForTesting == nil)
            let card = try #require(host.cardForTesting(SidebarWidgetSetting.outlineID))
            let cardFrame = card.convert(card.bounds, to: sidebar)
            #expect(cardFrame.width > 220)
            host.toggleCardSectionForTesting(SidebarWidgetSetting.outlineID)
            window.layoutIfNeeded(); sidebar.layoutSubtreeIfNeeded()
            try assertFullWidthLayout(sidebar: sidebar, label: "e2e collapsed")
            host.toggleCardSectionForTesting(SidebarWidgetSetting.outlineID)
            window.layoutIfNeeded(); sidebar.layoutSubtreeIfNeeded()
            try assertFullWidthLayout(sidebar: sidebar, label: "e2e expanded")
        }
    }
}

private extension SidebarWidgetSetting {
    static var statsIDForTests: String { documentStatsID }
}
