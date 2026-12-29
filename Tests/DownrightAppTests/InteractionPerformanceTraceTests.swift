import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// Every requested reader interaction emits a component-path performance span:
/// sidebar fold/unfold, search open/close, Tasks panel open/close and the
/// actions overflow menu build/update.
@Suite("Interaction performance traces", .serialized)
@MainActor
struct InteractionPerformanceTraceTests {
    final class Capture: @unchecked Sendable {
        var records: [PerformanceRecord] = []
        func names(for component: LogComponent) -> [String] {
            records.filter { $0.component == component }.map(\.name)
        }
    }

    private func withCapture(
        _ body: (Capture) throws -> Void
    ) throws {
        let suiteName = "interactiontrace.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let previousDefaults = AppLog.defaults
        let previousSink = AppLog.writeSink
        let previousRecordSink = PerformanceTrace.recordSink
        let previousSignposts = PerformanceTrace.emitSignposts
        let previousPreferences = Preferences.shared.values
        defer {
            AppLog.defaults = previousDefaults
            AppLog.writeSink = previousSink
            PerformanceTrace.recordSink = previousRecordSink
            PerformanceTrace.emitSignposts = previousSignposts
            Preferences.shared.update { $0 = previousPreferences }
            defaults.removePersistentDomain(forName: suiteName)
        }
        let capture = Capture()
        AppLog.defaults = defaults
        defaults.set("debug", forKey: AppLog.levelKey)
        AppLog.writeSink = { _, _, _ in }
        PerformanceTrace.emitSignposts = false
        PerformanceTrace.recordSink = { capture.records.append($0) }
        try body(capture)
    }

    private func makeSidebar() throws -> (VerticalTabsSidebarView, [OpenDocumentsModel.Item], [NSObject], URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("interaction-trace-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let project = root.appendingPathComponent("Alpha")
        try FileManager.default.createDirectory(
            at: project.appendingPathComponent(".git"), withIntermediateDirectories: true
        )
        try "# One\n".write(
            to: project.appendingPathComponent("one.md"), atomically: true, encoding: .utf8
        )
        try "# Two\n".write(
            to: project.appendingPathComponent("two.md"), atomically: true, encoding: .utf8
        )
        var tokens: [NSObject] = []
        var items: [OpenDocumentsModel.Item] = []
        for name in ["one.md", "two.md"] {
            let token = NSObject()
            tokens.append(token)
            items.append(OpenDocumentsModel.Item(
                id: ObjectIdentifier(token), title: name, subtitle: "",
                url: project.appendingPathComponent(name), isActive: false
            ))
        }
        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.groupsByProject = true
        sidebar.update(items: items)
        return (sidebar, items, tokens, root)
    }

    @Test func sidebarFoldUnfoldAndBatchActionsEmitSpans() throws {
        try withCapture { capture in
            let (sidebar, _, _, root) = try makeSidebar()
            defer { try? FileManager.default.removeItem(at: root) }
            let sectionID = try #require(sidebar.sections.first?.id)

            sidebar.toggleSectionForTesting(sectionID)
            sidebar.toggleSectionForTesting(sectionID)
            sidebar.collapseAllSectionsForTesting()
            sidebar.expandAllSectionsForTesting()

            let names = capture.names(for: "ui.sidebar")
            #expect(names == ["fold", "unfold", "collapse-all", "expand-all"])
            #expect(capture.records.contains {
                $0.name == "fold" && $0.metadata["section"] == sectionID
            })
        }
    }

    @Test func searchOpenAndCloseEmitSpans() throws {
        try withCapture { capture in
            let controller = DocumentWindowController()
            defer { controller.close() }
            _ = controller.window

            controller.showFindBar(replace: false)
            // Force the synchronous dismissal completion path so the close span
            // is observable without waiting for a compositor animation.
            controller.findBar?.removeFromSuperview()
            controller.dismissFindBar()

            let search = capture.records.filter { $0.component == LogComponent("ui.search") }
            #expect(search.map(\.name) == ["open", "close"])
            #expect(search.first?.metadata["presentation"] == "bar")
            #expect(search.last?.metadata["presentation"] == "bar")
        }
    }

    @Test func tasksPanelOpenAndCloseEmitSpans() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("interaction-tasks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("doc.md")
        try "# Tasks\n\n- [ ] One\n- [ ] Two\n".write(to: file, atomically: true, encoding: .utf8)

        try withCapture { capture in
            let controller = DocumentWindowController()
            defer { controller.close() }
            try controller.open(file, mode: .read)
            _ = controller.window

            controller.toggleTaskPanel()
            controller.closeTaskPanel()

            let names = capture.names(for: "panels.tasks")
            #expect(names.contains("open"))
            #expect(names.contains("close"))
        }
    }

    @Test func actionsMenuBuildAndUpdateEmitSpans() throws {
        try withCapture { capture in
            let controller = DocumentWindowController()
            defer { controller.close() }
            _ = controller.window

            controller.menuNeedsUpdate(NSMenu(title: "Actions"))

            let names = capture.names(for: "menu.actions")
            #expect(names.contains("build"))
            #expect(names.contains("update"))
        }
    }

    @Test func representativeInteractionBaselinesAreRecordedWhenRequested() throws {
        try withCapture { capture in
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("interaction-baseline-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let project = root.appendingPathComponent("Alpha")
            try FileManager.default.createDirectory(
                at: project.appendingPathComponent(".git"), withIntermediateDirectories: true
            )
            let directory = project.appendingPathComponent("docs")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var tokens: [NSObject] = []
            var items: [OpenDocumentsModel.Item] = []
            for index in 0..<200 {
                let name = "document-\(String(format: "%03d", index)).md"
                let url = directory.appendingPathComponent(name)
                try "# Document \(index)\n\nBody.\n".write(to: url, atomically: true, encoding: .utf8)
                let token = NSObject()
                tokens.append(token)
                items.append(OpenDocumentsModel.Item(
                    id: ObjectIdentifier(token), title: name, subtitle: "docs",
                    url: url, isActive: index == 0
                ))
            }
            let sidebar = VerticalTabsSidebarView(styleSheet: .current)
            sidebar.groupsByProject = true
            sidebar.update(items: items)
            let sectionID = try #require(sidebar.sections.first?.id)
            sidebar.toggleSectionForTesting(sectionID)
            sidebar.toggleSectionForTesting(sectionID)
            sidebar.collapseAllSectionsForTesting()
            sidebar.expandAllSectionsForTesting()

            let longFile = directory.appendingPathComponent("long.md")
            let lines = (0..<2000).map { "Line \($0) has a searchable word and prose." }.joined(separator: "\n")
            let tasks = (0..<200).map { "- [ ] Task \($0)" }.joined(separator: "\n")
            try "# Long\n\n\(lines)\n\n\(tasks)\n".write(
                to: longFile, atomically: true, encoding: .utf8
            )
            let controller = DocumentWindowController()
            defer { controller.close() }
            try controller.open(longFile, mode: .read)
            // Mirror the real journey: the document window has already had its
            // first key transition before a reader opens a floating panel.
            _ = controller.window
            controller.window?.makeKeyAndOrderFront(nil)
            controller.showFindBar(replace: false)
            controller.findBar?.removeFromSuperview()
            controller.dismissFindBar()
            controller.toggleTaskPanel()
            controller.closeTaskPanel()
            controller.menuNeedsUpdate(NSMenu(title: "Actions"))

            let linesOut = capture.records.map { record in
                String(
                    format: "%@\t%@\t%d\t%.3f\t%@",
                    record.component.path, record.name, record.count,
                    record.duration.inMilliseconds, record.metadata.keys.sorted().map { "\($0)=\(record.metadata[$0] ?? "")" }.joined(separator: ",")
                )
            }
            if let output = ProcessInfo.processInfo.environment["DOWNRIGHT_INTERACTION_BASELINE_OUTPUT"] {
                try linesOut.joined(separator: "\n").write(
                    toFile: output, atomically: true, encoding: .utf8
                )
            }
            let taskClose = try #require(capture.records.last {
                $0.component == LogComponent("panels.tasks") && $0.name == "close"
            })
            let childNames = Set(capture.records.filter {
                $0.component == LogComponent("panels.tasks") && $0.name.hasPrefix("close.")
            }.map(\.name))
            #expect(childNames.contains("close.makeKey"))
            #expect(childNames.contains("close.dismissFloatingSurface"))
            #expect(taskClose.duration < .milliseconds(250),
                    "the realistic keyed-window close must not pay the deferred first-render restore")
            #expect(capture.records.contains { $0.component == LogComponent("ui.sidebar") })
            #expect(capture.records.contains { $0.component == LogComponent("ui.search") })
            #expect(capture.records.contains { $0.component == LogComponent("panels.tasks") })
            #expect(capture.records.contains { $0.component == LogComponent("menu.actions") })
        }
    }
}
