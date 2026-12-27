import AppKit
import Foundation
import MarkdownCore
import MarkdownRender
import Testing

@testable import DownrightApp

/// A restored document can be alive with its view hierarchy released. Menu
/// validation and scroll notifications still reach that controller, so they
/// must treat "released" as a valid state instead of unwrapping nil.
@Suite("Released document surfaces", .serialized)
@MainActor
struct ReleasedSurfaceCommandTests {
    private func makeReleasedController() throws -> (
        controller: DocumentWindowController,
        view: MarkdownTextView,
        scrollView: NSScrollView,
        directory: URL
    ) {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("released-surfaces-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("doc.md")
        try "# A document\n\nProse with a `code` span.\n\n| a | b |\n|---|---|\n| 1 | 2 |\n"
            .write(to: file, atomically: true, encoding: .utf8)

        let controller = DocumentWindowController()
        try controller.open(file, mode: .live)
        _ = controller.window
        #expect(controller.hasLoadedInterface)
        let view = try #require(controller.primaryContainer?.textView)
        let scrollView = try #require(view.enclosingScrollView)
        controller.releaseInterfaceForInactivity()
        #expect(!controller.hasLoadedInterface, "the fixture must actually release the interface")
        return (controller, view, scrollView, directory)
    }

    @Test func validatingMenuItemsAfterReleaseDoesNotTrap() throws {
        let (controller, _, _, directory) = try makeReleasedController()
        defer {
            controller.close()
            try? FileManager.default.removeItem(at: directory)
        }

        // Preferences is app-level and stays valid; the rest need a text
        // surface and must simply validate as disabled.
        for command in [Command.preferences, .sourceMode, .zoomLevel1, .loadRemoteImages, .find] {
            let item = MainMenu.commandItem(command)
            _ = controller.validateMenuItem(item)
        }
        #expect(!controller.commandContext.hasDocument,
                "a released interface reports no document surface to commands")
    }

    /// The Downright menu (and Cmd+, which lives in it) crashed when a document
    /// interface had been released. Twice, because the shortcut can be
    /// repeated while the first Settings window is opening.
    @Test func everyDownrightMenuItemValidatesTwiceAfterRelease() throws {
        let (controller, _, _, directory) = try makeReleasedController()
        defer {
            controller.close()
            try? FileManager.default.removeItem(at: directory)
        }
        let appMenu = try #require(MainMenu.build().items.first?.submenu)

        for _ in 0..<2 {
            for item in appMenu.items where !item.isSeparatorItem {
                _ = controller.validateMenuItem(item)
            }
        }
        #expect(appMenu.items.contains {
            MainMenu.command(for: $0) == .preferences
        }, "the Settings item must be part of the validated menu")
    }

    @Test func scrollChromeAfterReleaseDoesNotTrap() throws {
        let (controller, _, _, directory) = try makeReleasedController()
        defer {
            controller.close()
            try? FileManager.default.removeItem(at: directory)
        }

        controller.updateBreadcrumbAndGutter()
        controller.refreshBreadcrumb()
    }

    /// The coalesced scroll callback arrives from the text view after the
    /// inactive document released its interface. It must be dropped instead
    /// of unwrapping the nil primaryContainer from noteVisibleChangeMarks().
    @Test func scrollCallbackAfterReleaseDoesNotTrap() throws {
        let (controller, view, _, directory) = try makeReleasedController()
        defer {
            controller.close()
            try? FileManager.default.removeItem(at: directory)
        }

        controller.markdownTextViewDidScroll(view)
        #expect(!controller.hasLoadedInterface)
        #expect(!controller.commandContext.hasDocument)
    }

    /// A bounds change queued before release must not deliver the scroll
    /// callback after the detached text view lost its window.
    @Test func queuedScrollNotificationAfterReleaseIsDropped() async throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("released-surfaces-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("doc.md")
        try "# A document\n\nParagraph.\n".write(to: file, atomically: true, encoding: .utf8)
        let controller = DocumentWindowController()
        defer {
            controller.close()
            try? FileManager.default.removeItem(at: directory)
        }
        try controller.open(file, mode: .live)
        _ = controller.window
        let view = try #require(controller.primaryContainer?.textView)
        let scrollView = try #require(view.enclosingScrollView)

        NotificationCenter.default.post(
            name: NSView.boundsDidChangeNotification, object: scrollView.contentView
        )
        controller.releaseInterfaceForInactivity()
        #expect(!controller.hasLoadedInterface)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(!controller.hasLoadedInterface)
    }

    /// dismissChangeSummary() is reached from the change notice's animation
    /// completion; after releaseInterfaceForInactivity() the root view is nil
    /// and dismissing must be a no-op.
    @Test func dismissingChangeSummaryAfterReleaseDoesNotTrap() throws {
        let (controller, _, _, directory) = try makeReleasedController()
        defer {
            controller.close()
            try? FileManager.default.removeItem(at: directory)
        }

        controller.dismissChangeSummary()
        #expect(!controller.hasLoadedInterface)
        #expect(controller.changeSummaryBar == nil)
    }

    @Test func releasingWithVisibleChangeSummaryLeavesNoPendingNotice() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("released-surfaces-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("doc.md")
        try "# A document\n\nParagraph.\n".write(to: file, atomically: true, encoding: .utf8)
        let controller = DocumentWindowController()
        defer {
            controller.close()
            try? FileManager.default.removeItem(at: directory)
        }
        try controller.open(file, mode: .live)
        _ = controller.window
        controller.showChangeSummary("Updated on disk")
        #expect(controller.changeSummaryBar != nil)

        controller.releaseInterfaceForInactivity()
        #expect(!controller.hasLoadedInterface)
        #expect(controller.changeSummaryBar == nil)
        controller.dismissChangeSummary()
    }

    /// Enabling path resolution warms the current document on a background
    /// queue. If the surface is released before that warm completion runs, the
    /// completion used to force-unwrap the released primary container.
    @Test func pathWarmCompletionAfterReleaseIsDropped() async throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("released-path-warm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("doc.md")
        try "See `generated.md` for details.\n".write(
            to: file, atomically: true, encoding: .utf8
        )
        try "ready\n".write(
            to: directory.appendingPathComponent("generated.md"), atomically: true, encoding: .utf8
        )
        let original = Preferences.shared.values.resolvePathTokens
        Preferences.shared.update { $0.resolvePathTokens = false }
        defer {
            Preferences.shared.update { $0.resolvePathTokens = original }
            try? FileManager.default.removeItem(at: directory)
        }
        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(file, mode: .live)
        _ = controller.window
        #expect(controller.hasLoadedInterface)
        let token = PathToken(rawPath: "generated.md")
        #expect(controller.pathResolver?.cachedResolution(for: token) == nil)

        // Schedule the background warm and release the interface in the same
        // run-loop turn, before the main-queue completion can run.
        Preferences.shared.update { $0.resolvePathTokens = true }
        controller.releaseInterfaceForInactivity()
        #expect(!controller.hasLoadedInterface)

        let deadline = Date().addingTimeInterval(3)
        while controller.pathResolver?.cachedResolution(for: token) == nil,
              Date() < deadline {
            await Task.yield()
        }
        #expect(controller.pathResolver?.cachedResolution(for: token)?.exists == true)
        for _ in 0..<5 {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        #expect(!controller.hasLoadedInterface)

        try controller.materializeIfNeeded()
        #expect(controller.hasLoadedInterface)
    }

    /// `DocumentPathResolution` delivers a surface update only to the interface
    /// generation that requested the warm.
    @Test func pathResolutionDropsUpdateAfterSurfaceUnbind() async throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("released-path-binding-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try "ready\n".write(
            to: directory.appendingPathComponent("ready.md"), atomically: true, encoding: .utf8
        )
        let resolution = DocumentPathResolution(enabled: true)
        resolution.attachDocument(at: directory.appendingPathComponent("document.md"))
        var updates = 0
        resolution.bindSurface { _ in updates += 1 }
        let token = PathToken(rawPath: "ready.md")
        resolution.warm([token])
        resolution.unbindSurface()

        let deadline = Date().addingTimeInterval(3)
        while resolution.cachedResolution(for: token) == nil, Date() < deadline {
            await Task.yield()
        }
        for _ in 0..<5 {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        #expect(updates == 0)

        resolution.bindSurface { _ in updates += 1 }
        resolution.warm([PathToken(rawPath: "ready.md")])
        #expect(updates == 1, "a rebuilt surface receives updates again")
    }

    /// The released text view used to stay registered on the shared storage
    /// and deliver selection callbacks into the controller's nil status bar.
    @Test func releasingInterfaceDetachesTextSurfaceFromSharedStorage() throws {
        let (controller, view, _, directory) = try makeReleasedController()
        defer {
            controller.close()
            try? FileManager.default.removeItem(at: directory)
        }

        #expect(view.isDetachedFromInterface)
        #expect(view.markdownDelegate == nil)
        #expect(!controller.markdownTextViewShouldHandleSelectionChange(view))
        // A stale callback that reaches the controller anyway is a no-op.
        controller.markdownTextViewDidChangeSelection(view)
        controller.markdownTextViewDidScroll(view)
        #expect(!controller.hasLoadedInterface)
    }

    /// An agent writing the file while the document is inactive replaces the
    /// shared storage. That used to trigger selection synchronisation in the
    /// released layout manager and crash at statusBarView.
    @Test func externalWriteWhileReleasedAdoptsWithoutSelectionCrash() throws {
        let (controller, view, _, directory) = try makeReleasedController()
        defer {
            controller.close()
            try? FileManager.default.removeItem(at: directory)
        }

        let previous = controller.markdownDocument.text
        let incoming = "# A document\n\nChanged on disk while the document was inactive.\n"
        controller.markdownDocument.applyExternalText(
            incoming,
            hunks: TextDiff.hunks(old: previous, new: incoming)
        )
        #expect(controller.markdownDocument.text == incoming)
        #expect(!controller.hasLoadedInterface)
        #expect(view.isDetachedFromInterface)

        try controller.materializeIfNeeded()
        #expect(controller.hasLoadedInterface)
        #expect(controller.markdownDocument.text == incoming)
        #expect(controller.primaryContainer.textView.string.contains("inactive"))
    }
}
