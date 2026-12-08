import AppKit

/// How many windows a document set uses, derived from the one placement value.
///
/// AppKit's tab strip cannot be hidden any more: `NSWindow.toggleTabBar(_:)` is
/// a no-op on macOS 26 and later (checked on 27.2 — active app, any sender,
/// `tabGroup.isTabBarVisible` true before and after). Hiding the strip is
/// therefore not a matter of asking for it; it is a matter of not creating the
/// tab group that draws it.
///
///   horizontal  one tab group; AppKit draws its strip above the editor
///   vertical*   one window per document, stacked on one frame; the sidebar is
///               the switcher
@MainActor
enum TabGrouping {
    static func adopt(placement: TabPlacement, windows: [NSWindow], active: NSWindow?) {
        switch placement {
        case .horizontal:
            merge(windows: windows, into: active ?? windows.first)
        case .verticalLeading, .verticalTrailing:
            dissolve(windows: windows, keeping: active)
        }
    }

    /// Each group keeps the tab that was showing; the others become windows of
    /// their own, on the frame they already shared.
    static func dissolve(windows: [NSWindow], keeping active: NSWindow?) {
        var handled: Set<ObjectIdentifier> = []
        for window in windows {
            guard let group = window.tabGroup, group.windows.count > 1 else { continue }
            guard handled.insert(ObjectIdentifier(group)).inserted else { continue }
            let survivor = group.selectedWindow ?? active ?? window
            let others = group.windows.filter { $0 !== survivor }
            for other in others { group.removeWindow(other) }
            AppLog.write(
                .debug,
                "tabs",
                "group dissolve tabs=\(others.count + 1) windows=\(windows.count)"
            )
        }
    }

    /// Every document window joins the front one, which is what "horizontal
    /// tabs" means: one window with a strip. Groups that already include the
    /// host are left alone, so the distinct groups of a restored session keep
    /// their shape.
    static func merge(windows: [NSWindow], into host: NSWindow?) {
        guard let host else { return }
        var added = 0
        for window in windows where window !== host {
            if host.tabGroup?.windows.contains(where: { $0 === window }) == true { continue }
            host.addTabbedWindow(window, ordered: .above)
            added += 1
        }
        if added > 0 {
            AppLog.write(.debug, "tabs", "group merge added=\(added) windows=\(windows.count)")
        }
    }

    /// A vertical placement is one visible window. The rest of the stack stays
    /// open — same frame, same state — but ordered out, so Mission Control, the
    /// Window menu and Cmd-` see one window, exactly as with tabs.
    static func reveal(_ window: NSWindow?, windows: [NSWindow]) {
        guard let window else { return }
        for other in windows where other !== window {
            // A full-screen window cannot be ordered out; leave that one case
            // alone rather than dropping out of full screen behind the reader.
            guard !other.styleMask.contains(.fullScreen), other.isVisible else { continue }
            other.orderOut(nil)
        }
    }

    /// Separate windows have separate frames; a resize in front carries over so
    /// a switch never reveals a differently sized document.
    static func syncFrame(from window: NSWindow, windows: [NSWindow]) {
        for other in windows where other !== window && other.frame != window.frame {
            other.setFrame(window.frame, display: false)
        }
    }
}
