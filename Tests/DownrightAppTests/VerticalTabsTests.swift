import AppKit
import Foundation
import MarkdownRender
import Testing

@testable import DownrightApp

/// Vertical tabs are opt-in chrome: the sidebar is a layout neighbour of the
/// document, not part of the text view, and the rail is the collapsed state.
@Suite("Vertical tabs", .serialized)
@MainActor
struct VerticalTabsTests {
    @Test func thePreferencesDefaultOffAndRoundTrip() throws {
        let defaults = try JSONDecoder().decode(
            Preferences.Values.self,
            from: Data("{}".utf8)
        )
        #expect(defaults.verticalTabsEnabled == false)
        #expect(defaults.verticalTabsPosition == .left)
        #expect(defaults.verticalTabsCollapsed == false)

        var values = Preferences.Values()
        values.verticalTabsEnabled = true
        values.verticalTabsPosition = .right
        values.verticalTabsCollapsed = true
        let decoded = try JSONDecoder().decode(
            Preferences.Values.self,
            from: JSONEncoder().encode(values)
        )
        #expect(decoded.verticalTabsEnabled)
        #expect(decoded.verticalTabsPosition == .right)
        #expect(decoded.verticalTabsCollapsed)
    }

    @Test func enablingAddsTheSidebarAndCollapsingMakesARail() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.verticalTabsEnabled = true
            $0.verticalTabsCollapsed = false
            $0.verticalTabsPosition = .left
        }

        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.layoutIfNeeded()
        let sidebar = try #require(controller.verticalTabsSidebar)

        #expect(!sidebar.isHidden)
        #expect(abs(sidebar.frame.width - 220) < 1)

        Preferences.shared.update { $0.verticalTabsCollapsed = true }
        window.layoutIfNeeded()
        #expect(abs(sidebar.frame.width - sidebar.preferredWidth) < 1)
        #expect(sidebar.preferredWidth == 46)
    }

    @Test func theDisabledSidebarTakesNoWidth() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.verticalTabsEnabled = false
            $0.verticalTabsPosition = .left
        }

        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.layoutIfNeeded()
        let sidebar = try #require(controller.verticalTabsSidebar)

        #expect(sidebar.isHidden)
        #expect(sidebar.frame.width < 1)
    }

    @Test func theRightSidePutsTheSidebarAfterTheDocument() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.verticalTabsEnabled = true
            $0.verticalTabsCollapsed = false
            $0.verticalTabsPosition = .right
        }

        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.layoutIfNeeded()

        #expect(controller.contentRow.arrangedSubviews.first === controller.documentArea)
        #expect(controller.contentRow.arrangedSubviews.last === controller.verticalTabsSidebar)
    }

    @Test func theSidebarListsOneRowPerOpenDocument() {
        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        let items = [
            OpenDocumentsModel.Item(
                id: ObjectIdentifier(NSObject()), title: "One.md", subtitle: "docs",
                url: nil, isActive: true, window: nil
            ),
            OpenDocumentsModel.Item(
                id: ObjectIdentifier(NSObject()), title: "Two.md", subtitle: "",
                url: nil, isActive: false, window: nil
            ),
        ]

        sidebar.update(items: items)

        #expect(sidebar.rowCountForTesting == 2)
        #expect(sidebar.preferredWidth == 220)
        sidebar.isCollapsed = true
        #expect(sidebar.preferredWidth == 46)
    }
}
