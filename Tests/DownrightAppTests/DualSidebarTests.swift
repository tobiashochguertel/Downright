import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// The opt-in second sidebar. Existing single-sidebar behavior stays the
/// default; with the option on, the open-documents surface keeps its own
/// width/collapse state while it moves between the left and right sides.
@Suite("Dual sidebar", .serialized)
@MainActor
struct DualSidebarTests {
    private func withController(
        width: CGFloat = 1200,
        configure: (inout Preferences.Values) -> Void = { _ in },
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
            $0.secondarySidebarWidth = 220
            configure(&$0)
        }

        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        resize(controller, width: width)
        try body(controller, window)
    }

    private func resize(_ controller: DocumentWindowController, width: CGFloat) {
        controller.window?.setContentSize(NSSize(width: width, height: 700))
        controller.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: controller.window))
        controller.window?.layoutIfNeeded()
    }

    private func x(of view: NSView, in container: NSView) -> CGFloat {
        view.convert(view.bounds, to: container).minX
    }

    @Test func theSecondSidebarIsOffByDefaultAndSingleLayoutIsUnchanged() throws {
        try withController(configure: { $0.secondSidebarEnabled = false }) { controller, window in
            window.layoutIfNeeded()
            let row = try #require(controller.contentRow)
            let sidebar = try #require(controller.verticalTabsSidebar)
            let secondary = try #require(controller.secondarySidebar)

            #expect(sidebar.isHidden == false)
            #expect(sidebar.position == .left)
            #expect(secondary.isHidden)
            #expect(!row.arrangedSubviews.contains(secondary))
            #expect(row.arrangedSubviews.contains(sidebar))
        }
    }

    @Test func enablingTheOptionShowsTwoSidebarsOnOppositeSides() throws {
        try withController { controller, window in
            window.layoutIfNeeded()
            let sidebar = try #require(controller.verticalTabsSidebar)
            let secondary = try #require(controller.secondarySidebar)
            let documentArea = try #require(controller.documentArea)
            let row = try #require(controller.contentRow)

            #expect(!sidebar.isHidden)
            #expect(!secondary.isHidden)
            #expect(sidebar.position == .left)
            #expect(secondary.position == .right)
            #expect(x(of: sidebar, in: row) < x(of: documentArea, in: row))
            #expect(x(of: documentArea, in: row) < x(of: secondary, in: row))
            #expect(abs(sidebar.frame.width - 220) < 1)
            #expect(abs(secondary.frame.width - 220) < 1)
        }
    }

    @Test func swappingTheOpenDocumentsSidebarPreservesBothSidebarsState() throws {
        try withController(configure: {
            $0.verticalTabsSidebarWidth = 240
            $0.secondarySidebarWidth = 170
            $0.verticalTabsCollapsed = false
            $0.secondarySidebarCollapsed = true
        }) { controller, window in
            window.layoutIfNeeded()
            let sidebar = try #require(controller.verticalTabsSidebar)
            let secondary = try #require(controller.secondarySidebar)
            let documentArea = try #require(controller.documentArea)
            let row = try #require(controller.contentRow)
            let sidebarIdentity = ObjectIdentifier(sidebar)
            let secondaryIdentity = ObjectIdentifier(secondary)

            #expect(x(of: sidebar, in: row) < x(of: documentArea, in: row))
            #expect(abs(sidebar.frame.width - 240) < 1)
            #expect(secondary.isHidden)
            #expect(secondary.preferredWidth == 0)

            Preferences.shared.update { $0.openDocumentsSidebarPosition = .right }
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()

            #expect(ObjectIdentifier(controller.verticalTabsSidebar) == sidebarIdentity)
            #expect(ObjectIdentifier(controller.secondarySidebar) == secondaryIdentity)
            #expect(sidebar.position == .right)
            #expect(secondary.position == .left)
            #expect(x(of: documentArea, in: row) < x(of: sidebar, in: row))
            #expect(abs(sidebar.frame.width - 240) < 1)
            #expect(secondary.isHidden)
            #expect(secondary.preferredWidth == 0)
            #expect(Preferences.shared.values.verticalTabsSidebarWidth == 240)
            #expect(Preferences.shared.values.secondarySidebarWidth == 170)
            #expect(Preferences.shared.values.verticalTabsCollapsed == false)
            #expect(Preferences.shared.values.secondarySidebarCollapsed == true)
        }
    }

    @Test func eachSidebarResizesAndCollapsesIndependently() throws {
        try withController { controller, window in
            window.layoutIfNeeded()
            let sidebar = try #require(controller.verticalTabsSidebar)
            let secondary = try #require(controller.secondarySidebar)

            Preferences.shared.update { $0.secondarySidebarWidth = 200 }
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(abs(secondary.frame.width - 200) < 1)
            #expect(abs(sidebar.frame.width - 220) < 1)

            // The secondary sidebar is on the right, so dragging its left edge
            // outward is a negative horizontal delta.
            secondary.dragResizeForTesting(by: -40, finished: false)
            window.layoutIfNeeded()
            #expect(abs(secondary.frame.width - 240) < 1)
            #expect(Preferences.shared.values.secondarySidebarWidth == 200,
                    "a drag is written only when the pointer is released")
            #expect(Preferences.shared.values.verticalTabsSidebarWidth == 220)

            secondary.dragResizeForTesting(by: 0, finished: true)
            #expect(Preferences.shared.values.secondarySidebarWidth == 240)
            #expect(Preferences.shared.values.verticalTabsSidebarWidth == 220)

            secondary.toggleCollapseForTesting()
            window.layoutIfNeeded()
            #expect(Preferences.shared.values.secondarySidebarCollapsed)
            #expect(!Preferences.shared.values.verticalTabsCollapsed)
            #expect(secondary.isHidden)
            #expect(secondary.preferredWidth == 0)
            #expect(abs(sidebar.frame.width - 220) < 1)

            sidebar.dragResizeForTesting(by: 30, finished: true)
            #expect(Preferences.shared.values.verticalTabsSidebarWidth == 250)
            #expect(Preferences.shared.values.secondarySidebarWidth == 240)
        }
    }

    @Test func narrowWindowsAutoCollapseBothSidebars() throws {
        try withController(configure: { $0.secondarySidebarWidth = 220 }) { controller, window in
            window.layoutIfNeeded()
            #expect(!controller.effectiveSidebarCollapsed)
            #expect(!controller.effectiveSecondarySidebarCollapsed)

            resize(controller, width: 900)
            #expect(controller.effectiveSidebarCollapsed)
            #expect(controller.effectiveSecondarySidebarCollapsed)
            let sidebar = try #require(controller.verticalTabsSidebar)
            let secondary = try #require(controller.secondarySidebar)
            #expect(sidebar.isHidden)
            #expect(secondary.isHidden)
            #expect(sidebar.preferredWidth == 0)
            #expect(secondary.preferredWidth == 0)
            #expect(controller.documentArea.frame.height > 500,
                    "the document row must fill the window height when both sidebars collapse")
            #expect(!Preferences.shared.values.verticalTabsCollapsed,
                    "automatic collapse is transient")

            resize(controller, width: 1200)
            #expect(!controller.effectiveSidebarCollapsed)
            #expect(!controller.effectiveSecondarySidebarCollapsed)
            #expect(!sidebar.isHidden)
            #expect(!secondary.isHidden)
        }
    }

    @Test func horizontalTabsHideBothSidebarsAndRestoreThemWhenVertical() throws {
        try withController { controller, window in
            window.layoutIfNeeded()
            let row = try #require(controller.contentRow)
            let sidebar = try #require(controller.verticalTabsSidebar)
            let secondary = try #require(controller.secondarySidebar)
            #expect(row.arrangedSubviews.contains(sidebar))
            #expect(row.arrangedSubviews.contains(secondary))

            Preferences.shared.update { $0.tabPlacement = .horizontal }
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(sidebar.isHidden)
            #expect(secondary.isHidden)
            #expect(!row.arrangedSubviews.contains(sidebar))
            #expect(!row.arrangedSubviews.contains(secondary))

            Preferences.shared.update { $0.tabPlacement = .verticalTrailing }
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(!sidebar.isHidden)
            #expect(!secondary.isHidden)
            #expect(row.arrangedSubviews.contains(sidebar))
            #expect(row.arrangedSubviews.contains(secondary))
        }
    }

    @Test func theDocumentStaysLegibleAndClickableWithBothSidebarsOpen() async throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.secondSidebarEnabled = true
            $0.openDocumentsSidebarPosition = .left
            $0.verticalTabsSidebarWidth = 200
            $0.secondarySidebarWidth = 180
            $0.verticalTabsCollapsed = false
            $0.secondarySidebarCollapsed = false
        }
        try await UIDriver.withDocument("# Title\n\nBody text for the dual sidebar.\n") { ui in
            ui.layout()
            let sidebar = try #require(ui.controller.verticalTabsSidebar)
            let secondary = try #require(ui.controller.secondarySidebar)
            let documentArea = try #require(ui.controller.documentArea)
            #expect(!sidebar.isHidden && !secondary.isHidden)
            #expect(documentArea.frame.width > 500)
            #expect(documentArea.frame.height > 500)
            try ui.click(onText: "Body text")
            let caret = ui.selectedSourceRange
            #expect(caret.length == 0 && caret.location >= 9 && caret.location < 30,
                    "click did not land in the paragraph: \(caret)")
            try ui.type("X")
            #expect(ui.source.contains("X"))
            #expect(ui.source.utf16.count == "# Title\n\nBody text for the dual sidebar.\n".utf16.count + 1)
        }
    }

    @Test func dualSidebarPreferencesRoundTripAndDecodeDefaults() throws {
        let defaults = try JSONDecoder().decode(
            Preferences.Values.self,
            from: Data("{}".utf8)
        )
        #expect(defaults.secondSidebarEnabled == false)
        #expect(defaults.openDocumentsSidebarPosition == .left)
        #expect(defaults.secondarySidebarCollapsed == false)
        #expect(defaults.secondarySidebarWidth == 220)

        var values = Preferences.Values()
        values.secondSidebarEnabled = true
        values.openDocumentsSidebarPosition = .right
        values.secondarySidebarCollapsed = true
        values.secondarySidebarWidth = 310
        let decoded = try JSONDecoder().decode(
            Preferences.Values.self,
            from: JSONEncoder().encode(values)
        )
        #expect(decoded.secondSidebarEnabled)
        #expect(decoded.openDocumentsSidebarPosition == .right)
        #expect(decoded.secondarySidebarCollapsed)
        #expect(decoded.secondarySidebarWidth == 310)
    }

    @Test func settingsExposeDualSidebarControlsOnlyWhenEnabled() {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }

        Preferences.shared.update { $0.secondSidebarEnabled = false }
        #expect(PreferencesForms.dualSidebarRows().count == 2)

        Preferences.shared.update { $0.secondSidebarEnabled = true }
        let rows = PreferencesForms.dualSidebarRows()
        #expect(rows.count == 3)
        #expect(rows.contains {
            if case .choice(let title, _, _, _, _) = $0 {
                return title == L10n.tr("Open documents sidebar")
            }
            return false
        })
    }

    @Test func headerSidebarTogglesOpenTheEmptyRightSidebarAndControlEachSide() throws {
        try withController(configure: {
            $0.secondSidebarEnabled = false
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 200
            $0.secondarySidebarWidth = 160
        }) { controller, window in
            window.layoutIfNeeded()
            let left = try #require(controller.toolbarLeftSidebarButton)
            let right = try #require(controller.toolbarRightSidebarButton)
            #expect(left.accessibilityLabel() == "Toggle Left Sidebar")
            #expect(right.accessibilityLabel() == "Toggle Right Sidebar")
            #expect(left.isOn)
            #expect(!right.isOn)
            #expect(controller.secondarySidebar.isHidden)

            right.performClick(nil)
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(Preferences.shared.values.secondSidebarEnabled)
            #expect(Preferences.shared.values.openDocumentsSidebarPosition == .left)
            #expect(!controller.secondarySidebar.isHidden)
            #expect(!Preferences.shared.values.secondarySidebarCollapsed)
            #expect(abs(controller.secondarySidebar.frame.width - 160) < 1)
            #expect(right.isOn)

            right.performClick(nil)
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(Preferences.shared.values.secondarySidebarCollapsed)
            #expect(!right.isOn)
            #expect(controller.secondarySidebar.isHidden)
            #expect(controller.secondarySidebar.preferredWidth == 0)

            right.performClick(nil)
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(right.isOn)
            #expect(!controller.secondarySidebar.isHidden)

            left.performClick(nil)
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(Preferences.shared.values.verticalTabsCollapsed)
            #expect(!left.isOn)
            #expect(!Preferences.shared.values.secondarySidebarCollapsed)

            left.performClick(nil)
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(!Preferences.shared.values.verticalTabsCollapsed)
            #expect(left.isOn)
        }
    }

    @Test func sideTogglesFollowThePhysicalSideWhenOpenDocumentsMoveRight() throws {
        try withController(configure: {
            $0.secondSidebarEnabled = true
            $0.openDocumentsSidebarPosition = .right
            $0.verticalTabsCollapsed = false
            $0.secondarySidebarCollapsed = true
        }) { controller, window in
            window.layoutIfNeeded()
            let left = try #require(controller.toolbarLeftSidebarButton)
            let right = try #require(controller.toolbarRightSidebarButton)
            #expect(!left.isOn, "the collapsed left secondary sidebar is not showing")
            #expect(right.isOn, "the right sidebar hosts the expanded open documents")

            left.performClick(nil)
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(!Preferences.shared.values.secondarySidebarCollapsed)
            #expect(left.isOn)
            #expect(abs(controller.secondarySidebar.frame.width - 220) < 1)

            right.performClick(nil)
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(Preferences.shared.values.verticalTabsCollapsed)
            #expect(!right.isOn)
            #expect(left.isOn, "collapsing the right sidebar leaves the left one alone")
        }
    }

    @Test func leftToggleOpensTheLeftSidebarWhileDocumentsStayOnTheRight() throws {
        try withController(configure: {
            $0.secondSidebarEnabled = false
            $0.tabPlacement = .verticalTrailing
            $0.verticalTabsCollapsed = false
        }) { controller, window in
            window.layoutIfNeeded()
            let left = try #require(controller.toolbarLeftSidebarButton)
            let right = try #require(controller.toolbarRightSidebarButton)
            let row = try #require(controller.contentRow)
            #expect(!left.isOn)
            #expect(right.isOn)
            #expect(controller.secondarySidebar.isHidden)

            left.performClick(nil)
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(Preferences.shared.values.secondSidebarEnabled)
            #expect(Preferences.shared.values.openDocumentsSidebarPosition == .right)
            #expect(!Preferences.shared.values.secondarySidebarCollapsed)
            #expect(!controller.secondarySidebar.isHidden)
            #expect(controller.secondarySidebar.position == .left)
            #expect(controller.verticalTabsSidebar.position == .right)
            #expect(x(of: controller.secondarySidebar, in: row) < x(of: controller.documentArea, in: row))
            #expect(x(of: controller.documentArea, in: row) < x(of: controller.verticalTabsSidebar, in: row))
            #expect(left.isOn)
            #expect(right.isOn)
        }
    }

    @Test func headerSidebarTogglesEnterVerticalPlacementFromHorizontal() throws {
        try withController(configure: {
            $0.secondSidebarEnabled = false
            $0.tabPlacement = .horizontal
        }) { controller, window in
            window.layoutIfNeeded()
            let left = try #require(controller.toolbarLeftSidebarButton)
            let right = try #require(controller.toolbarRightSidebarButton)
            #expect(!left.isOn)
            #expect(!right.isOn)

            right.performClick(nil)
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(Preferences.shared.values.tabPlacement == .verticalTrailing)
            #expect(!Preferences.shared.values.verticalTabsCollapsed)
            #expect(right.isOn)
            #expect(!left.isOn)

            Preferences.shared.update { $0.tabPlacement = .horizontal }
            controller.applyVerticalTabsPreference()
            left.performClick(nil)
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(Preferences.shared.values.tabPlacement == .verticalLeading)
            #expect(left.isOn)
        }
    }

    @Test func secondarySidebarHeaderHasNoDuplicateCollapseButton() throws {
        try withController { controller, window in
            window.layoutIfNeeded()
            let secondary = try #require(controller.secondarySidebar)
            #expect(!secondary.isHidden)
            #expect(secondary.headerButtonCountForTesting == 0,
                    "the header toggle in the actions bar owns collapse; the sidebar must not draw a second button")
            #expect(secondary.headerTitleForTesting == nil,
                    "the right sidebar must not draw its own title row")
            let left = try #require(controller.toolbarLeftSidebarButton)
            let right = try #require(controller.toolbarRightSidebarButton)
            #expect(left.accessibilityLabel() == "Toggle Left Sidebar")
            #expect(right.accessibilityLabel() == "Toggle Right Sidebar")
        }
    }
}
