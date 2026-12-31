import AppKit
import Foundation
import MarkdownRender
import NativeUITestSupport
import Testing

@testable import DownrightApp
@testable import MarkdownRender

/// The gutter's hover preview must still name the section when the window has
/// sidebars open and little margin left between the rail and the prose.
@Suite("Density gutter hover titles", .serialized)
@MainActor
struct DensityGutterHoverTests {
    @Test func hoveringAMarkWithSidebarOpenShowsAndHidesTheSectionTitle() async throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 250
            $0.secondSidebarEnabled = false
            $0.groupVerticalTabsByProject = false
            $0.sidebarWidgets = SidebarWidgetSetting.defaults
        }
        try await UIDriver.withDocument(
            "# Title\n\n## Alpha section\n\nAlpha prose.\n\n## Beta section\n\nBeta prose.\n\n## Gamma section\n\nGamma prose.\n"
        ) { ui in
            ui.layout()
            let controller = ui.controller
            let window = ui.window
            let sidebar = try #require(controller.verticalTabsSidebar)
            #expect(!sidebar.isHidden)
            let gutter = controller.densityGutterView
            let sidebarMaxX = sidebar.convert(sidebar.bounds, to: nil).maxX
            let gutterFrame = gutter.convert(gutter.bounds, to: nil)
            #expect(abs(gutterFrame.minX - sidebarMaxX) < 2)
            let marks = gutter.markPositionsForTesting
            #expect(marks.count == 4)
            let point = gutter.convert(
                NSPoint(x: gutter.bounds.midX, y: marks[2]), to: nil
            )
            try ui.input.move(to: point)
            try await ui.wait(until: {
                gutter.previewIsVisibleForTesting
                    && gutter.previewTitleForTesting == "Beta section"
            }, "density-gutter preview title")
            let preview = gutter.previewWindowForTesting
            #expect(preview.parent === window)
            #expect(gutter.previewTitleForTesting == "Beta section")
            #expect(!preview.frame.intersects(window.convertToScreen(gutterFrame)))
            #expect(window.isKeyWindow == false)

            let exitPoint = gutter.convert(
                NSPoint(x: gutter.bounds.midX, y: marks[2]), to: nil
            )
            let exitEvent = try #require(NSEvent.otherEvent(
                with: .applicationDefined, location: exitPoint, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                subtype: 0, data1: 0, data2: 0
            ))
            gutter.mouseExited(with: exitEvent)
            try await ui.wait(until: { !gutter.previewIsVisibleForTesting },
                              "density-gutter preview dismissal")
            #expect(window.isKeyWindow == false)
        }
    }
}
