import AppKit
import Foundation
import MarkdownRender
import Testing

@testable import DownrightApp

/// Document tabs have one placement value: horizontal keeps AppKit's window
/// tab bar, the vertical placements hide it and show the sidebar instead. The
/// sidebar is a layout neighbour of the document, not part of the text view,
/// and the rail is its collapsed state.
@Suite("Document tabs", .serialized)
@MainActor
struct VerticalTabsTests {
    @Test func thePlacementDefaultsToHorizontalAndRoundTrips() throws {
        let defaults = try JSONDecoder().decode(
            Preferences.Values.self,
            from: Data("{}".utf8)
        )
        #expect(defaults.tabPlacement == .horizontal)
        #expect(defaults.verticalTabsCollapsed == false)

        var values = Preferences.Values()
        values.tabPlacement = .verticalTrailing
        values.verticalTabsCollapsed = true
        let decoded = try JSONDecoder().decode(
            Preferences.Values.self,
            from: JSONEncoder().encode(values)
        )
        #expect(decoded.tabPlacement == .verticalTrailing)
        #expect(decoded.verticalTabsCollapsed)
    }

    @Test func anOlderVerticalSidebarSettingDecodesToAPlacement() throws {
        // Written before there was one placement value.
        let rightSide = Data(#"{"verticalTabsEnabled":true,"verticalTabsPosition":"right"}"#.utf8)
        #expect(try JSONDecoder().decode(Preferences.Values.self, from: rightSide).tabPlacement == .verticalTrailing)

        let leftSide = Data(#"{"verticalTabsEnabled":true,"verticalTabsPosition":"left"}"#.utf8)
        #expect(try JSONDecoder().decode(Preferences.Values.self, from: leftSide).tabPlacement == .verticalLeading)

        let off = Data(#"{"verticalTabsEnabled":false,"verticalTabsPosition":"right"}"#.utf8)
        #expect(try JSONDecoder().decode(Preferences.Values.self, from: off).tabPlacement == .horizontal)
    }

    @Test func thePlacementWinsOverTheOldKeysAndIsTheOnlyOneSaved() throws {
        let both = Data(#"{"verticalTabsEnabled":true,"verticalTabsPosition":"right","tabPlacement":"horizontal"}"#.utf8)
        let decoded = try JSONDecoder().decode(Preferences.Values.self, from: both)
        #expect(decoded.tabPlacement == .horizontal)

        let saved = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any]
        )
        #expect(saved["tabPlacement"] as? String == "horizontal")
        #expect(saved["verticalTabsEnabled"] == nil, "the old switch is not written again")
        #expect(saved["verticalTabsPosition"] == nil, "the old side is not written again")
    }

    @Test func aVerticalPlacementAddsTheSidebarAndCollapsingMakesARail() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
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

    @Test func theHorizontalPlacementTakesNoSidebarWidth() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update { $0.tabPlacement = .horizontal }

        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.layoutIfNeeded()
        let sidebar = try #require(controller.verticalTabsSidebar)

        #expect(sidebar.isHidden)
        #expect(sidebar.frame.width < 1)
    }

    @Test func theTrailingPlacementPutsTheSidebarAfterTheDocument() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalTrailing
            $0.verticalTabsCollapsed = false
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

/// Grouping is the chrome decision: horizontal tabs are one tab group, a
/// vertical placement is one window per document. AppKit can no longer hide a
/// group's strip, so the vertical mode must not create the group.
@Suite("Tab grouping", .serialized)
@MainActor
struct TabGroupingTests {
    private func groupedPair() throws -> (first: DocumentWindowController, second: DocumentWindowController, firstWindow: NSWindow, secondWindow: NSWindow) {
        let first = DocumentWindowController()
        let second = DocumentWindowController()
        let firstWindow = try #require(first.window)
        let secondWindow = try #require(second.window)
        firstWindow.animationBehavior = .none
        secondWindow.animationBehavior = .none
        // A previous test may have left the placement vertical, which sets
        // `.disallowed` on new windows; this fixture needs a real group.
        firstWindow.tabbingMode = .preferred
        secondWindow.tabbingMode = .preferred
        firstWindow.orderBack(nil)
        secondWindow.orderBack(nil)
        firstWindow.addTabbedWindow(secondWindow, ordered: .above)
        let group = try #require(firstWindow.tabGroup, "the windows did not join a tab group")
        group.selectedWindow = firstWindow
        #expect(group.windows.count == 2)
        return (first, second, firstWindow, secondWindow)
    }

    @Test func aVerticalPlacementTakesTheWindowsOutOfTheTabGroup() throws {
        let pair = try groupedPair()
        defer {
            pair.first.close()
            pair.second.close()
        }

        TabGrouping.adopt(
            placement: .verticalLeading,
            windows: [pair.firstWindow, pair.secondWindow],
            active: pair.firstWindow
        )

        #expect(pair.firstWindow.tabGroup?.windows.count ?? 0 == 1)
        #expect(pair.secondWindow.tabGroup?.windows.count ?? 0 == 1)
        #expect(pair.firstWindow.tabGroup?.isTabBarVisible == false, "no group, no strip")
        #expect(pair.secondWindow.isVisible, "a document that leaves the group stays open")
    }

    @Test func theHorizontalPlacementPutsThemBackIntoTabs() throws {
        let pair = try groupedPair()
        defer {
            pair.first.close()
            pair.second.close()
        }
        let windows = [pair.firstWindow, pair.secondWindow]
        TabGrouping.adopt(placement: .verticalTrailing, windows: windows, active: pair.firstWindow)
        #expect(pair.firstWindow.tabGroup?.windows.count ?? 0 == 1)

        TabGrouping.adopt(placement: .horizontal, windows: windows, active: pair.firstWindow)

        #expect(pair.firstWindow.tabGroup?.windows.count == 2)
        #expect(pair.firstWindow.tabGroup?.isTabBarVisible == true)
    }

    @Test func aVerticalWindowIsCreatedWithoutTabGrouping() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }

        Preferences.shared.update { $0.tabPlacement = .verticalLeading }
        let vertical = DocumentWindowController()
        defer { vertical.close() }
        #expect(vertical.window?.tabbingMode == .disallowed, "a vertical document must not auto-tab")

        Preferences.shared.update { $0.tabPlacement = .horizontal }
        let horizontal = DocumentWindowController()
        defer { horizontal.close() }
        #expect(horizontal.window?.tabbingMode == .preferred)
    }

    @Test func revealingOneDocumentOrdersTheOthersOut() throws {
        let first = DocumentWindowController()
        let second = DocumentWindowController()
        defer {
            first.close()
            second.close()
        }
        let firstWindow = try #require(first.window)
        let secondWindow = try #require(second.window)
        firstWindow.orderBack(nil)
        secondWindow.orderBack(nil)

        TabGrouping.reveal(secondWindow, windows: [firstWindow, secondWindow])

        #expect(secondWindow.isVisible)
        #expect(!firstWindow.isVisible)
    }

    @Test func aVerticalResizeCarriesOverToTheStackedDocuments() throws {
        let first = DocumentWindowController()
        let second = DocumentWindowController()
        defer {
            first.close()
            second.close()
        }
        let firstWindow = try #require(first.window)
        let secondWindow = try #require(second.window)
        firstWindow.orderBack(nil)
        secondWindow.orderBack(nil)
        secondWindow.setFrame(NSRect(x: 100, y: 100, width: 400, height: 300), display: false)
        let target = NSRect(x: 60, y: 80, width: 900, height: 700)

        firstWindow.setFrame(target, display: false)
        TabGrouping.syncFrame(from: firstWindow, windows: [firstWindow, secondWindow])

        #expect(secondWindow.frame == target)
    }
}
