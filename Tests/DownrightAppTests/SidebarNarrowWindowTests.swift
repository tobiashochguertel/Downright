import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// A narrow window collapses the sidebar to its rail instead of refusing to
/// shrink.
///
/// The old floor was 780 pt whenever the vertical tabs were on, so a split
/// screen or a small display simply could not be used. The collapse is
/// transient: the reader's own "collapsed" setting is never written, and
/// widening the window restores whatever they chose.
@Suite(.serialized)
@MainActor
struct SidebarNarrowWindowTests {
    private func withDocument(
        collapsedPreference: Bool,
        _ body: (DocumentWindowController) throws -> Void
    ) rethrows {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = collapsedPreference
        }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("sidebar-narrow-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("doc.md")
        try? "# A document\n\nProse that wraps at whatever measure the window allows.\n"
            .write(to: file, atomically: true, encoding: .utf8)

        let controller = DocumentWindowController()
        defer { controller.close() }
        try? controller.open(file, mode: .read)
        try body(controller)
    }

    private func resize(_ controller: DocumentWindowController, width: CGFloat) {
        controller.window?.setContentSize(NSSize(width: width, height: 700))
        controller.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: controller.window))
    }

    @Test func theWindowMayBeNarrowerThanTheExpandedSidebar() {
        withDocument(collapsedPreference: false) { controller in
            let minimum = controller.window?.minSize.width ?? .greatestFiniteMagnitude
            #expect(minimum <= 560, "the tab placement must not raise the window floor to 780")
        }
    }

    @Test func aNarrowWindowCollapsesTheSidebar() {
        withDocument(collapsedPreference: false) { controller in
            resize(controller, width: 700)
            #expect(controller.effectiveSidebarCollapsed)
        }
    }

    @Test func wideningExpandsItAgain() {
        withDocument(collapsedPreference: false) { controller in
            resize(controller, width: 700)
            #expect(controller.effectiveSidebarCollapsed)

            resize(controller, width: 900)
            #expect(!controller.effectiveSidebarCollapsed)
        }
    }

    @Test func theAutomaticCollapseIsNotWrittenToPreferences() {
        withDocument(collapsedPreference: false) { controller in
            resize(controller, width: 700)
            #expect(controller.effectiveSidebarCollapsed)
            #expect(
                !Preferences.shared.values.verticalTabsCollapsed,
                "the reader's setting must survive the window being narrow"
            )
        }
    }

    @Test func aReaderWhoCollapsedItKeepsItCollapsed() {
        withDocument(collapsedPreference: true) { controller in
            resize(controller, width: 1200)
            #expect(controller.effectiveSidebarCollapsed, "an explicit collapse is not overridden by width")
        }
    }

    @Test func theThresholdsHaveHysteresis() {
        withDocument(collapsedPreference: false) { controller in
            resize(controller, width: 700)
            #expect(controller.effectiveSidebarCollapsed)

            // Above the collapse threshold but below the expand one: it stays
            // collapsed, so a window parked at the edge cannot flicker.
            resize(controller, width: 780)
            #expect(controller.effectiveSidebarCollapsed)

            resize(controller, width: 810)
            #expect(!controller.effectiveSidebarCollapsed)
        }
    }

    @Test func aWideChosenSidebarStillYieldsToANarrowWindowAndReturns() {
        withDocument(collapsedPreference: false) { controller in
            Preferences.shared.update { $0.verticalTabsSidebarWidth = 360 }
            controller.window?.layoutIfNeeded()
            let sidebar = controller.verticalTabsSidebar
            #expect(abs((sidebar?.frame.width ?? 0) - 360) < 1)

            resize(controller, width: 700)
            #expect(controller.effectiveSidebarCollapsed)
            controller.window?.layoutIfNeeded()
            #expect(sidebar?.isHidden == true)
            #expect(sidebar?.preferredWidth == 0)
            #expect(abs((sidebar?.frame.width ?? 0)) < 1)

            resize(controller, width: 900)
            #expect(!controller.effectiveSidebarCollapsed)
            controller.window?.layoutIfNeeded()
            #expect(sidebar?.isHidden == false)
            #expect(abs((sidebar?.frame.width ?? 0) - 360) < 1,
                    "widening restores the chosen width, not the default")
        }
    }
}
