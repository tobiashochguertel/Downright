import AppKit
import Foundation
import MarkdownCore
import Testing

@testable import DownrightApp

/// SIGKILL cannot run a save hook, so session, reading state and unsaved text
/// are written on timers while the app is running instead of at termination.
@Suite("Crash-safe persistence", .serialized)
@MainActor
struct CrashSafePersistenceTests {
    private func root(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("downright-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeDocument(
        in root: URL,
        recovery: RecoveryStore,
        states: DocumentStateStore
    ) -> MarkdownDocument {
        let support = root.appendingPathComponent("support", isDirectory: true)
        return MarkdownDocument(
            parseWorker: MarkdownParseWorker(),
            snapshotStore: SnapshotStore(
                historyDirectory: support.appendingPathComponent("history", isDirectory: true)
            ),
            documentStateStore: states,
            recoveryStore: recovery
        )
    }

    @Test func aDirtyEditIsJournaledWithoutClosingAndClearedOnClose() async throws {
        let root = try root("journal")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("note.md")
        try Data("# Original\n".utf8).write(to: url)
        let support = root.appendingPathComponent("support", isDirectory: true)
        let states = DocumentStateStore(supportDirectory: support)
        let recovery = RecoveryStore(directory: support.appendingPathComponent("recovery", isDirectory: true))
        let document = makeDocument(in: root, recovery: recovery, states: states)
        try document.open(url)
        defer { document.close() }

        #expect(document.replace(
            NSRange(location: 2, length: 0),
            with: "Unsaved ",
            actionName: "Typing"
        ))
        #expect(document.isDirty)

        let journaled = await waitForAppKitState("the dirty buffer is journaled") {
            recovery.hasRecord(for: url)
        }
        #expect(journaled)
        let record = try #require(recovery.load(for: url))
        #expect(record.text == document.text)
        #expect(record.text == "# Unsaved Original\n")
        #expect(try String(contentsOf: url, encoding: .utf8) == "# Original\n",
                "the journal never changes the source file")

        document.close()
        #expect(!recovery.hasRecord(for: url), "an explicit close clears its journal")
    }

    @Test func aRecoveredJournalReopensAsDirtyTextWithoutChangingDisk() async throws {
        let root = try root("restore")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("note.md")
        try Data("# Original\n".utf8).write(to: url)
        let support = root.appendingPathComponent("support", isDirectory: true)
        let states = DocumentStateStore(supportDirectory: support)
        let recovery = RecoveryStore(directory: support.appendingPathComponent("recovery", isDirectory: true))
        #expect(recovery.save("# Recovered unsaved\n", for: url))

        let document = makeDocument(in: root, recovery: recovery, states: states)
        try document.open(url)
        defer { document.close() }

        #expect(document.recoveredUnsavedChanges)
        #expect(document.isDirty)
        #expect(document.text == "# Recovered unsaved\n")
        #expect(document.presentationState.phase == .edited)
        #expect(try String(contentsOf: url, encoding: .utf8) == "# Original\n",
                "opening recovery must not overwrite the source")

        try document.save()
        #expect(!document.isDirty)
        #expect(try String(contentsOf: url, encoding: .utf8) == "# Recovered unsaved\n")
        #expect(!recovery.hasRecord(for: url), "a successful save retires the journal")
    }

    @Test func matchingJournalIsDiscardedAndDiscardClearsDirtyJournal() async throws {
        let root = try root("discard")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("note.md")
        try Data("# Original\n".utf8).write(to: url)
        let support = root.appendingPathComponent("support", isDirectory: true)
        let states = DocumentStateStore(supportDirectory: support)
        let recovery = RecoveryStore(directory: support.appendingPathComponent("recovery", isDirectory: true))

        #expect(recovery.save("# Original\n", for: url))
        let cleanDocument = makeDocument(in: root, recovery: recovery, states: states)
        try cleanDocument.open(url)
        #expect(!cleanDocument.recoveredUnsavedChanges)
        #expect(!cleanDocument.isDirty)
        #expect(!recovery.hasRecord(for: url))
        cleanDocument.close()

        let document = makeDocument(in: root, recovery: recovery, states: states)
        try document.open(url)
        defer { document.close() }
        #expect(document.replace(
            NSRange(location: 2, length: 0),
            with: "temporary ",
            actionName: "Typing"
        ))
        let journaled = await waitForAppKitState("the edit is journaled") {
            recovery.hasRecord(for: url)
        }
        #expect(journaled)
        document.discardUnsavedChanges()
        #expect(!document.isDirty)
        #expect(document.text == "# Original\n")
        #expect(!recovery.hasRecord(for: url))
    }

    @Test func readingStateIsPersistedWithoutClose() async throws {
        let root = try root("state")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("note.md")
        try Data("# Original\n\nBody.\n".utf8).write(to: url)
        let support = root.appendingPathComponent("support", isDirectory: true)
        let states = DocumentStateStore(supportDirectory: support)
        let recovery = RecoveryStore(directory: support.appendingPathComponent("recovery", isDirectory: true))
        let document = makeDocument(in: root, recovery: recovery, states: states)
        try document.open(url)
        defer { document.close() }

        document.state.selectionLocation = 4
        document.state.selectionLength = 3
        document.state.zoomLevel = .headings
        document.state.foldedHeadings = ["original"]
        document.state.splitViewEnabled = true
        document.stateDidChange()

        let persisted = await waitForAppKitState("reading state reaches disk") {
            // A fresh store each poll avoids returning its own in-memory cache.
            let state = DocumentStateStore(supportDirectory: support).state(for: url)
            // Structural zoom is intentionally transient on reopen; selection,
            // folds and split state are the restorable reading state.
            return state.selectionLocation == 4
                && state.selectionLength == 3
                && state.foldedHeadings.contains("original")
                && state.splitViewEnabled
        }
        #expect(persisted)
    }

    @Test func controllerPersistsFoldChangesLive() async throws {
        let root = try root("controller-state")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("note.md")
        try Data("# Heading\n\nBody.\n".utf8).write(to: url)
        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(url, mode: .live)

        controller.setSharedZoom(.headings)
        controller.setSharedFolds(["heading"])
        controller.notePresentationStateChanged()

        let persisted = await waitForAppKitState("controller presentation state reaches disk") {
            let state = DocumentStateStore(supportDirectory: AppPaths.supportDirectory).state(for: url)
            return state.foldedHeadings.contains("heading")
        }
        #expect(persisted)
    }

    @Test func controllerReportsARecoveredBuffer() throws {
        let root = try root("report")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("note.md")
        try Data("# Original\n".utf8).write(to: url)
        #expect(RecoveryStore.shared.save("# Recovered\n", for: url))
        defer { RecoveryStore.shared.remove(for: url) }

        let controller = DocumentWindowController()
        defer { controller.close() }
        var reported: URL?
        controller.onRecoveredChanges = { reported = $0 }
        try controller.open(url, mode: .live)

        #expect(controller.markdownDocument.recoveredUnsavedChanges)
        #expect(reported?.lastPathComponent == "note.md")
        #expect(try String(contentsOf: url, encoding: .utf8) == "# Original\n")
    }

    @Test func appWarnsWhenOpeningARecoveredBuffer() throws {
        let session = AppPaths.sessionFile
        let saved = try? Data(contentsOf: session)
        defer {
            if let saved {
                try? saved.write(to: session, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: session)
            }
        }
        let root = try root("app-report")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("note.md")
        try Data("# Original\n".utf8).write(to: url)
        #expect(RecoveryStore.shared.save("# Recovered\n", for: url))
        defer { RecoveryStore.shared.remove(for: url) }

        let app = AppDelegate()
        let controller = try #require(app.open(url, mode: .live))
        defer { controller.workspace?.window?.orderOut(nil) }

        #expect(app.warningsRaisedForTesting == 1)
        #expect(app.lastWarningForTesting?.title == L10n.tr("Recovered unsaved changes"))
        #expect(app.lastWarningForTesting?.message.contains("note.md") == true)
    }

    @Test func movingAWorkspacePersistsItsSessionFrameWithoutQuitting() async throws {
        let session = AppPaths.sessionFile
        let saved = try? Data(contentsOf: session)
        defer {
            if let saved {
                try? saved.write(to: session, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: session)
            }
        }

        let app = AppDelegate()
        let workspace = app.newWorkspace()
        defer { workspace.window?.orderOut(nil) }
        let window = try #require(workspace.window)
        let moved = NSRect(x: 140, y: 170, width: 880, height: 610)
        window.setFrame(moved, display: false)

        let persisted = await waitForAppKitState("session frame reaches disk") {
            guard let data = try? Data(contentsOf: session),
                  let list = try? JSONDecoder().decode([SessionWorkspace].self, from: data)
            else { return false }
            return list.first?.frame == NSStringFromRect(window.frame)
        }
        #expect(persisted)
    }
}
