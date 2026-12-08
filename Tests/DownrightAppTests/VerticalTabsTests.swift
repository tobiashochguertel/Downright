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

/// The native bar is derived, never configured separately: this is the rule
/// that keeps the strip and the sidebar from being on at the same time.
@Suite("Native tab bar", .serialized)
@MainActor
struct TabChromeTests {
    @Test func theStripIsOnlyForTheHorizontalPlacement() {
        #expect(TabChrome.showsNativeTabBar(placement: .horizontal, tabCount: 2))
        #expect(!TabChrome.showsNativeTabBar(placement: .horizontal, tabCount: 1))
        #expect(!TabChrome.showsNativeTabBar(placement: .verticalLeading, tabCount: 4))
        #expect(!TabChrome.showsNativeTabBar(placement: .verticalTrailing, tabCount: 4))
    }

    @Test func aCorrectStripIsNeverToggled() {
        #expect(TabChrome.step(isVisible: true, wanted: true, attempts: 0, sinceLastAttempt: .zero) == .settled)
        #expect(TabChrome.step(isVisible: false, wanted: false, attempts: 2, sinceLastAttempt: .zero) == .settled)
    }

    @Test func aWrongStripIsToggledOncePerBeat() {
        // First decision may act immediately, and only once.
        #expect(TabChrome.step(isVisible: true, wanted: false, attempts: 0, sinceLastAttempt: .zero) == .toggle)
        // A second window of the same group inside the beat waits instead of
        // toggling the strip back on.
        #expect(
            TabChrome.step(isVisible: true, wanted: false, attempts: 1, sinceLastAttempt: .milliseconds(10))
                == .wait
        )
        #expect(
            TabChrome.step(isVisible: true, wanted: false, attempts: 1, sinceLastAttempt: TabChrome.cooldown)
                == .toggle
        )
    }

    @Test func aStripThatWillNotMoveIsReportedNotFought() {
        #expect(
            TabChrome.step(
                isVisible: true,
                wanted: false,
                attempts: TabChrome.maxAttempts,
                sinceLastAttempt: .seconds(10)
            ) == .giveUp
        )
    }
}
