import AppKit
import Foundation
import Testing

@testable import DownrightApp

@Suite(.serialized)
@MainActor
struct ChangeDiffTests {
    private static let original = "# Report\n\nAlpha paragraph.\n\nBravo paragraph.\n"
    private static let updated = "# Report\n\nAlpha paragraph, revised.\n\nBravo paragraph, revised.\n"

    @Test func showChangeDiffOpensARenderedDiffOfTheSingleFileOverTime() async throws {
        try await UIDriver.withDocument(Self.original) { ui in
            let document = ui.controller.markdownDocument
            try Data(Self.updated.utf8).write(to: ui.fixture)
            try await completeExternalWrite(document) { document.handleExternalWrite() }
            #expect(document.changesSinceLastReview() != nil)

            let item = MainMenu.commandItem(.showChangeDiff)
            #expect(MainMenu.command(for: item) == .showChangeDiff)
            #expect(item.title == "Show Changes as Diff")
            #expect(ui.controller.validateMenuItem(item), "diff command is disabled while changes exist")

            #expect(ui.controller.perform(.showChangeDiff))
            let compare = try #require(
                ui.controller.auxiliaryWindowsForTesting.compactMap { $0 as? CompareWindowController }.last
            )
            #expect(compare.window?.isVisible == true)
            #expect(compare.window?.title.contains("Last reviewed") == true)
            #expect(compare.window?.title.contains("Current") == true)
            compare.close()

            ui.controller.markChangesReviewed()
            #expect(document.changesSinceLastReview() == nil)
            #expect(!ui.controller.validateMenuItem(item), "nothing left to diff after review")
        }
    }

    @Test func showChangeDiffDoesNothingWithoutReviewedChanges() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("change-diff-none-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("doc.md")
        try Data(Self.original.utf8).write(to: file)
        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(file, mode: .live)
        _ = controller.perform(.showChangeDiff)
        #expect(controller.auxiliaryWindowsForTesting.compactMap { $0 as? CompareWindowController }.isEmpty)
        let item = MainMenu.commandItem(.showChangeDiff)
        #expect(!controller.validateMenuItem(item), "no diff is offered without changes")
    }
}
