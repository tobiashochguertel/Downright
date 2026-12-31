import AppKit
import Foundation
import MarkdownRender
import NativeUITestSupport
import Testing

@testable import DownrightApp

/// The toolbar Find button is the Action Bar path to search. One real click
/// must show and focus the Find bar, and closing/reopening must keep the
/// keyboard flow predictable without a second click.
@Suite("Toolbar search action", .serialized)
@MainActor
struct SearchToolbarActionTests {
    private func findButtonPoint(_ controller: DocumentWindowController) throws -> NSPoint {
        let button = try #require(controller.toolbarFindButton)
        let rect = button.convert(button.bounds, to: nil)
        return NSPoint(x: rect.midX, y: rect.midY)
    }

    @Test func firstRealClickOpensFindAndAcceptsTyping() async throws {
        try await UIDriver.withDocument("# Title\n\nSome searchable text here.\n") { ui in
            ui.layout()
            try ui.input.click(at: try findButtonPoint(ui.controller))
            let bar = try #require(ui.controller.findBar, "first click did not open Find")
            #expect(bar.contentIsImmediatelyVisibleForTesting)
            #expect(ui.controller.toolbarFindButton?.acceptsFirstMouse(for: nil) == true)
            let field = bar.searchFieldForTesting
            #expect(ui.window.firstResponder === field.currentEditor()
                || ui.window.firstResponder === field,
                "find field is not first responder: \(String(describing: ui.window.firstResponder))")
            try ui.input.type("searchable")
            #expect(bar.currentQuery.text == "searchable")
            #expect(ui.window.isKeyWindow == false)
        }
    }

    @Test func repeatedToolbarClicksCloseReopenAndKeepTheQuery() async throws {
        try await UIDriver.withDocument("# Title\n\nSome searchable text here.\n") { ui in
            ui.layout()
            let point = try findButtonPoint(ui.controller)
            try ui.input.click(at: point)
            let bar = try #require(ui.controller.findBar)
            try ui.input.type("searchable")
            #expect(bar.currentQuery.text == "searchable")

            try ui.input.click(at: point)
            #expect(ui.controller.findBar == nil, "a second toolbar click toggles Find closed")

            try ui.input.click(at: point)
            let reopened = try #require(ui.controller.findBar, "third click did not reopen Find")
            #expect(reopened.currentQuery.text == "searchable",
                    "reopening Find retained the search query")
            #expect(ui.window.firstResponder === reopened.searchFieldForTesting.currentEditor()
                || ui.window.firstResponder === reopened.searchFieldForTesting)
            #expect(ui.window.isKeyWindow == false)
        }
    }

    @Test func toolbarClickWorksInSourceFocusAndReadModes() async throws {
        try await UIDriver.withDocument("# Title\n\nSome searchable text here.\n", mode: .read) { ui in
            ui.layout()
            try ui.input.click(at: try findButtonPoint(ui.controller))
            let bar = try #require(ui.controller.findBar)
            #expect(ui.window.firstResponder === bar.searchFieldForTesting.currentEditor()
                || ui.window.firstResponder === bar.searchFieldForTesting)
            ui.controller.dismissFindBar()
            ui.layout()
            ui.controller.changePresentation(to: 1)
            ui.layout()
            try ui.input.click(at: try findButtonPoint(ui.controller))
            let sourceBar = try #require(ui.controller.findBar)
            #expect(ui.window.firstResponder === sourceBar.searchFieldForTesting.currentEditor()
                || ui.window.firstResponder === sourceBar.searchFieldForTesting)
            #expect(ui.window.isKeyWindow == false)
        }
    }
    @Test func toolbarSearchOpenStaysWithinItsTraceBudgetWithSidebarAndLargeDocument() async throws {
        let suiteName = "search-toolbar-performance.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let previousPreferences = Preferences.shared.values
        let previousProvider = OpenDocumentsModel.openDocuments
        let previousDefaults = AppLog.defaults
        let previousSink = AppLog.writeSink
        let previousRecordSink = PerformanceTrace.recordSink
        let previousSignposts = PerformanceTrace.emitSignposts
        var records: [PerformanceRecord] = []
        defer {
            OpenDocumentsModel.openDocuments = previousProvider
            OpenDocumentsModel.shared.refresh()
            Preferences.shared.update { $0 = previousPreferences }
            AppLog.defaults = previousDefaults
            AppLog.writeSink = previousSink
            PerformanceTrace.recordSink = previousRecordSink
            PerformanceTrace.emitSignposts = previousSignposts
            defaults.removePersistentDomain(forName: suiteName)
        }
        AppLog.defaults = defaults
        defaults.set("debug", forKey: AppLog.levelKey)
        AppLog.writeSink = { _, _, _ in }
        PerformanceTrace.emitSignposts = false
        PerformanceTrace.recordSink = { records.append($0) }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 240
            $0.secondSidebarEnabled = false
            $0.groupVerticalTabsByProject = true
            $0.sidebarWidgets = [
                SidebarWidgetSetting(
                    id: SidebarWidgetSetting.outlineID, enabled: true, position: .left
                ),
            ]
        }
        let lines = (0..<2000).map { "Line \($0) has a searchable word and prose." }
            .joined(separator: "\n")
        try await UIDriver.withDocument("# Title\n\n\(lines)\n") { ui in
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("search-sidebar-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let project = root.appendingPathComponent("Alpha")
            try FileManager.default.createDirectory(
                at: project.appendingPathComponent(".git"), withIntermediateDirectories: true
            )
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
            OpenDocumentsModel.openDocuments = { [ui.controller] + pending }
            OpenDocumentsModel.shared.refresh()
            ui.layout()
            records.removeAll()
            let point = try findButtonPoint(ui.controller)
            let start = ContinuousClock.now
            try ui.input.click(at: point)
            let clickDuration = start.duration(to: .now)
            ui.layout()
            let totalDuration = start.duration(to: .now)
            let searchRecords = records.filter {
                $0.component == LogComponent("ui.search")
                    || $0.component == LogComponent("ui.search.phase")
            }
            if let output = ProcessInfo.processInfo.environment["DOWNRIGHT_SEARCH_BASELINE_OUTPUT"] {
                let lines = [
                    String(format: "click_ms\t%.3f", clickDuration.inMilliseconds),
                    String(format: "click_layout_ms\t%.3f", totalDuration.inMilliseconds),
                ] + searchRecords.map { record in
                    String(
                        format: "%@\t%@\t%.3f",
                        record.component.path, record.name, record.duration.inMilliseconds
                    )
                }
                try lines.joined(separator: "\n").write(
                    toFile: output, atomically: true, encoding: .utf8
                )
            }
            let open = try #require(searchRecords.first { $0.name == "open" })
            #expect(open.duration < .milliseconds(250),
                    "search open span \(open.duration.inMilliseconds) ms")
            #expect(totalDuration < .milliseconds(300),
                    "first click plus layout \(totalDuration.inMilliseconds) ms")
            let entrance = try #require(searchRecords.first { $0.name == "open.entrance" })
            #expect(entrance.duration < .milliseconds(20),
                    "search entrance is not blocking visibility: \(entrance.duration.inMilliseconds) ms")
            let bar = try #require(ui.controller.findBar)
            let field = bar.searchFieldForTesting
            #expect(ui.window.firstResponder === field.currentEditor()
                || ui.window.firstResponder === field)
            #expect(ui.window.isKeyWindow == false)
        }
    }

    @Test func firstClickFocusesFindWithSidebarAndTaskPanelOpen() async throws {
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
            $0.verticalTabsSidebarWidth = 230
            $0.secondSidebarEnabled = false
            $0.sidebarWidgets = [
                SidebarWidgetSetting(
                    id: SidebarWidgetSetting.outlineID, enabled: true, position: .left
                ),
            ]
        }
        try await UIDriver.withDocument("# Title\n\n## Section\n\n- [ ] Task one\n\nSearchable body.\n") { ui in
            OpenDocumentsModel.openDocuments = { [ui.controller] }
            OpenDocumentsModel.shared.refresh()
            ui.layout()
            ui.controller.toggleTaskPanel()
            ui.layout()
            #expect(ui.controller.floatingSurface != nil)
            try ui.input.click(at: try findButtonPoint(ui.controller))
            let bar = try #require(ui.controller.findBar)
            let field = bar.searchFieldForTesting
            #expect(ui.window.firstResponder === field.currentEditor()
                || ui.window.firstResponder === field,
                "find field did not take focus with the Tasks panel open: \(String(describing: ui.window.firstResponder))")
            try ui.input.type("searchable")
            #expect(bar.currentQuery.text == "searchable")
            #expect(ui.window.isKeyWindow == false)
        }
    }

}
