import AppKit
import Testing
@testable import DownrightApp

// The Settings window, which is mostly constructed rather than laid out by
// hand: both bugs these tests pin down were timing accidents of construction —
// a tab that read a title before the pane had one, and a form that hung off the
// bottom of an unflipped clip view.

@Suite(.serialized)
@MainActor
struct SettingsPaneTests {
    @Test
    func everyPaneNamesItselfBeforeItsViewLoads() {
        for pane in SettingsPane.allCases {
            let controller = PreferencesWindowController.controller(for: pane)
            // The tab item is built from a controller whose view has not loaded,
            // and it copies the title once.  A pane that names itself in
            // `loadView()` is therefore unnamed at exactly the moment that
            // matters, and the label falls back to the class description.
            #expect(!controller.isViewLoaded, "\(pane) loaded its view during construction")
            #expect(controller.title == pane.title)
            #expect(NSTabViewItem(viewController: controller).label == pane.title)
        }
    }

    @Test
    func settingsTabsAreLabelledWithPaneNames() {
        let controller = PreferencesWindowController()
        defer { controller.close() }

        #expect(controller.tabLabelsForTesting == SettingsPane.allCases.map(\.title))
        // The failure mode was a raw class description in the toolbar.
        #expect(!controller.tabLabelsForTesting.contains { $0.contains("DownrightApp.") })
    }

    /// A short pane — the General pane is six controls — must start under the
    /// title bar, not at the foot of a 620pt window.
    @Test
    func aShortPaneSitsAtTheTopOfItsScrollView() throws {
        let pane = PreferencesPane(pane: .general, rows: {
            [.section("On open"), .toggle("Restore windows", help: nil, get: { false }, set: { _ in })]
        })
        let scroll = try #require(pane.view as? NSScrollView)
        scroll.frame = NSRect(x: 0, y: 0, width: 760, height: 620)
        scroll.layoutSubtreeIfNeeded()

        let form = try #require(scroll.documentView as? NSStackView)
        let firstRow = try #require(form.arrangedSubviews.first)
        #expect(form.isFlipped, "the document stack must use top-left coordinates")
        // The form is its own height, smaller than the window when the pane is
        // short: filling the clip made the pane look scrollable when it was not.
        #expect(form.frame.height < scroll.contentView.bounds.height)
        #expect(form.frame.minY == 0)
        #expect(scroll.contentView.bounds.origin.y == 0)
        #expect(firstRow.frame.minY <= 24, "the first row must stay at the top of a short pane")
    }

    /// Filtering rebuilds the stack under a live clip view, so the pane has to
    /// come back to the top of the *new* list rather than keep the offset of
    /// the one the user was reading.
    @Test
    func filteringReturnsThePaneToItsFirstRow() throws {
        let rows: [PreferenceRow] = (0..<40).map { index in
            .toggle("Setting \(index)", help: nil, get: { false }, set: { _ in })
        }
        let pane = PreferencesPane(pane: .editor, rows: { rows })
        let scroll = try #require(pane.view as? NSScrollView)
        scroll.frame = NSRect(x: 0, y: 0, width: 760, height: 200)
        scroll.layoutSubtreeIfNeeded()

        let form = try #require(scroll.documentView)
        #expect(form.frame.height > scroll.contentView.bounds.height, "the list must overflow")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 120))
        scroll.reflectScrolledClipView(scroll.contentView)
        #expect(scroll.contentView.bounds.origin.y > 0)

        pane.searchQuery = "Setting 3"
        scroll.layoutSubtreeIfNeeded()
        #expect(scroll.contentView.bounds.origin.y == 0)
        #expect(form.frame.minY == 0)
    }
}

/// The Settings window keeps the size the reader gave it.
///
/// Switching pane used to set the window to exactly 760 × a per-pane height, so
/// a resized window snapped back on every tab change and could never be wider
/// than 760 points.
@Suite(.serialized)
@MainActor
struct SettingsWindowSizeTests {
    /// The panes and the frame autosave name persist in UserDefaults, so a test
    /// starts from a known pane and restores what it found.
    private func withController(_ body: (PreferencesWindowController) -> Void) {
        let previousPane = UserDefaults.standard.integer(forKey: "settings.selectedPane")
        let controller = PreferencesWindowController()
        controller.select(.general)
        body(controller)
        controller.close()
        UserDefaults.standard.set(previousPane, forKey: "settings.selectedPane")
    }

    private func contentHeight(_ controller: PreferencesWindowController) -> CGFloat {
        controller.window?.contentLayoutRect.height ?? 0
    }

    @Test func switchingPaneKeepsTheSizeTheReaderChose() {
        withController { controller in
            guard let window = controller.window else {
                Issue.record("no window")
                return
            }
            // Roomier than every pane floor (keys needs 680 pt of content).
            window.setFrame(NSRect(x: 120, y: 140, width: 940, height: 820), display: false)
            let before = window.frame

            for pane in SettingsPane.allCases {
                controller.select(pane)
                #expect(window.frame == before, "\(pane) changed the window from \(before)")
            }
        }
    }

    @Test func aPaneThatNeedsRoomGrowsTheWindowAndKeepsTheTopEdge() {
        withController { controller in
            guard let window = controller.window else {
                Issue.record("no window")
                return
            }
            window.setContentSize(NSSize(width: 800, height: 380))
            let top = window.frame.maxY
            let width = window.frame.width

            controller.select(.keys)

            #expect(window.frame.width == width, "growing for a pane must not change the width")
            #expect(contentHeight(controller) >= PreferencesWindowController.requiredContentHeight(for: .keys) - 1)
            #expect(abs(window.frame.maxY - top) < 1, "the window should grow downwards, not jump")
        }
    }

    @Test func aRoomyWindowIsNeverShrunkToAPanesFloor() {
        withController { controller in
            guard let window = controller.window else {
                Issue.record("no window")
                return
            }
            window.setContentSize(NSSize(width: 900, height: 900))

            controller.select(.updates)

            #expect(contentHeight(controller) >= 899, "a roomy window must not be shrunk to a pane's floor")
        }
    }

    @Test func theWindowRemembersItsFrameByName() {
        let controller = PreferencesWindowController()
        defer { controller.close() }
        #expect(controller.window?.frameAutosaveName == "DownrightSettingsWindow")
    }
}

/// The pane's scroller appears only when the pane is taller than the window.
///
/// The document view was pinned to `>= clip height`, which made "content fits"
/// and "content exactly fills the window" the same scrollable state; a legacy
/// scroller style then drew a full-height grey bar down the right edge for
/// every pane, whether or not there was anything to scroll.
@Suite(.serialized)
@MainActor
struct SettingsScrollbarTests {
    private func scrollView(in pane: SettingsPane) -> NSScrollView? {
        let controller = PreferencesWindowController.controller(for: pane)
        _ = controller.view
        controller.view.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for sub in view.subviews {
                if let found = find(sub) { return found }
            }
            return nil
        }
        return find(controller.view)
    }

    @Test func theScrollerHidesWhenThereIsNothingToScroll() throws {
        for pane in SettingsPane.allCases {
            let scroll = try #require(scrollView(in: pane), "\(pane) has no scroll view")
            #expect(scroll.autohidesScrollers, "\(pane) scroller would stay on screen")
        }
    }

    @Test func aPaneInATallWindowHasNothingToScroll() throws {
        // Appearance is the shortest pane; its content fits in a roomy window.
        let controller = PreferencesWindowController()
        defer { controller.close() }
        guard let window = controller.window else {
            Issue.record("no window")
            return
        }
        window.setContentSize(NSSize(width: 900, height: 900))
        controller.select(.appearance)

        let paneView = try #require(controller.selectedPaneViewForTesting)
        paneView.layoutSubtreeIfNeeded()
        let scroll = try #require(paneView as? NSScrollView)
        let document = try #require(scroll.documentView)

        #expect(
            document.frame.height < scroll.contentView.bounds.height,
            "document \(document.frame.height) should be shorter than the clip \(scroll.contentView.bounds.height)"
        )
    }

    @Test func aPaneInAShortWindowStillScrolls() throws {
        let controller = PreferencesWindowController()
        defer { controller.close() }
        guard let window = controller.window else {
            Issue.record("no window")
            return
        }
        window.setContentSize(NSSize(width: 760, height: 300))
        controller.select(.appearance)

        let paneView = try #require(controller.selectedPaneViewForTesting)
        paneView.layoutSubtreeIfNeeded()
        let scroll = try #require(paneView as? NSScrollView)
        let document = try #require(scroll.documentView)

        #expect(document.frame.height > scroll.contentView.bounds.height, "a short window must still scroll")
    }
}
