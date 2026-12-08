import AppKit

/// The native tab strip belongs to the horizontal placement. AppKit offers a
/// toggle, not a setter, and that toggle acts on the whole tab group. Reading
/// `isTabBarVisible` per window and toggling per window therefore loses: four
/// windows of one group each toggle from their own reading, and an even number
/// of toggles leaves the strip visible while the sidebar is showing.
///
/// The decision is made once per group from the one placement value, one
/// attempt per beat, and the result is re-read until it settles.
@MainActor
enum TabChrome {
    /// One decision per group per beat. Repeated calls inside a beat wait, so
    /// two surfaces cannot toggle the same strip from stale readings.
    static let cooldown: Duration = .milliseconds(120)

    /// A strip that will not move is reported instead of being fought forever.
    static let maxAttempts = 4

    enum Step: Equatable {
        case settled
        case toggle
        case wait
        case giveUp
    }

    /// Pure decision, so the rule is testable without windows.
    static func showsNativeTabBar(placement: TabPlacement, tabCount: Int) -> Bool {
        placement == .horizontal && tabCount > 1
    }

    /// What to do about the current state. `attempts` counts the toggles this
    /// group has already received for the same wanted state.
    static func step(
        isVisible: Bool,
        wanted: Bool,
        attempts: Int,
        sinceLastAttempt: Duration
    ) -> Step {
        if isVisible == wanted { return .settled }
        if attempts >= maxAttempts { return .giveUp }
        if attempts > 0, sinceLastAttempt < cooldown { return .wait }
        return .toggle
    }

    private struct Attempt {
        var wanted: Bool
        var count: Int
        var at: ContinuousClock.Instant
    }

    private static var attempts: [ObjectIdentifier: Attempt] = [:]

    static func reconcile(window: NSWindow?) {
        guard let window, let group = window.tabGroup else { return }
        let identity = ObjectIdentifier(group)
        let wanted = showsNativeTabBar(
            placement: Preferences.shared.values.tabPlacement,
            tabCount: group.windows.count
        )
        var attempt = attempts[identity] ?? Attempt(wanted: wanted, count: 0, at: .now)
        if attempt.wanted != wanted {
            attempt = Attempt(wanted: wanted, count: 0, at: .now)
        }
        let sinceLast = attempt.count == 0 ? Duration.zero : attempt.at.duration(to: .now)

        switch step(
            isVisible: group.isTabBarVisible,
            wanted: wanted,
            attempts: attempt.count,
            sinceLastAttempt: sinceLast
        ) {
        case .settled:
            attempts[identity] = nil
        case .toggle:
            attempts[identity] = Attempt(wanted: wanted, count: attempt.count + 1, at: .now)
            AppLog.write(
                .debug,
                "tabs",
                "native bar toggle show=\(wanted) wasVisible=\(group.isTabBarVisible)"
                    + " tabs=\(group.windows.count) attempt=\(attempt.count + 1)"
            )
            // The strip belongs to the group; drive it from the tab the reader
            // is looking at so AppKit applies the change to what is on screen.
            (group.selectedWindow ?? window).toggleTabBar(nil)
            retry(window)
        case .wait:
            retry(window)
        case .giveUp:
            attempts[identity] = nil
            AppLog.write(
                .info,
                "tabs",
                "native bar stuck visible=\(group.isTabBarVisible) wanted=\(wanted)"
                    + " tabs=\(group.windows.count) attempts=\(attempt.count)"
            )
        }
    }

    /// The toggle has no completion handler; look again after it has settled.
    private static func retry(_ window: NSWindow) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) {
            MainActor.assumeIsolated { reconcile(window: window) }
        }
    }
}
