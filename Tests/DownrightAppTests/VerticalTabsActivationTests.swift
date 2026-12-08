import AppKit
import Foundation
import NativeUITestSupport
import Testing

@testable import DownrightApp

/// A click on a sidebar row must hand the whole window switch to the service.
/// The regression this guards: the sidebar used to re-key the window it lives
/// in after activating the target, which reselects the clicked-from tab in a
/// native tab group and pulls the old window back in front otherwise, so the
/// click looked like it did nothing.
@Suite("Vertical tab activation", .serialized)
@MainActor
struct VerticalTabsActivationTests {
    @Test func clickingARowPresentsThatDocumentAndNothingElse() throws {
        let previousPreferences = Preferences.shared.values
        let previousDocuments = OpenDocumentsModel.openDocuments
        let previousService = DocumentActivationService.shared
        defer {
            OpenDocumentsModel.openDocuments = previousDocuments
            DocumentActivationService.shared = previousService
            Preferences.shared.update { $0 = previousPreferences }
            OpenDocumentsModel.shared.refresh()
        }

        Preferences.shared.update {
            $0.verticalTabsEnabled = true
            $0.verticalTabsCollapsed = false
            $0.verticalTabsPosition = .left
        }

        let clicked = DocumentWindowController()
        let target = DocumentWindowController()
        defer {
            clicked.close()
            target.close()
        }
        let clickedWindow = try #require(clicked.window)
        let targetWindow = try #require(target.window)
        // Ordered back, not front: the fixture stays out of the focus chain
        // while still counting as visible for the open-document projection.
        clickedWindow.orderBack(nil)
        targetWindow.orderBack(nil)

        OpenDocumentsModel.openDocuments = { [clicked, target] }
        let model = OpenDocumentsModel.shared
        model.refresh()
        #expect(model.items.count == 2)

        var presented: [NSWindow] = []
        DocumentActivationService.shared = DocumentActivationService(
            present: { presented.append($0) }
        )

        clickedWindow.layoutIfNeeded()
        let sidebar = try #require(clicked.verticalTabsSidebar)
        sidebar.layoutSubtreeIfNeeded()
        #expect(sidebar.rowCountForTesting == 2)
        let point = try #require(sidebar.rowClickPointForTesting(ObjectIdentifier(targetWindow)))

        try WindowInput(clickedWindow).click(at: point)

        #expect(presented.count == 1, "One click must present exactly one window")
        #expect(presented.first === targetWindow)
        #expect(presented.first !== clickedWindow)
    }
}
