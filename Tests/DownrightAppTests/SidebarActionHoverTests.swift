import AppKit
import Testing

@testable import DownrightApp

/// Sidebar action buttons give immediate hover/pressed feedback and schedule
/// their help popover well before AppKit's default tooltip delay.
@Suite(.serialized)
@MainActor
struct SidebarActionHoverTests {
    @Test func actionButtonsAreHoverAwareAndUseAQuickTooltipDelay() throws {
        #expect(SidebarActionButton.tooltipDelay <= 0.25)

        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        let buttons = sidebar.actionButtonViewsForTesting
        #expect(buttons.count == 6)
        for button in buttons {
            #expect(button is SidebarActionButton)
        }
        let refresh = try #require(buttons.first as? SidebarActionButton)
        #expect(!refresh.isHoveredForTesting)
        #expect(refresh.hoverFeedbackOpacityForTesting == 0)

        refresh.setHoveredForTesting(true)
        #expect(refresh.isHoveredForTesting)
        #expect(refresh.hoverFeedbackOpacityForTesting > 0)
        refresh.setHoveredForTesting(false)
        #expect(!refresh.isHoveredForTesting)
        #expect(refresh.hoverFeedbackOpacityForTesting == 0)
    }

    @Test func changedTooltipsStayInSyncAndHoveredButtonDoesNotStale() throws {
        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        let buttons = sidebar.actionButtonViewsForTesting.compactMap { $0 as? SidebarActionButton }
        let sort = try #require(buttons.dropFirst().first)
        let documentSort = try #require(buttons.dropFirst(2).first)

        #expect(sort.toolTip == L10n.tr("Sort projects alphabetically"))
        sort.setHoveredForTesting(true)
        sidebar.toggleSortForTesting()
        #expect(sort.toolTip == L10n.tr("Sort projects by first opened"))
        #expect(sort.accessibilityLabel() == L10n.tr("Sort projects by first opened"))
        sort.setHoveredForTesting(false)

        sidebar.documentSortOrder = .title
        #expect(documentSort.toolTip == L10n.tr("Document order: %@", DocumentSortOrder.title.localizedTitle))
        #expect(documentSort.accessibilityLabel() == L10n.tr("Document order: %@", DocumentSortOrder.title.localizedTitle))
    }

    @Test func disabledOrUnhoveredButtonsHideTheirTooltip() throws {
        let button = SidebarActionButton()
        button.styleSheet = .current
        button.toolTip = "Refresh"
        button.setHoveredForTesting(true)
        button.isEnabled = false
        button.setHoveredForTesting(false)
        button.isEnabled = true
        #expect(!button.isHoveredForTesting)
        #expect(!button.tooltipPanelIsVisibleForTesting)
    }
}
