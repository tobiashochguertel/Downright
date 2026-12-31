import AppKit
import Foundation
import NativeUITestSupport
import Testing

@testable import DownrightApp

/// The vertical sidebar open/close journey must stay cheap: a header toggle
/// changes one collapsed flag and lets AppKit lay the existing rows and widgets
/// out. This suite records the synchronous toggle work and the first layout
/// pass, and pins the invariant that neither the document tree nor the widget
/// state is rebuilt just to hide and show the sidebar.
@Suite("Sidebar open performance", .serialized)
@MainActor
struct SidebarOpenPerformanceTests {
    final class Capture: @unchecked Sendable {
        var records: [PerformanceRecord] = []
        func names(for component: LogComponent) -> [String] {
            records.filter { $0.component == component }.map(\.name)
        }
    }

    private struct Fixture {
        let controller: DocumentWindowController
        let window: NSWindow
        let file: URL
    }

    private func withFixture(
        documents: Int,
        widgets: Bool,
        collapsed: Bool = true,
        body: (Fixture, Capture) throws -> Void
    ) throws {
        let suiteName = "sidebar-performance.\(UUID().uuidString)"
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
            $0.verticalTabsCollapsed = collapsed
            $0.verticalTabsSidebarWidth = 250
            $0.secondSidebarEnabled = false
            $0.groupVerticalTabsByProject = true
            $0.verticalSidebarProjectSort = .openedFirst
            $0.verticalSidebarDocumentSort = .workspace
            $0.sidebarWidgets = widgets
                ? [
                    SidebarWidgetSetting(
                        id: SidebarWidgetSetting.outlineID, enabled: true, position: .left
                    ),
                    SidebarWidgetSetting(
                        id: SidebarWidgetSetting.documentStatsID, enabled: true, position: .left
                    ),
                ]
                : SidebarWidgetSetting.defaults
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sidebar-performance-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Alpha")
        try FileManager.default.createDirectory(
            at: project.appendingPathComponent(".git"), withIntermediateDirectories: true
        )
        var urls: [URL] = []
        for index in 0..<documents {
            let url = project.appendingPathComponent(
                "document-\(String(format: "%03d", index)).md"
            )
            try "# Document \(index)\n\nBody.\n".write(
                to: url, atomically: true, encoding: .utf8
            )
            urls.append(url)
        }
        let activeFile = urls[0]
        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(activeFile, mode: .read)
        guard documents > 1 else {
            OpenDocumentsModel.openDocuments = { [controller] }
            OpenDocumentsModel.shared.refresh()
            let window = try #require(controller.window)
            window.setContentSize(NSSize(width: 1200, height: 760))
            window.layoutIfNeeded()
            try body(Fixture(controller: controller, window: window, file: activeFile), capture)
            return
        }
        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 1200, height: 760))
        defer {
            workspace.window?.orderOut(nil)
            workspace.close()
        }
        let pending = urls.dropFirst().map {
            DocumentWindowController(workspace: workspace, url: $0, mode: .read)
        }
        OpenDocumentsModel.openDocuments = { [controller] + pending }
        OpenDocumentsModel.shared.refresh()
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 1200, height: 760))
        window.layoutIfNeeded()
        try body(Fixture(controller: controller, window: window, file: activeFile), capture)
    }

    @Test func togglingTheSidebarWith200DocumentsAndWidgetsStaysBounded() throws {
        try withFixture(documents: 200, widgets: true) { fixture, capture in
            let controller = fixture.controller
            let window = fixture.window
            let sidebar = try #require(controller.verticalTabsSidebar)
            let button = try #require(controller.toolbarLeftSidebarButton)
            window.layoutIfNeeded()
            #expect(Preferences.shared.values.verticalTabsCollapsed)

            capture.records.removeAll()
            var durations: [Duration] = []
            var firstCard: NSView?
            for cycle in 0..<2 {
                let start = ContinuousClock.now
                button.performClick(nil)
                window.layoutIfNeeded()
                sidebar.layoutSubtreeIfNeeded()
                durations.append(start.duration(to: .now))
                let card = try #require(sidebar.widgetHost.cardForTesting(
                    SidebarWidgetSetting.documentStatsID
                ))
                if cycle == 0 {
                    firstCard = card
                } else {
                    #expect(card === firstCard, "reopening must keep the existing widget cards")
                }
                let startCollapse = ContinuousClock.now
                button.performClick(nil)
                window.layoutIfNeeded()
                sidebar.layoutSubtreeIfNeeded()
                durations.append(startCollapse.duration(to: .now))
            }

            let toggleDurations = capture.records
                .filter { $0.component == LogComponent("ui.sidebar") && $0.name == "toggle" }
                .map(\.duration)
            if let output = ProcessInfo.processInfo.environment["DOWNRIGHT_SIDEBAR_BASELINE_OUTPUT"] {
                let lines = [
                    "external_ms\t" + durations.map { String(format: "%.3f", $0.inMilliseconds) }.joined(separator: ","),
                    "span_toggle_ms\t" + toggleDurations.map { String(format: "%.3f", $0.inMilliseconds) }.joined(separator: ","),
                ] + capture.records.map { record in
                    String(format: "%@\t%@\t%.3f", record.component.path, record.name, record.duration.inMilliseconds)
                }
                try lines.joined(separator: "\n").write(
                    toFile: output, atomically: true, encoding: .utf8
                )
            }
            // Baseline on main with the same fixture: 2.35-2.70 s in the
            // synchronous toggle span and 2.43-2.81 s wall clock with layout.
            // The open/close path must not restyle the document, rebuild rows
            // or re-arrange the stack when only the collapsed flag changed.
            func medianMs(_ values: [Duration]) -> Double {
                let sorted = values.map(\.inMilliseconds).sorted()
                let middle = sorted.count / 2
                return sorted.count % 2 == 1
                    ? sorted[middle]
                    : (sorted[middle - 1] + sorted[middle]) / 2
            }
            let medianToggle = medianMs(toggleDurations)
            #expect(medianToggle < 600,
                    "median sidebar toggle span \(String(format: "%.1f", medianToggle)) ms")
            let medianWall = medianMs(durations)
            #expect(medianWall < 900,
                    "median toggle + layout \(String(format: "%.1f", medianWall)) ms; samples \(durations.map { String(format: "%.1f", $0.inMilliseconds) })")
            #expect(!capture.records.contains {
                $0.component == LogComponent("ui.theme") && $0.name == "apply"
            }, "toggling the sidebar must not reapply an unchanged theme sheet")
            #expect(capture.records.contains {
                $0.component == LogComponent("ui.sidebar") && $0.name == "apply"
            })
            #expect(sidebar.rowCountForTesting == 200)
            #expect(!window.isKeyWindow)
            button.performClick(nil)
            window.layoutIfNeeded()
            #expect(sidebar.widgetHost.cardCountForTesting == 2)
            #expect(sidebar.rowCountForTesting == 200)
            button.performClick(nil)
            window.layoutIfNeeded()
        }
    }

    @Test func headerToggleOpensAndClosesTheRealSidebarWithoutFocusSteal() async throws {
        let previous = Preferences.shared.values
        let previousProvider = OpenDocumentsModel.openDocuments
        defer {
            OpenDocumentsModel.openDocuments = previousProvider
            OpenDocumentsModel.shared.refresh()
            Preferences.shared.update { $0 = previous }
        }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = true
            $0.verticalTabsSidebarWidth = 250
            $0.secondSidebarEnabled = false
            $0.sidebarWidgets = [
                SidebarWidgetSetting(
                    id: SidebarWidgetSetting.outlineID, enabled: true, position: .left
                ),
            ]
        }
        try await UIDriver.withDocument("# Title\n\n## One\n\nBody.\n") { ui in
            OpenDocumentsModel.openDocuments = { [ui.controller] }
            OpenDocumentsModel.shared.refresh()
            ui.layout()
            let controller = ui.controller
            let sidebar = try #require(controller.verticalTabsSidebar)
            let button = try #require(controller.toolbarLeftSidebarButton)
            #expect(sidebar.isHidden)
            let rect = button.convert(button.bounds, to: nil)
            try ui.input.click(at: NSPoint(x: rect.midX, y: rect.midY))
            ui.layout()
            #expect(!sidebar.isHidden)
            #expect(sidebar.rowCountForTesting == 1)
            #expect(sidebar.widgetHost.cardCountForTesting == 1)
            #expect(ui.window.isKeyWindow == false)

            try ui.input.click(at: NSPoint(x: rect.midX, y: rect.midY))
            ui.layout()
            #expect(sidebar.isHidden)
            #expect(ui.window.isKeyWindow == false)
        }
    }
}
