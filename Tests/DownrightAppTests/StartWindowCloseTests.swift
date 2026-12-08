import AppKit
import Foundation
import NativeUITestSupport
import Testing

@testable import DownrightApp

/// The start window is a normal titled window: its close button has to work,
/// and closing it must not resurrect it.
@Suite("Start window close", .serialized)
@MainActor
struct StartWindowCloseTests {
    @Test func theCloseButtonIsEnabledAndClosesTheWindow() throws {
        let controller = StartWindowController(recents: [])
        let window = try #require(controller.window)
        window.orderBack(nil)
        window.layoutIfNeeded()
        let close = try #require(window.standardWindowButton(.closeButton))
        let point = close.convert(NSPoint(x: close.bounds.midX, y: close.bounds.midY), to: nil)
        try WindowInput(window).click(at: point)

        #expect(!window.isVisible, "the close button must close the start window")
    }

    @Test func theTrafficLightsAreHitInTheTitlebarStrip() throws {
        let controller = StartWindowController(recents: [])
        let window = try #require(controller.window)
        window.orderBack(nil)
        window.layoutIfNeeded()
        let close = try #require(window.standardWindowButton(.closeButton))
        let point = close.convert(
            NSPoint(x: close.bounds.midX, y: close.bounds.midY), to: nil
        )

        // The content view covers the window (fullSizeContentView); the strip
        // above contentLayoutRect must fall through to the window chrome.
        #expect(window.contentView?.hitTest(point) == nil)

        let minimised = try #require(window.standardWindowButton(.miniaturizeButton))
        let zoom = try #require(window.standardWindowButton(.zoomButton))
        for button in [minimised, zoom] {
            let buttonPoint = button.convert(
                NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil
            )
            #expect(window.contentView?.hitTest(buttonPoint) == nil)
        }
    }

    @Test func adocumentWorkspaceWithADocumentClosesFromItsCloseButton() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("close-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("clean.md")
        try Data("# Clean\n\nNothing to save.\n".utf8).write(to: url)

        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 620))
        let document = DocumentWindowController(workspace: workspace)
        try document.open(url, mode: .live)
        workspace.add(document, activate: true)
        workspace.showWindow(nil)
        let window = try #require(workspace.window)
        window.orderBack(nil)
        window.layoutIfNeeded()
        let close = try #require(window.standardWindowButton(.closeButton))
        let point = close.convert(
            NSPoint(x: close.bounds.midX, y: close.bounds.midY), to: nil
        )

        try WindowInput(window).click(at: point)

        #expect(!window.isVisible, "a workspace with a clean document closes from its close button")
    }

    @Test func adocumentWorkspaceClosesFromItsCloseButton() throws {
        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 620))
        workspace.showWindow(nil)
        let window = try #require(workspace.window)
        window.orderBack(nil)
        window.layoutIfNeeded()
        let close = try #require(window.standardWindowButton(.closeButton))
        let point = close.convert(
            NSPoint(x: close.bounds.midX, y: close.bounds.midY), to: nil
        )

        try WindowInput(window).click(at: point)

        #expect(!window.isVisible, "an empty workspace closes from its close button")
    }
}
