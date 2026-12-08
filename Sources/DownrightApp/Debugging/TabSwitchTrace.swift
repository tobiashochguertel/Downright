//
//  TabSwitchTrace.swift
//
//  Click → key for a document switch, on both tab surfaces:
//
//    vertical   the sidebar row records the click itself;
//    horizontal AppKit's own bar owns the click, so a local monitor records it.
//               It never consumes the event and only arms while the native
//               strip is visible, which the vertical sidebar hides.
//
//  The measured span is the click until the target window is key. The draw
//  that follows is not forced: forcing it would change the thing being
//  measured. `[document] open` covers the first display of a new document.
//

import AppKit
import Foundation

@MainActor
enum TabSwitchTrace {
    enum Source: String {
        case vertical, horizontal
    }

    struct Click {
        var source: Source
        var window: ObjectIdentifier?
        var groupSize: Int
        var at: ContinuousClock.Instant
    }

    /// A click older than this belongs to something else (a menu, a drag).
    static var staleAfter: Duration = .seconds(2)

    private(set) static var pending: Click?
    private static var monitor: Any?

    /// While the feature is off, the horizontal bar is AppKit's; a local
    /// monitor is the only place that sees the click. Installed once.
    static func installClickMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { event in
            MainActor.assumeIsolated { noteHorizontalClick(event) }
            return event
        }
    }

    static func noteVerticalClick(window: NSWindow?) {
        note(.vertical, window: window, groupSize: window?.tabGroup?.windows.count ?? 0)
    }

    /// Ignored unless the native tab strip is the surface being clicked.
    static func noteHorizontalClick(_ event: NSEvent) {
        guard let window = event.window,
              let group = window.tabGroup,
              group.isTabBarVisible
        else { return }
        note(.horizontal, window: window, groupSize: group.windows.count)
    }

    /// Internal so a test can record either source without a real event.
    static func note(_ source: Source, window: NSWindow?, groupSize: Int) {
        pending = Click(
            source: source,
            window: window.map(ObjectIdentifier.init),
            groupSize: groupSize,
            at: .now
        )
        AppLog.write(
            .debug,
            "tabs",
            "click source=\(source.rawValue) group=\(groupSize)"
        )
    }

    /// The window that came forward. Reports the click that started it.
    static func becameKey(_ window: NSWindow) {
        guard let click = pending else { return }
        pending = nil
        guard click.at.duration(to: .now) < staleAfter else { return }
        let groupSize = max(click.groupSize, window.tabGroup?.windows.count ?? 0)
        let same = click.window == ObjectIdentifier(window)
        AppLog.timing(
            "tabs",
            "switched source=\(click.source.rawValue) group=\(groupSize) same=\(same)",
            click.at.duration(to: .now)
        )
    }

    /// Drops a click that turned out not to be a switch (a drag, a menu).
    static func reset() {
        pending = nil
    }
}
