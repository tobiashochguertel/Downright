import AppKit
import Foundation
import Testing
import drdownright

@testable import DownrightApp

@Suite("Named session commands", .serialized)
@MainActor
struct NamedSessionTests {
    private func backingUpSession<T>(_ body: () throws -> T) rethrows -> T {
        let file = AppPaths.sessionFile
        let saved = try? Data(contentsOf: file)
        defer {
            if let saved {
                try? saved.write(to: file, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: file)
            }
        }
        return try body()
    }

    private func fixture(_ name: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("# \(name)\n\nBody.\n".utf8).write(to: url)
        return url
    }

    @Test func commandsAreInTheFileMenuAndReachable() {
        #expect(Command.saveSession.menu == .file)
        #expect(Command.loadSession.menu == .file)
        #expect(Command.saveSession.title == "Save Session…")
        #expect(Command.loadSession.title == "Load Session…")
        #expect(Command.saveSession.requires == .always)
        #expect(Command.loadSession.requires == .always)
    }

    @Test func namedSessionRoundTripsWorkspacesOrderAndActiveDocument() throws {
        try backingUpSession {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("named-session-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let a = try fixture("docs/a.md", in: root)
            let b = try fixture("docs/b.md", in: root)
            let c = try fixture("other/c.md", in: root)

            let app = AppDelegate()
            let first = app.newWorkspace()
            let second = app.newWorkspace()
            let firstController = try #require(app.open(a, mode: .live, disposition: .tab, tabbingWith: first.window))
            _ = try #require(app.open(b, mode: .source, disposition: .tab, tabbingWith: first.window))
            let secondController = try #require(app.open(c, mode: .live, disposition: .tab, tabbingWith: second.window))
            first.window?.setFrame(NSRect(x: 120, y: 140, width: 900, height: 620), display: false)
            second.window?.setFrame(NSRect(x: 220, y: 240, width: 1020, height: 728), display: false)
            first.activate(firstController)
            second.activate(secondController)
            first.window?.addTabbedWindow(try #require(second.window), ordered: .above)

            let sessionURL = root.appendingPathComponent("Work.yaml")
            try app.saveNamedSession(to: sessionURL, name: "Work")
            let saved = try NamedSession.read(from: sessionURL)
            #expect(saved.name == "Work")
            #expect(saved.workspaces.count == 2)
            #expect(saved.workspaces[0].documents.map(\.path) == [a.path, b.path])
            #expect(saved.workspaces[0].documents.map(\.mode) == ["live", "source"])
            #expect(saved.workspaces[0].activeIndex == 0)
            #expect(saved.workspaces[0].tabGroup != nil)
            #expect(saved.workspaces[1].documents.map(\.path) == [c.path])
            #expect(saved.workspaces[1].tabGroup == saved.workspaces[0].tabGroup)

            // Mutate the live session, then load and verify it is replaced.
            _ = app.newWorkspace()
            #expect(try app.loadNamedSession(from: sessionURL))
            #expect(app.workspaceCountForTesting == 2)
            #expect(app.documentControllers.count == 3)
            let restored = app.workspacesForTesting
            #expect(restored[0].documents.map { $0.documentURL?.path } == [a.path, b.path])
            #expect(restored[0].active === restored[0].documents[0])
            #expect(restored[1].documents.map { $0.documentURL?.path } == [c.path])
            for workspace in restored { workspace.window?.orderOut(nil) }
            for workspace in app.workspacesForTesting { workspace.window?.orderOut(nil) }
        }
    }

    @Test func loadReportsMissingFilesOnceAndKeepsExistingDocuments() throws {
        try backingUpSession {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("named-missing-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let present = try fixture("present.md", in: root)
            let missingA = root.appendingPathComponent("gone-a.md")
            let missingB = root.appendingPathComponent("gone-b.md")
            let sessionURL = root.appendingPathComponent("missing.yaml")
            let session = NamedSession(
                name: "Missing",
                savedAt: Date(),
                workspaces: [NamedSessionWorkspace(
                    frame: NSStringFromRect(NSRect(x: 100, y: 100, width: 900, height: 620)),
                    activeIndex: 0,
                    documents: [
                        NamedSessionDocument(path: present.path),
                        NamedSessionDocument(path: missingA.path),
                        NamedSessionDocument(path: missingB.path),
                    ]
                )]
            )
            try session.write(to: sessionURL)

            let app = AppDelegate()
            #expect(try app.loadNamedSession(from: sessionURL))
            #expect(app.documentControllers.count == 1)
            #expect(app.warningsRaisedForTesting == 1)
            let message = try #require(app.lastWarningForTesting?.message)
            #expect(message.contains("gone-a.md"))
            #expect(message.contains("gone-b.md"))
            for workspace in app.workspacesForTesting { workspace.window?.orderOut(nil) }
        }
    }

    @Test func malformedSessionLeavesTheLiveSessionUntouched() throws {
        try backingUpSession {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("named-bad-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let doc = try fixture("doc.md", in: root)
            let app = AppDelegate()
            let workspace = app.newWorkspace()
            _ = try #require(app.open(doc, mode: .live, disposition: .tab, tabbingWith: workspace.window))
            let originalCount = app.workspaceCountForTesting
            let badURL = root.appendingPathComponent("bad.yaml")
            try Data("version: 99\n".utf8).write(to: badURL)

            #expect(throws: NamedSessionError.self) {
                _ = try app.loadNamedSession(from: badURL)
            }
            #expect(app.workspaceCountForTesting == originalCount)
            #expect(app.documentControllers.count == 1)
            for workspace in app.workspacesForTesting { workspace.window?.orderOut(nil) }
        }
    }
}
