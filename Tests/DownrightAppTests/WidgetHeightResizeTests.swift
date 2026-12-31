import AppKit
import Foundation
import MarkdownCore
import MarkdownRender
import NativeUITestSupport
import Testing

@testable import DownrightApp

@Suite("Resizable widget height", .serialized)
@MainActor
struct WidgetHeightResizeTests {
    init() {
        _ = NSApplication.shared
    }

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
            $0.verticalTabsSidebarWidth = 250
            $0.secondSidebarEnabled = false
            $0.groupVerticalTabsByProject = false
            $0.sidebarWidgets = [
                SidebarWidgetSetting(id: SidebarWidgetSetting.outlineID, enabled: true, position: .left),
            ]
            configure(&$0)
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-height-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("doc.md")
        let headings = (1...12).map { "## Heading \($0)" }.joined(separator: "\n\n")
        try "# Title\n\n\(headings)\n\nBody.\n".write(to: file, atomically: true, encoding: .utf8)
        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(file, mode: .read)
        OpenDocumentsModel.openDocuments = { [controller] }
        OpenDocumentsModel.shared.refresh()
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 1100, height: 760))
        controller.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: window))
        window.layoutIfNeeded()
        try body(controller, window, file)
    }

    @Test func settingHeightRoundTripsAndLegacyEntriesDecodeNil() throws {
        var setting = SidebarWidgetSetting(
            id: SidebarWidgetSetting.outlineID, enabled: true, position: .left
        )
        #expect(setting.height == nil)
        setting.height = 180
        let encoded = try JSONEncoder().encode(setting)
        let decoded = try JSONDecoder().decode(SidebarWidgetSetting.self, from: encoded)
        #expect(decoded == setting)
        #expect(decoded.height == 180)

        let legacy = try JSONDecoder().decode(
            SidebarWidgetSetting.self,
            from: Data(#"{"id":"document-outline","enabled":true,"position":"left"}"#.utf8)
        )
        #expect(legacy.height == nil)

        let sorted = SidebarWidgetPreferences.settingHeight(
            SidebarWidgetSetting.defaults,
            id: SidebarWidgetSetting.outlineID,
            height: 150
        )
        #expect(sorted.first { $0.id == SidebarWidgetSetting.outlineID }?.height == 150)
        let moved = SidebarWidgetPreferences.moving(
            sorted, id: SidebarWidgetSetting.outlineID, by: -1
        )
        #expect(moved.first { $0.id == SidebarWidgetSetting.outlineID }?.height == 150)
        let removed = SidebarWidgetPreferences.removing(
            moved, id: SidebarWidgetSetting.outlineID
        )
        #expect(removed.first { $0.id == SidebarWidgetSetting.outlineID }?.height == 150)
    }

    @Test func dragResizesWidgetBodyClampsAndPersistsAcrossRebuilds() throws {
        try withController { controller, window, _ in
            let sidebar = try #require(controller.verticalTabsSidebar)
            let host = sidebar.widgetHost
            sidebar.layoutSubtreeIfNeeded()
            let card = try #require(host.cardForTesting(SidebarWidgetSetting.outlineID) as? SidebarWidgetCardView)
            let initial = card.bodyHeightForTesting
            #expect(initial > 60)
            #expect(!card.resizeHandleIsHiddenForTesting)

            host.dragCardHeightForTesting(SidebarWidgetSetting.outlineID, by: 80)
            window.layoutIfNeeded(); sidebar.layoutSubtreeIfNeeded()
            let increased = card.bodyHeightForTesting
            #expect(abs(increased - (initial + 80)) < 2, "body \(increased) from \(initial)")
            let saved = try #require(
                Preferences.shared.values.sidebarWidgets.first { $0.id == SidebarWidgetSetting.outlineID }
            )
            #expect(saved.height != nil)
            #expect(abs((saved.height ?? 0) - increased) < 2)

            // Collapse/expand hides the handle but preserves the chosen height.
            host.toggleCardSectionForTesting(SidebarWidgetSetting.outlineID)
            window.layoutIfNeeded(); sidebar.layoutSubtreeIfNeeded()
            #expect(card.resizeHandleIsHiddenForTesting)
            #expect(host.cardIsCollapsedForTesting(SidebarWidgetSetting.outlineID) == true)
            host.toggleCardSectionForTesting(SidebarWidgetSetting.outlineID)
            window.layoutIfNeeded(); sidebar.layoutSubtreeIfNeeded()
            #expect(!card.resizeHandleIsHiddenForTesting)
            #expect(abs(card.bodyHeightForTesting - increased) < 2)

            // Rail collapse rebuild and restore brings the persisted height back.
            host.isCollapsed = true
            host.isCollapsed = false
            window.layoutIfNeeded(); sidebar.layoutSubtreeIfNeeded()
            let rebuilt = try #require(
                host.cardForTesting(SidebarWidgetSetting.outlineID) as? SidebarWidgetCardView
            )
            #expect(abs(rebuilt.bodyHeightForTesting - increased) < 2)

            // Clamp to min and max.
            host.dragCardHeightForTesting(SidebarWidgetSetting.outlineID, by: -2000)
            window.layoutIfNeeded(); sidebar.layoutSubtreeIfNeeded()
            #expect(abs(rebuilt.bodyHeightForTesting - SidebarWidgetCardView.minimumBodyHeight) < 1)
            host.dragCardHeightForTesting(SidebarWidgetSetting.outlineID, by: 2000)
            window.layoutIfNeeded(); sidebar.layoutSubtreeIfNeeded()
            #expect(abs(rebuilt.bodyHeightForTesting - SidebarWidgetCardView.maximumBodyHeight) < 1)
            let savedAfterClamp = try #require(
                Preferences.shared.values.sidebarWidgets.first { $0.id == SidebarWidgetSetting.outlineID }
            )
            #expect(abs((savedAfterClamp.height ?? 0) - SidebarWidgetCardView.maximumBodyHeight) < 1)
        }
    }

    @Test func cancellingAWidgetHeightDragRestoresHeightAndCursor() throws {
        try withController { controller, window, _ in
            let sidebar = try #require(controller.verticalTabsSidebar)
            let host = sidebar.widgetHost
            sidebar.layoutSubtreeIfNeeded()
            let card = try #require(
                host.cardForTesting(SidebarWidgetSetting.outlineID) as? SidebarWidgetCardView
            )
            let handle = card.resizeHandleForTesting
            let initial = card.bodyHeightForTesting
            handle.beginDragForTesting(atWindowY: 300)
            handle.dragToWindowYForTesting(240)
            window.layoutIfNeeded(); sidebar.layoutSubtreeIfNeeded()
            #expect(card.bodyHeightForTesting > initial + 40)
            #expect(handle.isDraggingForTesting)
            handle.cancelDragForTesting()
            window.layoutIfNeeded(); sidebar.layoutSubtreeIfNeeded()
            #expect(abs(card.bodyHeightForTesting - initial) < 1)
            #expect(!handle.isDraggingForTesting)
            #expect(handle.cursorResetCountForTesting >= 1)
            let saved = Preferences.shared.values.sidebarWidgets.first {
                $0.id == SidebarWidgetSetting.outlineID
            }
            #expect(saved?.height == nil, "a cancelled drag must not persist a height")
        }
    }

    @Test func documentStatsWidgetAlsoResizesFromTheSameHandle() throws {
        try withController(configure: {
            $0.sidebarWidgets = [
                SidebarWidgetSetting(
                    id: SidebarWidgetSetting.documentStatsID, enabled: true, position: .left
                ),
            ]
        }) { controller, window, _ in
            let sidebar = try #require(controller.verticalTabsSidebar)
            let host = sidebar.widgetHost
            sidebar.layoutSubtreeIfNeeded()
            let card = try #require(
                host.cardForTesting(SidebarWidgetSetting.documentStatsID) as? SidebarWidgetCardView
            )
            let initial = card.bodyHeightForTesting
            host.dragCardHeightForTesting(SidebarWidgetSetting.documentStatsID, by: 60)
            window.layoutIfNeeded(); sidebar.layoutSubtreeIfNeeded()
            #expect(card.bodyHeightForTesting > initial + 50)
            #expect(card.resizeHandleWindowFrameForTesting != nil)
        }
    }

    @Test func realPointerDragOnTheCardHandleResizesAndPersistsOutlineHeight() async throws {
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
            $0.verticalTabsSidebarWidth = 250
            $0.secondSidebarEnabled = false
            $0.groupVerticalTabsByProject = false
            $0.sidebarWidgets = [
                SidebarWidgetSetting(id: SidebarWidgetSetting.outlineID, enabled: true, position: .left),
            ]
        }
        let headings = (1...16).map { "## Heading \($0)" }.joined(separator: "\n\n")
        try await UIDriver.withDocument("# Title\n\n\(headings)\n\nBody.\n") { ui in
            OpenDocumentsModel.openDocuments = { [ui.controller] }
            OpenDocumentsModel.shared.refresh()
            ui.layout()
            let sidebar = try #require(ui.controller.verticalTabsSidebar)
            sidebar.layoutSubtreeIfNeeded()
            let host = sidebar.widgetHost
            let card = try #require(
                host.cardForTesting(SidebarWidgetSetting.outlineID) as? SidebarWidgetCardView
            )
            let outline = try #require(
                host.activeWidgetsForTesting[SidebarWidgetSetting.outlineID] as? SidebarOutlineWidget
            )
            #expect(outline.tableRowCountForTesting == 17)
            let before = card.bodyHeightForTesting
            let handle = try #require(card.resizeHandleWindowFrameForTesting)
            let start = NSPoint(x: handle.midX, y: handle.midY)
            let hit = ui.window.contentView?.hitTest(
                ui.window.contentView?.superview?.convert(start, from: nil) ?? start
            )
            #expect(hit is SidebarWidgetHeightHandle, "hit \(String(describing: hit))")
            try ui.input.drag(from: start, to: NSPoint(x: start.x, y: start.y - 70))
            ui.layout()
            sidebar.layoutSubtreeIfNeeded()
            let after = card.bodyHeightForTesting
            #expect(abs(after - (before + 70)) < 2, "height \(after) from \(before)")
            let saved = try #require(
                Preferences.shared.values.sidebarWidgets.first { $0.id == SidebarWidgetSetting.outlineID }
            )
            #expect(saved.height != nil && abs((saved.height ?? 0) - after) < 2)
            #expect(outline.tableRowCountForTesting == 17)
            let scroll = try #require(outline.widgetView.subviews.first as? NSScrollView)
            #expect(!scroll.isHidden)
            #expect(scroll.contentView.bounds.height > 50)
            #expect(ui.window.isKeyWindow == false)
        }
    }
}
