//
//  WindowTrace.swift
//
//  Window lifecycle instrumentation: request → appear. The number that matters
//  is how long a reader waits between asking for a document and the window
//  being usable, so the request is recorded where the document is opened and
//  the measurement is taken the first time the window shows or becomes key.
//

import AppKit
import Foundation

@MainActor
enum WindowTrace {
    private static var pending: [ObjectIdentifier: ContinuousClock.Instant] = [:]

    /// Recorded before the file is read, so the number includes parse and the
    /// first render, not just AppKit ordering the window.
    static func openRequested(_ window: NSWindow?) {
        guard let window else { return }
        pending[ObjectIdentifier(window)] = .now
        AppLog.write(.debug, "document", "open requested window=\(window.windowNumber)")
    }

    /// First visible or key moment for a window with an outstanding request.
    /// Later key changes are not open measurements and stay unreported.
    static func shown(_ window: NSWindow) {
        guard let start = pending.removeValue(forKey: ObjectIdentifier(window)) else { return }
        AppLog.timing(
            "document",
            "window usable window=\(window.windowNumber)",
            start.duration(to: .now)
        )
    }

    static func closed(_ window: NSWindow?) {
        guard let window else { return }
        pending.removeValue(forKey: ObjectIdentifier(window))
        AppLog.write(.debug, "document", "window closed window=\(window.windowNumber)")
    }

    static func cancel(_ window: NSWindow?) {
        guard let window else { return }
        pending.removeValue(forKey: ObjectIdentifier(window))
    }

    /// Test seam: how many open requests are still outstanding.
    static var pendingCountForTesting: Int { pending.count }
}
