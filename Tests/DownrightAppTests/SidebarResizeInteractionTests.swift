import AppKit
import Foundation
import NativeUITestSupport
import Testing

@testable import DownrightApp

@Suite("Sidebar resize interaction", .serialized)
@MainActor
struct SidebarResizeInteractionTests {
    private func withController(
        _ configure: (inout Preferences.Values) -> Void = { _ in },
        _ body: (DocumentWindowController, NSWindow) throws -> Void
    ) throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 220
            $0.secondSidebarEnabled = true
            $0.openDocumentsSidebarPosition = .left
            $0.secondarySidebarCollapsed = false
            $0.secondarySidebarWidth = 200
            configure(&$0)
        }
        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 1200, height: 700))
        controller.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: window))
        window.layoutIfNeeded()
        try body(controller, window)
    }

    @Test func expandedSidebarsKeepTheirResizeHandlesEvenWithHiddenCollapseStrategy() throws {
        try withController { controller, _ in
            let sidebar = try #require(controller.verticalTabsSidebar)
            let secondary = try #require(controller.secondarySidebar)
            #expect(controller.sidebarCollapseStrategy.id == "hidden")
            #expect(!sidebar.resizeHandleIsHiddenForTesting)
            #expect(!secondary.resizeHandleIsHiddenForTesting)

            Preferences.shared.update { $0.verticalTabsCollapsed = true }
            controller.applyVerticalTabsPreference()
            #expect(sidebar.resizeHandleIsHiddenForTesting)
            Preferences.shared.update { $0.verticalTabsCollapsed = false }
            controller.applyVerticalTabsPreference()
            #expect(!sidebar.resizeHandleIsHiddenForTesting)

            Preferences.shared.update { $0.secondarySidebarCollapsed = true }
            controller.applyVerticalTabsPreference()
            #expect(secondary.resizeHandleIsHiddenForTesting)
            Preferences.shared.update { $0.secondarySidebarCollapsed = false }
            controller.applyVerticalTabsPreference()
            #expect(!secondary.resizeHandleIsHiddenForTesting)
        }
    }

    @Test func draggingBothHandlesWithWindowInputResizesAndPersists() throws {
        try withController { controller, window in
            window.layoutIfNeeded()
            let sidebar = try #require(controller.verticalTabsSidebar)
            let secondary = try #require(controller.secondarySidebar)
            let input = WindowInput(window)

            // Primary sidebar is on the left; its inner edge is the right edge.
            let leftHandle = try #require(sidebar.resizeHandleWindowFrameForTesting)
            #expect(abs(leftHandle.width - 6) < 1)
            let start = NSPoint(x: leftHandle.midX, y: leftHandle.midY)
            let hit = window.contentView?.hitTest(window.contentView?.superview?.convert(start, from: nil) ?? start)
            #expect(hit is SidebarResizeHandle, "hit \(String(describing: hit)) instead of the resize handle")
            try input.drag(from: start, to: NSPoint(x: start.x + 40, y: start.y))
            window.layoutIfNeeded()
            #expect(abs(sidebar.frame.width - 260) < 1)
            #expect(Preferences.shared.values.verticalTabsSidebarWidth == 260)

            // Secondary sidebar is on the right; dragging its left edge left widens it.
            let rightHandle = try #require(secondary.resizeHandleWindowFrameForTesting)
            let startRight = NSPoint(x: rightHandle.midX, y: rightHandle.midY)
            let rightHit = window.contentView?.hitTest(
                window.contentView?.superview?.convert(startRight, from: nil) ?? startRight
            )
            #expect(rightHit is SidebarResizeHandle, "hit \(String(describing: rightHit)) instead of the resize handle")
            try input.drag(from: startRight, to: NSPoint(x: startRight.x - 35, y: startRight.y))
            window.layoutIfNeeded()
            #expect(abs(secondary.frame.width - 235) < 1)
            #expect(Preferences.shared.values.secondarySidebarWidth == 235)
            #expect(abs(sidebar.frame.width - 260) < 1)
            #expect(abs(controller.documentArea.frame.width - (1200 - 260 - 235)) < 2)
        }
    }

    @Test func swappedSidebarsStillDragTheirInnerHandles() throws {
        try withController({ $0.openDocumentsSidebarPosition = .right }) { controller, window in
            window.layoutIfNeeded()
            let sidebar = try #require(controller.verticalTabsSidebar)
            let secondary = try #require(controller.secondarySidebar)
            #expect(sidebar.position == .right)
            #expect(secondary.position == .left)
            let input = WindowInput(window)

            let rightHandle = try #require(sidebar.resizeHandleWindowFrameForTesting)
            let start = NSPoint(x: rightHandle.midX, y: rightHandle.midY)
            try input.drag(from: start, to: NSPoint(x: start.x - 30, y: start.y))
            window.layoutIfNeeded()
            #expect(abs(sidebar.frame.width - 250) < 1)
            #expect(Preferences.shared.values.verticalTabsSidebarWidth == 250)

            let leftHandle = try #require(secondary.resizeHandleWindowFrameForTesting)
            let startLeft = NSPoint(x: leftHandle.midX, y: leftHandle.midY)
            try input.drag(from: startLeft, to: NSPoint(x: startLeft.x + 30, y: startLeft.y))
            window.layoutIfNeeded()
            #expect(abs(secondary.frame.width - 230) < 1)
            #expect(Preferences.shared.values.secondarySidebarWidth == 230)
        }
    }

    @Test func draggingClampsToMinimumAndMaximumWidths() throws {
        try withController { controller, window in
            window.layoutIfNeeded()
            let sidebar = try #require(controller.verticalTabsSidebar)
            let input = WindowInput(window)
            let handle = try #require(sidebar.resizeHandleWindowFrameForTesting)
            let start = NSPoint(x: handle.midX, y: handle.midY)

            try input.drag(from: start, to: NSPoint(x: start.x + 600, y: start.y))
            window.layoutIfNeeded()
            #expect(abs(sidebar.frame.width - VerticalTabsSidebarView.maximumExpandedWidth) < 1)

            let grown = try #require(sidebar.resizeHandleWindowFrameForTesting)
            try input.drag(
                from: NSPoint(x: grown.midX, y: grown.midY),
                to: NSPoint(x: grown.midX - 600, y: grown.midY)
            )
            window.layoutIfNeeded()
            #expect(abs(sidebar.frame.width - VerticalTabsSidebarView.minimumExpandedWidth) < 1)
        }
    }
}
