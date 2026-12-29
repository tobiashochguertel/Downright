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
    /// The window is kept weakly: an object address can be reused after a
    /// window is deallocated, and a stale entry must not answer for the new one.
    private struct Pending {
        weak var window: NSWindow?
        var at: ContinuousClock.Instant
    }

    private static var pending: [ObjectIdentifier: Pending] = [:]

    /// Recorded before the file is read, so the number includes parse and the
    /// first render, not just AppKit ordering the window.
    static func openRequested(_ window: NSWindow?) {
        guard let window else { return }
        pending[ObjectIdentifier(window)] = Pending(window: window, at: .now)
        AppLog.write(.debug, "document", "open requested window=\(window.windowNumber)")
    }

    /// First visible or key moment for a window with an outstanding request.
    /// Later key changes are not open measurements and stay unreported.
    static func shown(_ window: NSWindow) {
        let key = ObjectIdentifier(window)
        guard let entry = pending[key], entry.window === window else {
            pending[key] = nil
            return
        }
        pending[key] = nil
        PerformanceTrace.measure(
            "document",
            "window usable window=\(window.windowNumber)",
            duration: entry.at.duration(to: .now),
            metadata: ["window": "\(window.windowNumber)"]
        )
    }

    static func closed(_ window: NSWindow?) {
        guard let window else { return }
        pending[ObjectIdentifier(window)] = nil
        AppLog.write(.debug, "document", "window closed window=\(window.windowNumber)")
    }

    static func cancel(_ window: NSWindow?) {
        guard let window else { return }
        pending[ObjectIdentifier(window)] = nil
    }

    /// Test seam: how many open requests are still outstanding.
    static var pendingCountForTesting: Int {
        pending.values.filter { $0.window != nil }.count
    }
}
