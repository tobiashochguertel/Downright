import AppKit
import Foundation
import MarkdownRender
import Testing

@testable import DownrightApp

/// Copy the open document's path and name from the context menu, the title
/// menu and the command table.
@Suite("Document path copying", .serialized)
@MainActor
struct CopyPathTests {
    private func makeFixture() throws -> (directory: URL, file: URL) {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("copy-path-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("guide with spaces.md")
        try "# Guide\n\nBody.\n".write(to: file, atomically: true, encoding: .utf8)
        return (directory, file)
    }

    @Test
    func copiesTheAbsolutePathAndTheFileName() throws {
        let (directory, file) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let previous = NSPasteboard.general.string(forType: .string)
        defer {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            if let previous { pasteboard.setString(previous, forType: .string) }
        }

        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(file, mode: .live)

        controller.copyDocumentFilePath()
        #expect(NSPasteboard.general.string(forType: .string) == file.path)

        controller.copyDocumentFileName()
        #expect(NSPasteboard.general.string(forType: .string) == file.lastPathComponent)
    }

    @Test
    func theCommandNeedsAFileBackedDocument() {
        #expect(Command.copyPath.isEnabled(in: CommandContext(
            hasDocument: true, documentHasFile: true
        )))
        #expect(!Command.copyPath.isEnabled(in: CommandContext(hasDocument: true)))
        #expect(!Command.copyPath.isEnabled(in: CommandContext()))
    }

}
