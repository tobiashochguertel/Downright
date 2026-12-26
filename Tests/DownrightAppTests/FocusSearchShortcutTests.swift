import AppKit
import Foundation
import NativeUITestSupport
import Testing

@testable import DownrightApp

@Suite(.serialized)
@MainActor
struct FocusSearchShortcutTests {
    @Test func commandFShowsFindBarInAWorkspaceHostedWindow() async throws {
        _ = NSApplication.shared
        let previousMenu = NSApp.mainMenu
        NSApp.mainMenu = MainMenu.build()
        defer { NSApp.mainMenu = previousMenu }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("focus-find-workspace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("doc.md")
        try Data("# Title\n\nSome workspace searchable text.\n".utf8).write(to: file)

        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
        let controller = DocumentWindowController(workspace: workspace)
        try controller.open(file, mode: .live)
        workspace.add(controller, activate: true)
        defer {
            workspace.window?.orderOut(nil)
            _ = controller.documentWillClose()
        }
        let window = try #require(workspace.window)
        let input = WindowInput(window)
        try #require(window.makeFirstResponder(controller.primaryContainer.textView))

        // The real app reaches Find through the menu key equivalent, whose
        // target resolves along the responder chain and validates before
        // dispatching. The workspace must stay that target after multiple
        // document controllers are created on the shared window.
        let second = DocumentWindowController(workspace: workspace)
        try second.open(file, mode: .live)
        workspace.add(second, activate: false)
        workspace.activate(controller)
        #expect(window.nextResponder === workspace,
                "the newest document controller stole the window responder chain")
        let item = MainMenu.commandItem(.find)
        #expect(workspace.validateMenuItem(item), "Find menu item validates as disabled")
        workspace.performDownrightCommand(item)

        let bar = try #require(controller.findBar, "Find menu item did not open the Find bar")
        let field = bar.searchFieldForTesting
        #expect(window.firstResponder === field.currentEditor() || window.firstResponder === field,
                "find field is not first responder: \(String(describing: window.firstResponder))")
        try input.type("searchable")
        #expect(bar.currentQuery.text == "searchable")
    }

    @Test func remappedControlFAlsoShowsFindBarAndAcceptsTyping() async throws {
        let store = KeybindingStore.shared
        let original = store.bindings(for: .find)
        store.setBinding(KeyBinding("f", .control), for: .find)
        defer {
            if let first = original.first {
                store.setBinding(first, for: .find)
            }
        }
        try await UIDriver.withDocument("# Title\n\nSome searchable text here.\n") { ui in
            try ui.press("f", modifiers: [.control])
            let bar = try #require(ui.controller.findBar, "Ctrl+F did not open the Find bar")
            try ui.type("searchable")
            #expect(bar.currentQuery.text == "searchable")
            #expect(ui.window.firstResponder === bar.searchFieldForTesting.currentEditor()
                || ui.window.firstResponder === bar.searchFieldForTesting)
        }
    }

    @Test func commandFShowsFindBarAndAcceptsTypingImmediately() async throws {
        try await UIDriver.withDocument("# Title\n\nSome searchable text here.\n") { ui in
            try ui.press("f", modifiers: [.command])
            let bar = try #require(ui.controller.findBar, "Cmd+F did not open the Find bar")
            let field = bar.searchFieldForTesting
            #expect(ui.window.firstResponder === field.currentEditor() || ui.window.firstResponder === field,
                    "find field is not first responder: \(String(describing: ui.window.firstResponder))")
            try ui.type("searchable")
            #expect(bar.currentQuery.text == "searchable")
        }
    }
}
