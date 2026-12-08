import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// The tab-group half of the sidebar fix, on real windows: activating a member
/// selects it, and the switch never asks the WindowServer for focus. The
/// clicked-from window used to re-key itself afterwards, which reselected the
/// previous tab.
@Suite("Tab group activation", .serialized)
@MainActor
struct TabGroupActivationTests {
    @Test func activatingATabGroupMemberSelectsIt() throws {
        let previousDocuments = OpenDocumentsModel.openDocuments
        defer { OpenDocumentsModel.openDocuments = previousDocuments }

        let first = DocumentWindowController()
        let second = DocumentWindowController()
        defer {
            first.close()
            second.close()
        }
        let firstWindow = try #require(first.window)
        let secondWindow = try #require(second.window)
        // Offscreen fixtures: ordered back, no window animation in a host
        // process without NSApplication.run().
        firstWindow.animationBehavior = .none
        secondWindow.animationBehavior = .none
        firstWindow.orderBack(nil)
        secondWindow.orderBack(nil)
        firstWindow.addTabbedWindow(secondWindow, ordered: .above)
        let group = try #require(firstWindow.tabGroup, "the windows did not join a tab group")
        group.selectedWindow = firstWindow

        OpenDocumentsModel.openDocuments = { [first, second] }
        OpenDocumentsModel.shared.refresh()
        #expect(OpenDocumentsModel.shared.items.count == 2)

        OpenDocumentsModel.shared.activate(ObjectIdentifier(secondWindow))

        #expect(firstWindow.tabGroup?.selectedWindow === secondWindow)
        #expect(!NSApp.isActive, "a tab switch must not take system focus")
    }
}
