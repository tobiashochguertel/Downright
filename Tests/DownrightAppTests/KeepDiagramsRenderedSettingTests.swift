import AppKit
import Foundation
import MarkdownCore
@testable import MarkdownRender
import Testing

@testable import DownrightApp

/// The "Keep diagrams rendered" preference is one persisted switch that
/// reaches every pane and applies live.
@Suite("Keep diagrams rendered setting", .serialized)
@MainActor
struct KeepDiagramsRenderedSettingTests {
    @Test func thePreferenceDefaultsOffAndRoundTrips() throws {
        let defaults = try JSONDecoder().decode(
            Preferences.Values.self,
            from: Data("{}".utf8)
        )
        #expect(defaults.keepDiagramsRendered == false)

        var values = Preferences.Values()
        values.keepDiagramsRendered = true
        let decoded = try JSONDecoder().decode(
            Preferences.Values.self, from: JSONEncoder().encode(values)
        )
        #expect(decoded.keepDiagramsRendered)
    }

    @Test func theSettingReachesEveryPaneAndAppliesLive() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }

        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("keep-diagrams-\(ProcessInfo.processInfo.processIdentifier)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("diagram.md")
        try "# Diagram\n\n```mermaid\nflowchart LR\n  A --> B\n```\n"
            .write(to: file, atomically: true, encoding: .utf8)

        Preferences.shared.update { $0.keepDiagramsRendered = true }
        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(file, mode: .live)

        #expect(controller.primaryContainer.textView.configuration.keepDiagramsRendered)
        controller.toggleSplitView()
        #expect(controller.splitContainer?.textView.configuration.keepDiagramsRendered == true)

        Preferences.shared.update { $0.keepDiagramsRendered = false }
        #expect(controller.primaryContainer.textView.configuration.keepDiagramsRendered == false)
        #expect(controller.splitContainer?.textView.configuration.keepDiagramsRendered == false)
    }
}
