import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// Collapsed sidebar presentation is a strategy: the default hides the
/// sidebar completely, the legacy icon rail remains selectable, and future
/// strategies only need to implement the same contract.
@Suite("Sidebar collapse strategy", .serialized)
@MainActor
struct SidebarCollapseStrategyTests {
    private func withController(
        configure: (inout Preferences.Values) -> Void = { _ in },
        _ body: (DocumentWindowController, NSWindow) throws -> Void
    ) throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 220
            $0.secondSidebarEnabled = false
            $0.secondarySidebarCollapsed = false
            $0.secondarySidebarWidth = 200
            configure(&$0)
        }
        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.layoutIfNeeded()
        try body(controller, window)
    }

    @Test func hiddenStrategyIsTheDefaultAndRemovesDocumentsAndChrome() throws {
        try withController { controller, window in
            let sidebar = try #require(controller.verticalTabsSidebar)
            #expect(controller.sidebarCollapseStrategy.id == "hidden")
            #expect(sidebar.collapseStrategyIDForTesting == "hidden")

            Preferences.shared.update { $0.verticalTabsCollapsed = true }
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(sidebar.isHidden)
            #expect(sidebar.preferredWidth == 0)
            #expect(abs(sidebar.frame.width) < 1)
            #expect(!sidebar.documentListIsVisibleForTesting)
            #expect(sidebar.actionStripIsHiddenForTesting)
            #expect(!sidebar.widgetsAreVisibleForTesting)

            Preferences.shared.update { $0.verticalTabsCollapsed = false }
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(!sidebar.isHidden)
            #expect(sidebar.documentListIsVisibleForTesting)
            #expect(abs(sidebar.frame.width - 220) < 1)
        }
    }

    @Test func iconRailStrategyRemainsSelectableAndHonoursItsContract() throws {
        try withController { controller, window in
            let sidebar = try #require(controller.verticalTabsSidebar)
            controller.sidebarCollapseStrategy = SidebarCollapseStrategies.iconRail
            #expect(sidebar.collapseStrategyIDForTesting == "icon-rail")

            Preferences.shared.update { $0.verticalTabsCollapsed = true }
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(!sidebar.isHidden)
            #expect(sidebar.preferredWidth == VerticalTabsSidebarView.railWidth)
            #expect(abs(sidebar.frame.width - VerticalTabsSidebarView.railWidth) < 1)
            #expect(sidebar.documentListIsVisibleForTesting)
            #expect(sidebar.actionStripIsHiddenForTesting)

            // Switching strategy while collapsed re-applies its presentation.
            controller.sidebarCollapseStrategy = SidebarCollapseStrategies.hidden
            window.layoutIfNeeded()
            #expect(sidebar.isHidden)
            #expect(sidebar.preferredWidth == 0)
            #expect(!sidebar.documentListIsVisibleForTesting)
        }
    }

    @Test func secondarySidebarFollowsTheSameCollapseStrategy() throws {
        try withController(configure: { $0.secondSidebarEnabled = true }) { controller, window in
            let secondary = try #require(controller.secondarySidebar)
            #expect(!secondary.isHidden)

            Preferences.shared.update { $0.secondarySidebarCollapsed = true }
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(secondary.isHidden)
            #expect(secondary.preferredWidth == 0)

            controller.sidebarCollapseStrategy = SidebarCollapseStrategies.iconRail
            Preferences.shared.update { $0.secondarySidebarCollapsed = false }
            controller.applyVerticalTabsPreference()
            Preferences.shared.update { $0.secondarySidebarCollapsed = true }
            controller.applyVerticalTabsPreference()
            window.layoutIfNeeded()
            #expect(!secondary.isHidden)
            #expect(secondary.preferredWidth == SecondarySidebarView.railWidth)
            #expect(abs(secondary.frame.width - SecondarySidebarView.railWidth) < 1)
        }
    }

    @Test func strategyContractDescribesBothImplementations() {
        let hidden = SidebarCollapseStrategies.hidden
        let rail = SidebarCollapseStrategies.iconRail
        #expect(hidden.id == "hidden" && rail.id == "icon-rail")
        #expect(hidden.collapsedWidth == 0 && hidden.hidesSidebarWhenCollapsed)
        #expect(!hidden.showsDocuments && !hidden.showsWidgets && !hidden.showsSeparator)
        #expect(rail.collapsedWidth == VerticalTabsSidebarView.railWidth)
        #expect(!rail.hidesSidebarWhenCollapsed && rail.showsDocuments && rail.showsWidgets)
        #expect(rail.showsSeparator && !rail.showsProjectGrouping && !rail.showsActionStrip)
    }
}
