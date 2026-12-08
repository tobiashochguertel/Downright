import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// Both tab surfaces must end in one implementation: the sidebar asks the
/// service to activate a row, AppKit's native bar arrives as a focus change,
/// and both refresh the projection the same way. Only the sidebar presents.
@Suite("Document activation service", .serialized)
@MainActor
struct DocumentActivationServiceTests {
    final class Spy {
        var presented: [NSWindow] = []
        var refreshes = 0
    }

    private func withIsolatedService(
        _ controllers: [DocumentWindowController],
        present: ((NSWindow) -> Void)? = nil,
        refresh: (() -> Void)? = nil,
        _ body: (DocumentActivationService, Spy) throws -> Void
    ) throws {
        let previousDocuments = OpenDocumentsModel.openDocuments
        let previousService = DocumentActivationService.shared
        defer {
            OpenDocumentsModel.openDocuments = previousDocuments
            DocumentActivationService.shared = previousService
            OpenDocumentsModel.shared.refresh()
        }
        OpenDocumentsModel.openDocuments = { controllers }
        OpenDocumentsModel.shared.refresh()

        let spy = Spy()
        let service = DocumentActivationService(
            present: { window in
                spy.presented.append(window)
                present?(window)
            },
            refresh: refresh ?? { spy.refreshes += 1 }
        )
        DocumentActivationService.shared = service
        try body(service, spy)
    }

    @Test func bothTabSurfacesRefreshThroughTheSameService() throws {
        let clicked = DocumentWindowController()
        let target = DocumentWindowController()
        defer {
            clicked.close()
            target.close()
        }
        let clickedWindow = try #require(clicked.window)
        let targetWindow = try #require(target.window)
        clickedWindow.orderBack(nil)
        targetWindow.orderBack(nil)

        try withIsolatedService([clicked, target]) { service, spy in
            // Vertical sidebar: the app asks for the switch.
            service.activate(ObjectIdentifier(targetWindow), origin: .sidebar)
            #expect(spy.presented.count == 1)
            #expect(spy.presented.first === targetWindow)
            #expect(spy.refreshes == 1)

            // Native bar: AppKit switched already, the service only observes.
            service.focusChanged(targetWindow, becameKey: true)
            #expect(spy.presented.count == 1, "observing a switch must not present again")
            #expect(spy.refreshes == 2, "both surfaces refresh the projection")
        }
    }

    @Test func aRowThatIsNoLongerOpenIsIgnored() throws {
        try withIsolatedService([]) { service, spy in
            service.activate(ObjectIdentifier(NSObject()), origin: .sidebar)

            #expect(spy.presented.isEmpty)
            #expect(spy.refreshes == 0)
        }
    }

    @Test func anAlreadyOpenDocumentIsPresentedByWindow() throws {
        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.orderBack(nil)

        try withIsolatedService([controller]) { service, spy in
            service.activate(window: window, origin: .existingDocument)

            #expect(spy.presented.count == 1)
            #expect(spy.presented.first === window)
            #expect(spy.refreshes == 1)
        }
    }

    @Test func aVerticalActivationLeavesOnlyTheTargetVisible() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update { $0.tabPlacement = .verticalLeading }

        let first = DocumentWindowController()
        let second = DocumentWindowController()
        defer {
            first.close()
            second.close()
        }
        let firstWindow = try #require(first.window)
        let secondWindow = try #require(second.window)
        firstWindow.orderBack(nil)
        secondWindow.orderBack(nil)

        try withIsolatedService([first, second], refresh: { OpenDocumentsModel.shared.refresh() }) { service, _ in
            service.activate(ObjectIdentifier(secondWindow), origin: .sidebar)

            #expect(secondWindow.isVisible)
            #expect(!firstWindow.isVisible, "the document being left is ordered out, not closed")
            #expect(OpenDocumentsModel.shared.items.count == 2, "it is still an open document")
        }
    }

    @Test func aVerticalActivationUsesTheWindowTheReaderMoved() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update { $0.tabPlacement = .verticalLeading }

        let clicked = DocumentWindowController()
        let target = DocumentWindowController()
        defer {
            clicked.close()
            target.close()
        }
        let clickedWindow = try #require(clicked.window)
        let targetWindow = try #require(target.window)
        clickedWindow.orderBack(nil)
        targetWindow.orderBack(nil)
        let moved = NSRect(x: 240, y: 180, width: 900, height: 690)
        clickedWindow.setFrame(moved, display: false)

        try withIsolatedService(
            [clicked, target],
            present: { $0.orderFront(nil) },
            refresh: { OpenDocumentsModel.shared.refresh() }
        ) { service, _ in
            service.activate(ObjectIdentifier(targetWindow), from: clickedWindow, origin: .sidebar)

            #expect(abs(targetWindow.frame.minX - moved.minX) < 1, "the moved window's position is reused")
            #expect(abs(targetWindow.frame.minY - moved.minY) < 1)
            #expect(abs(targetWindow.frame.width - moved.width) < 1)
            #expect(abs(targetWindow.frame.height - moved.height) < 1)
            #expect(targetWindow.isVisible)
        }
    }

    @Test func cyclingMovesThroughTheOrderedOutDocuments() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update { $0.tabPlacement = .verticalLeading }

        let first = DocumentWindowController()
        let second = DocumentWindowController()
        defer {
            first.close()
            second.close()
        }
        let firstWindow = try #require(first.window)
        let secondWindow = try #require(second.window)
        firstWindow.orderBack(nil)
        secondWindow.orderBack(nil)

        try withIsolatedService(
            [first, second],
            present: { $0.orderFront(nil) },
            refresh: { OpenDocumentsModel.shared.refresh() }
        ) { service, _ in
            service.activate(ObjectIdentifier(firstWindow), origin: .sidebar)
            service.activateNextDocument()

            #expect(secondWindow.isVisible)
            #expect(!firstWindow.isVisible)
        }
    }

    @Test func closingGoesThroughTheWindow() throws {
        let controller = DocumentWindowController()
        let window = try #require(controller.window)
        window.orderBack(nil)

        try withIsolatedService([controller]) { service, _ in
            service.close(ObjectIdentifier(window))

            #expect(!window.isVisible, "the window's own close path owns the switch")
        }
    }
}
