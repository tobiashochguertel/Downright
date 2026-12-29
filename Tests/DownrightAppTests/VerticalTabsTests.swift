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

    @Test func aVerticalPlacementAddsTheSidebarAndCollapsingHidesIt() throws {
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
        #expect(abs(sidebar.frame.width - VerticalTabsSidebarView.clampedWidth(
            Preferences.shared.values.verticalTabsSidebarWidth
        )) < 1)

        Preferences.shared.update { $0.verticalTabsCollapsed = true }
        window.layoutIfNeeded()
        #expect(sidebar.isHidden)
        #expect(sidebar.preferredWidth == 0)
        #expect(abs(sidebar.frame.width) < 1)
    }

    @Test func theExpandedSidebarWidthRoundTripsAndStaysInBounds() throws {
        let defaults = try JSONDecoder().decode(Preferences.Values.self, from: Data("{}".utf8))
        #expect(defaults.verticalTabsSidebarWidth == 220)

        var values = Preferences.Values()
        values.verticalTabsSidebarWidth = 300
        let decoded = try JSONDecoder().decode(
            Preferences.Values.self, from: JSONEncoder().encode(values)
        )
        #expect(decoded.verticalTabsSidebarWidth == 300)

        #expect(VerticalTabsSidebarView.clampedWidth(10) == VerticalTabsSidebarView.minimumExpandedWidth)
        #expect(VerticalTabsSidebarView.clampedWidth(10_000) == VerticalTabsSidebarView.maximumExpandedWidth)
    }

    @Test func draggingTheSidebarEdgeResizesAndPersistsOnRelease() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 220
        }

        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.layoutIfNeeded()
        let sidebar = try #require(controller.verticalTabsSidebar)

        sidebar.dragResizeForTesting(by: 60, finished: false)
        window.layoutIfNeeded()
        #expect(abs(sidebar.frame.width - 280) < 1)
        #expect(Preferences.shared.values.verticalTabsSidebarWidth == 220,
                "a drag is written only when the pointer is released")

        sidebar.dragResizeForTesting(by: 0, finished: true)
        #expect(abs(Preferences.shared.values.verticalTabsSidebarWidth - 280) < 1)

        sidebar.dragResizeForTesting(by: 10_000)
        #expect(abs(sidebar.expandedWidth - VerticalTabsSidebarView.maximumExpandedWidth) < 1)
        sidebar.dragResizeForTesting(by: -10_000)
        #expect(abs(sidebar.expandedWidth - VerticalTabsSidebarView.minimumExpandedWidth) < 1)
    }

    @Test func aResizedSidebarKeepsItsWidthAcrossCollapseAndExpand() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 300
        }

        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.layoutIfNeeded()
        let sidebar = try #require(controller.verticalTabsSidebar)
        #expect(abs(sidebar.frame.width - 300) < 1)

        Preferences.shared.update { $0.verticalTabsCollapsed = true }
        window.layoutIfNeeded()
        #expect(sidebar.isHidden)
        #expect(abs(sidebar.frame.width) < 1)

        Preferences.shared.update { $0.verticalTabsCollapsed = false }
        window.layoutIfNeeded()
        #expect(!sidebar.isHidden)
        #expect(abs(sidebar.frame.width - 300) < 1, "expanding returns to the chosen width, not 220")
    }

    @Test func projectGroupingSettingsRoundTripAndReachTheSidebar() throws {
        let defaults = try JSONDecoder().decode(Preferences.Values.self, from: Data("{}".utf8))
        #expect(defaults.groupVerticalTabsByProject == false)
        #expect(defaults.verticalSidebarProjectSort == .openedFirst)
        #expect(defaults.verticalSidebarRefreshOnFocus == false)
        #expect(defaults.verticalSidebarRefreshAfterTimer == false)
        #expect(defaults.verticalSidebarRefreshIntervalSeconds == 30)
        #expect(defaults.verticalSidebarRefreshButtonPosition == .top)
        #expect(defaults.verticalSidebarRefreshVisualFeedback == true)
        #expect(defaults.verticalSidebarRefreshSound == false)

        var values = Preferences.Values()
        values.groupVerticalTabsByProject = true
        values.verticalSidebarProjectSort = .alphabetical
        values.verticalSidebarRefreshOnFocus = true
        values.verticalSidebarRefreshAfterTimer = true
        values.verticalSidebarRefreshIntervalSeconds = 7
        values.verticalSidebarRefreshButtonPosition = .bottom
        values.verticalSidebarRefreshVisualFeedback = false
        values.verticalSidebarRefreshSound = true
        let decoded = try JSONDecoder().decode(
            Preferences.Values.self, from: JSONEncoder().encode(values)
        )
        #expect(decoded.groupVerticalTabsByProject)
        #expect(decoded.verticalSidebarProjectSort == .alphabetical)
        #expect(decoded.verticalSidebarRefreshOnFocus)
        #expect(decoded.verticalSidebarRefreshAfterTimer)
        #expect(decoded.verticalSidebarRefreshIntervalSeconds == 7)
        #expect(decoded.verticalSidebarRefreshButtonPosition == .bottom)
        #expect(decoded.verticalSidebarRefreshVisualFeedback == false)
        #expect(decoded.verticalSidebarRefreshSound == true)

        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.groupVerticalTabsByProject = true
            $0.verticalSidebarProjectSort = .alphabetical
            $0.verticalSidebarRefreshAfterTimer = true
            $0.verticalSidebarRefreshIntervalSeconds = 7
            $0.verticalSidebarRefreshButtonPosition = .bottom
        }
        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.layoutIfNeeded()
        let sidebar = try #require(controller.verticalTabsSidebar)
        #expect(sidebar.groupsByProject)
        #expect(sidebar.projectSortOrder == .alphabetical)
        #expect(sidebar.actionPosition == .bottom)
        #expect(controller.projectRefreshTimerForTesting?.timeInterval == 7)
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
        // Tokens must outlive the items: an unretained NSObject's address can
        // be reused, which makes two items share one identity.
        let tokenOne = NSObject()
        let tokenTwo = NSObject()
        let items = [
            OpenDocumentsModel.Item(
                id: ObjectIdentifier(tokenOne), title: "One.md", subtitle: "docs",
                url: nil, isActive: true
            ),
            OpenDocumentsModel.Item(
                id: ObjectIdentifier(tokenTwo), title: "Two.md", subtitle: "",
                url: nil, isActive: false
            ),
        ]

        sidebar.update(items: items)

        #expect(sidebar.rowCountForTesting == 2)
        #expect(sidebar.preferredWidth == 220)
        sidebar.isCollapsed = true
        #expect(sidebar.preferredWidth == 0)
        sidebar.collapseStrategy = SidebarCollapseStrategies.iconRail
        #expect(sidebar.preferredWidth == 46)
    }

    @Test func refreshingRowsReusesViewsWhenActiveOrOrderChanges() {
        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        let tokenOne = NSObject()
        let tokenTwo = NSObject()
        let idOne = ObjectIdentifier(tokenOne)
        let idTwo = ObjectIdentifier(tokenTwo)
        let first = OpenDocumentsModel.Item(
            id: idOne, title: "One.md", subtitle: "docs", url: nil, isActive: true
        )
        let second = OpenDocumentsModel.Item(
            id: idTwo, title: "Two.md", subtitle: "docs", url: nil, isActive: false
        )
        sidebar.update(items: [first, second])
        let rowOne = sidebar.rowViewForTesting(idOne)
        let rowTwo = sidebar.rowViewForTesting(idTwo)
        #expect(rowOne != nil && rowTwo != nil)

        sidebar.update(items: [
            OpenDocumentsModel.Item(
                id: idTwo, title: "Two.md", subtitle: "docs", url: nil, isActive: true
            ),
            OpenDocumentsModel.Item(
                id: idOne, title: "One.md", subtitle: "docs", url: nil, isActive: false
            ),
        ])

        #expect(sidebar.rowViewForTesting(idOne) === rowOne)
        #expect(sidebar.rowViewForTesting(idTwo) === rowTwo)
        #expect(sidebar.rowOrderForTesting == [idTwo, idOne])
        #expect(sidebar.rowCountForTesting == 2)
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        view.subviews.flatMap { child -> [NSTextField] in
            if let field = child as? NSTextField { return [field] }
            return textFields(in: child)
        }
    }

    private func buttons(in view: NSView) -> [NSButton] {
        view.subviews.flatMap { child -> [NSButton] in
            if let button = child as? NSButton { return [button] }
            return buttons(in: child)
        }
    }

    @Test func changingTheStyleSheetRecoloursExistingRowsWithoutRebuilding() throws {
        let lightTheme = try #require(ThemeStore.shared.themes.first { $0.name == "Paper Light" })
        let darkTheme = try #require(ThemeStore.shared.themes.first { $0.name == "Warm Dark" })
        let light = StyleSheet(
            theme: lightTheme, appearance: try #require(NSAppearance(named: .aqua))
        )
        let dark = StyleSheet(
            theme: darkTheme, appearance: try #require(NSAppearance(named: .darkAqua))
        )
        let sidebar = VerticalTabsSidebarView(styleSheet: light)
        let token = NSObject()
        let id = ObjectIdentifier(token)
        sidebar.update(items: [
            OpenDocumentsModel.Item(
                id: id, title: "README.md", subtitle: "docs", url: nil, isActive: true
            ),
        ])
        let row = try #require(sidebar.rowViewForTesting(id))

        sidebar.styleSheet = dark

        #expect(sidebar.rowViewForTesting(id) === row, "a theme change must not rebuild rows")
        let title = try #require(textFields(in: row).first { $0.stringValue == "README.md" })
        let subtitle = try #require(textFields(in: row).first { $0.stringValue == "docs" })
        let close = try #require(buttons(in: row).first)
        #expect(title.textColor?.isEqual(dark.text) == true)
        #expect(subtitle.textColor?.isEqual(dark.textFaint) == true)
        #expect(close.contentTintColor?.isEqual(dark.textSecondary) == true)
    }
}
