import AppKit
import Foundation
import Testing

@testable import DownrightApp

/// A crash leaves the active-run marker behind so the next launch restores the
/// session that was open, even when the launch also carries a file request.
@Suite(.serialized)
@MainActor
struct CrashSessionRecoveryTests {
    private func backingUp<T>(_ files: [URL], _ body: () throws -> T) rethrows -> T {
        let saved = files.map { url in (url, try? Data(contentsOf: url)) }
        defer {
            for (url, data) in saved {
                if let data {
                    try? data.write(to: url, options: .atomic)
                } else {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
        return try body()
    }

    private func withRestoreSession<T>(_ value: Bool, _ body: () throws -> T) rethrows -> T {
        let previous = Preferences.shared.values.restoreSession
        Preferences.shared.update { $0.restoreSession = value }
        defer { Preferences.shared.update { $0.restoreSession = previous } }
        return try body()
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("crash-recovery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func document(_ name: String, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data("# \(name)\n\nBody for \(name).\n".utf8).write(to: url)
        return url
    }

    private func entry(_ paths: [String]) -> SessionWorkspace {
        SessionWorkspace(
            frame: NSStringFromRect(NSRect(x: 80, y: 120, width: 1020, height: 728)),
            fullScreen: nil,
            activeIndex: 0,
            documents: paths.map { SessionDocument(path: $0, mode: "read") },
            tabGroup: nil
        )
    }

    private func writeSession(_ workspaces: [SessionWorkspace]) throws {
        try JSONEncoder().encode(workspaces).write(to: AppPaths.sessionFile, options: .atomic)
    }

    private func closeWindows(of app: AppDelegate) {
        for workspace in app.workspacesForTesting { workspace.window?.orderOut(nil) }
    }

    private func paths(of app: AppDelegate) -> Set<String> {
        Set(app.documentControllers.compactMap { controller in
            controller.documentURL?.resolvingSymlinksInPath().standardizedFileURL.path
        })
    }

    @Test func cleanQuitClearsTheMarkerAndACrashLeavesIt() throws {
        try backingUp([AppPaths.activeRunMarkerFile]) {
            let first = AppDelegate()
            #expect(!first.markRunStarted())
            #expect(FileManager.default.fileExists(atPath: AppPaths.activeRunMarkerFile.path))
            first.markRunEndedCleanly()
            #expect(!FileManager.default.fileExists(atPath: AppPaths.activeRunMarkerFile.path))

            let clean = AppDelegate()
            #expect(!clean.markRunStarted())
            clean.markRunEndedCleanly()

            let crashed = AppDelegate()
            #expect(!crashed.markRunStarted())
            // No markRunEndedCleanly(): the process died here.

            let next = AppDelegate()
            #expect(next.markRunStarted(), "the leftover marker reports the crash")
            next.markRunEndedCleanly()
        }
    }

    @Test func crashLaunchRestoresTheSessionAndMergesAnIncomingFile() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try document("a.md", in: root)
        let b = try document("b.md", in: root)
        let c = try document("c.md", in: root)
        let savedPaths = Set([a, b].map { $0.resolvingSymlinksInPath().standardizedFileURL.path })

        try backingUp([AppPaths.sessionFile, AppPaths.activeRunMarkerFile]) {
            try withRestoreSession(true) {
                let crashed = AppDelegate()
                #expect(!crashed.markRunStarted())
                try writeSession([entry([a.path, b.path])])

                let recovered = AppDelegate()
                defer { closeWindows(of: recovered) }
                #expect(recovered.markRunStarted())
                #expect(recovered.openInitialSession(commandLineFiles: [c]))

                #expect(recovered.documentControllers.count == 3)
                #expect(paths(of: recovered) == savedPaths.union([c.resolvingSymlinksInPath().standardizedFileURL.path]))
                recovered.markRunEndedCleanly()
            }
        }
    }

    @Test func crashLaunchRestoresTheSessionAlongsideAPendingOpenURL() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try document("a.md", in: root)
        let b = try document("b.md", in: root)
        let pending = try document("pending.md", in: root)

        try backingUp([AppPaths.sessionFile, AppPaths.activeRunMarkerFile]) {
            try withRestoreSession(true) {
                let crashed = AppDelegate()
                #expect(!crashed.markRunStarted())
                try writeSession([entry([a.path, b.path])])

                let recovered = AppDelegate()
                defer { closeWindows(of: recovered) }
                #expect(recovered.markRunStarted())
                recovered.application(NSApplication.shared, open: [pending])
                #expect(recovered.openInitialSession(commandLineFiles: []))

                #expect(recovered.documentControllers.count == 3)
                let opened = paths(of: recovered)
                #expect(opened.contains(a.resolvingSymlinksInPath().standardizedFileURL.path))
                #expect(opened.contains(b.resolvingSymlinksInPath().standardizedFileURL.path))
                #expect(opened.contains(pending.resolvingSymlinksInPath().standardizedFileURL.path))
                recovered.markRunEndedCleanly()
            }
        }
    }

    @Test func cleanLaunchWithAFileDoesNotCrashRecover() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try document("a.md", in: root)
        let b = try document("b.md", in: root)
        let c = try document("c.md", in: root)

        try backingUp([AppPaths.sessionFile, AppPaths.activeRunMarkerFile]) {
            try withRestoreSession(true) {
                let clean = AppDelegate()
                #expect(!clean.markRunStarted())
                clean.markRunEndedCleanly()
                try writeSession([entry([a.path, b.path])])

                let launched = AppDelegate()
                defer { closeWindows(of: launched) }
                #expect(!launched.markRunStarted())
                #expect(launched.openInitialSession(commandLineFiles: [c]))
                #expect(launched.documentControllers.count == 1)
                #expect(paths(of: launched) == [c.resolvingSymlinksInPath().standardizedFileURL.path])
                launched.markRunEndedCleanly()
            }
        }
    }

    @Test func restoreSessionPreferenceStillDisablesCrashRecovery() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try document("a.md", in: root)
        let b = try document("b.md", in: root)
        let c = try document("c.md", in: root)

        try backingUp([AppPaths.sessionFile, AppPaths.activeRunMarkerFile]) {
            try withRestoreSession(false) {
                let crashed = AppDelegate()
                #expect(!crashed.markRunStarted())
                try writeSession([entry([a.path, b.path])])

                let launched = AppDelegate()
                defer { closeWindows(of: launched) }
                #expect(launched.markRunStarted())
                #expect(launched.openInitialSession(commandLineFiles: [c]))
                #expect(launched.documentControllers.count == 1)
                #expect(paths(of: launched) == [c.resolvingSymlinksInPath().standardizedFileURL.path])
                launched.markRunEndedCleanly()
            }
        }
    }

    @Test func openingADocumentWritesTheSessionWithoutWaitingForDebounce() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let doc = try document("doc.md", in: root)

        try backingUp([AppPaths.sessionFile, AppPaths.activeRunMarkerFile]) {
            let app = AppDelegate()
            let workspace = app.newWorkspace()
            defer { closeWindows(of: app) }
            _ = try app.open(doc, mode: .read, disposition: .tab, tabbingWith: workspace.window)

            let data = try #require(try? Data(contentsOf: AppPaths.sessionFile))
            let saved = try JSONDecoder().decode([SessionWorkspace].self, from: data)
            let savedPaths = Set(saved.flatMap { $0.documents.map(\.path) })
            #expect(savedPaths.contains(doc.resolvingSymlinksInPath().standardizedFileURL.path))
        }
    }
}
