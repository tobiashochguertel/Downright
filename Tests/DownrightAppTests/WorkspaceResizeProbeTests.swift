import AppKit
import Foundation
import Testing

@testable import DownrightApp

@Suite("Workspace resize probe", .serialized)
@MainActor
struct WorkspaceResizeProbeTests {
    @Test func manyDocumentsDoNotWidenTheWindow() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update { $0.tabPlacement = .verticalLeading }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("resize-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 1020, height: 780))
        defer { workspace.window?.orderOut(nil) }
        let window = try #require(workspace.window)
        var log = "start frame=\(window.frame) min=\(window.minSize)\n"
        for index in 0..<85 {
            let url = root.appendingPathComponent("doc-\(index).md")
            try Data("# Doc \(index)\n\nBody \(index).\n".utf8).write(to: url)
            let document = DocumentWindowController(workspace: workspace)
            try document.open(url, mode: .live)
            workspace.add(document, activate: true)
            if index % 5 == 0 || index == 84 {
                window.layoutIfNeeded()
                log += "doc=\(index) frame=\(window.frame.size) min=\(window.minSize) contentMin=\(window.contentMinSize)\n"
            }
        }
        try Data(log.utf8).write(to: URL(fileURLWithPath: "/tmp/resize-debug.txt"))
        #expect(window.frame.width < 1200, "85 documents must not widen the window")
    }
}
