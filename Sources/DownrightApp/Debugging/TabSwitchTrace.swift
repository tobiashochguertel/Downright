//
//  TabSwitchTrace.swift
//
//  Click → visible for a document switch. Every surface records its click at
//  the row that was clicked, and the activation that follows finishes the
//  measurement, so both the sidebar and the horizontal bar report one number.
//
//  The span ends when the document is installed in the window, which is the
//  moment the reader sees it. Drawing happens in the same run-loop turn.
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
        var document: ObjectIdentifier
        var at: ContinuousClock.Instant
    }

    /// A click older than this belongs to something else (a drag, a menu).
    static var staleAfter: Duration = .seconds(2)

    private(set) static var pending: Click?

    static func noteVerticalClick(document: ObjectIdentifier) {
        note(.vertical, document: document)
    }

    static func noteHorizontalClick(document: ObjectIdentifier) {
        note(.horizontal, document: document)
    }

    /// Internal so a test can record either surface without a real row.
    static func note(_ source: Source, document: ObjectIdentifier) {
        pending = Click(source: source, document: document, at: .now)
        AppLog.write(.debug, "tabs", "click source=\(source.rawValue)")
    }

    /// The document that became visible. Reports the click that asked for it.
    static func finish(activated: ObjectIdentifier) {
        guard let click = pending else { return }
        pending = nil
        guard click.at.duration(to: .now) < staleAfter else { return }
        PerformanceTrace.measure(
            "tabs",
            "switched source=\(click.source.rawValue) same=\(click.document == activated)",
            duration: click.at.duration(to: .now),
            metadata: ["source": click.source.rawValue, "same": click.document == activated ? "true" : "false"]
        )
    }

    /// Drops a click that turned out not to be a switch (a drag, a menu).
    static func reset() {
        pending = nil
    }
}
