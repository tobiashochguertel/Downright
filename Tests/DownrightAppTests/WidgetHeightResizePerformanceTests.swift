import AppKit
import Foundation
import MarkdownRender
import NativeUITestSupport
import Testing

@testable import DownrightApp

/// A widget-height drag updates one card constraint and persists once on
/// mouse-up. The sidebar's 20 open documents and the document text must not be
/// rebuilt on every pointer event or on the release.
@Suite("Widget height resize performance", .serialized)
@MainActor
struct WidgetHeightResizePerformanceTests {
    final class Capture: @unchecked Sendable {
        var records: [PerformanceRecord] = []
    }

    @Test func draggingTheWidgetHandleUpdatesCardAndPersistsOnce() async throws {
        let suiteName = "widget-resize-performance.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let previous = Preferences.shared.values
        let previousProvider = OpenDocumentsModel.openDocuments
        let previousDefaults = AppLog.defaults
        let previousSink = AppLog.writeSink
        let previousRecordSink = PerformanceTrace.recordSink
        let previousSignposts = PerformanceTrace.emitSignposts
        defer {
            OpenDocumentsModel.openDocuments = previousProvider
            OpenDocumentsModel.shared.refresh()
            Preferences.shared.update { $0 = previous }
            AppLog.defaults = previousDefaults
            AppLog.writeSink = previousSink
            PerformanceTrace.recordSink = previousRecordSink
            PerformanceTrace.emitSignposts = previousSignposts
            defaults.removePersistentDomain(forName: suiteName)
        }
        let capture = Capture()
        AppLog.defaults = defaults
        defaults.set("debug", forKey: AppLog.levelKey)
        AppLog.writeSink = { _, _, _ in }
        PerformanceTrace.emitSignposts = false
        PerformanceTrace.recordSink = { capture.records.append($0) }

        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 250
            $0.secondSidebarEnabled = false
            $0.groupVerticalTabsByProject = false
            $0.sidebarWidgets = [
                SidebarWidgetSetting(
                    id: SidebarWidgetSetting.outlineID, enabled: true, position: .left
                ),
                SidebarWidgetSetting(
                    id: SidebarWidgetSetting.documentStatsID, enabled: true, position: .left
                ),
            ]
        }

        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Alpha")
        try FileManager.default.createDirectory(
            at: project.appendingPathComponent(".git"), withIntermediateDirectories: true
        )
        let activeFile = project.appendingPathComponent("active.md")
        let headings = (1...16).map { "## Heading \($0)" }.joined(separator: "\n\n")
        try "# Title\n\n\(headings)\n\nBody.\n".write(
            to: activeFile, atomically: true, encoding: .utf8
        )
        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(activeFile, mode: .read)
        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 1100, height: 760))
        defer {
            workspace.window?.orderOut(nil)
            workspace.close()
        }
        var pending: [DocumentWindowController] = []
        for index in 0..<20 {
            let url = project.appendingPathComponent("doc-\(index).md")
            try "# Doc \(index)\n".write(to: url, atomically: true, encoding: .utf8)
            pending.append(
                DocumentWindowController(workspace: workspace, url: url, mode: .read)
            )
        }
        OpenDocumentsModel.openDocuments = { [controller] + pending }
        OpenDocumentsModel.shared.refresh()
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 1100, height: 760))
        window.layoutIfNeeded()
        let input = WindowInput(window)
        let sidebar = try #require(controller.verticalTabsSidebar)
        sidebar.layoutSubtreeIfNeeded()
        let host = sidebar.widgetHost
        let card = try #require(
            host.cardForTesting(SidebarWidgetSetting.outlineID) as? SidebarWidgetCardView
        )
        let outline = try #require(
            host.activeWidgetsForTesting[SidebarWidgetSetting.outlineID] as? SidebarOutlineWidget
        )
        let before = card.bodyHeightForTesting
        let handle = try #require(card.resizeHandleWindowFrameForTesting)
        let start = NSPoint(x: handle.midX, y: handle.midY)
        let hit = window.contentView?.hitTest(
            window.contentView?.superview?.convert(start, from: nil) ?? start
        )
        #expect(hit is SidebarWidgetHeightHandle, "hit \(String(describing: hit))")
        capture.records.removeAll()

        let dragStart = ContinuousClock.now
        try input.drag(
            from: start, to: NSPoint(x: start.x, y: start.y - 60), steps: 12
        )
        let dragDuration = dragStart.duration(to: .now)
        let layoutStart = ContinuousClock.now
        window.layoutIfNeeded()
        sidebar.layoutSubtreeIfNeeded()
        let layoutDuration = layoutStart.duration(to: .now)

        let widgetRecords = capture.records.filter {
            $0.component == LogComponent("ui.sidebar.widget")
        }
        if let output = ProcessInfo.processInfo.environment["DOWNRIGHT_WIDGET_BASELINE_OUTPUT"] {
            let lines = [
                String(format: "drag_ms\t%.3f", dragDuration.inMilliseconds),
                String(format: "layout_ms\t%.3f", layoutDuration.inMilliseconds),
            ] + widgetRecords.map { record in
                String(
                    format: "%@\t%@\t%.3f",
                    record.component.path, record.name, record.duration.inMilliseconds
                )
            }
            try lines.joined(separator: "\n").write(
                toFile: output, atomically: true, encoding: .utf8
            )
        }
        let after = card.bodyHeightForTesting
        #expect(abs(after - (before + 60)) < 2, "height \(after) from \(before)")
        let saved = try #require(
            Preferences.shared.values.sidebarWidgets.first { $0.id == SidebarWidgetSetting.outlineID }
        )
        #expect(saved.height != nil && abs((saved.height ?? 0) - after) < 2)
        #expect(outline.tableRowCountForTesting == 17)
        let scroll = try #require(outline.widgetView.subviews.first as? NSScrollView)
        #expect(!scroll.isHidden)
        #expect(scroll.contentView.bounds.height > 50)
        #expect(!window.isKeyWindow)
        let handleView = card.resizeHandleForTesting
        handleView.resetCursorRects()
        #expect(handleView.cursorRectUsesResizeForTesting)
        #expect(!handleView.isDraggingForTesting)
        #expect(handleView.cursorResetCountForTesting >= 1,
                "mouse-up must actively reset the resize cursor")
        #expect(widgetRecords.contains { $0.name == "mouse-up" })
        #expect(widgetRecords.contains { $0.name == "drag-end" })
        #expect(widgetRecords.contains { $0.name == "drag-apply" })
    }
}
