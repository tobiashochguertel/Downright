import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// A restored window has to be reachable and resizable: a frame wider than the
/// screen cannot be dragged back into shape.
@Suite("Session restore", .serialized)
@MainActor
struct SessionRestoreTests {
    private var screen: NSRect { (NSScreen.main ?? NSScreen.screens[0]).visibleFrame }

    @Test func aFrameWiderThanTheScreenComesBackWithinIt() throws {
        let tooWide = NSRect(x: 66, y: 100, width: screen.width + 1600, height: 728)

        let restored = try #require(AppDelegate.reachableFrame(tooWide))

        #expect(restored.width <= screen.width)
        #expect(restored.height <= screen.height)
        #expect(restored.maxY == tooWide.maxY, "the title bar keeps its edge")
    }

    @Test func aReachableFrameKeepsItsSizeAndPosition() throws {
        let frame = NSRect(x: 100, y: 120, width: 900, height: 600)

        #expect(AppDelegate.reachableFrame(frame) == frame)
    }

    @Test func anOffscreenFrameIsCentredOnTheMainScreen() throws {
        let lost = NSRect(x: 40_000, y: 40_000, width: 900, height: 600)

        let restored = try #require(AppDelegate.reachableFrame(lost))

        #expect(abs(restored.midX - screen.midX) < 1)
        #expect(abs(restored.midY - screen.midY) < 1)
    }

    @Test func aRestoredDocumentIsRegisteredButNotBuilt() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lazy-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("lazy.md")
        try Data("# Lazy\n\nNot built until shown.\n".utf8).write(to: url)

        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 620))
        defer { workspace.window?.orderOut(nil) }
        let document = DocumentWindowController(workspace: workspace, url: url, mode: .live)
        workspace.add(document, activate: false)

        #expect(document.pendingOpen != nil, "a restored document holds its file, nothing more")
        #expect(document.hostedContentViewController == nil, "no view until it is shown")
        #expect(document.displayTitle == "lazy.md")

        workspace.activate(document)

        #expect(document.pendingOpen == nil)
        #expect(document.hostedContentViewController != nil)
        #expect(workspace.window?.contentViewController === document.hostedContentViewController)
    }
}
