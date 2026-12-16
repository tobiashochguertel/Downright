import AppKit
import Foundation
import MarkdownRender
import NativeUITestSupport
import Testing

@testable import DownrightApp

/// The horizontal surface is our own strip inside the workspace window, not
/// AppKit's window tab bar: documents never create windows.
@Suite("Horizontal tabs", .serialized)
@MainActor
struct HorizontalTabsBarTests {
    private func withWorkspace(
        placement: TabPlacement,
        _ body: (DocumentWorkspace, [DocumentWindowController]) throws -> Void
    ) throws {
        let previous = Preferences.shared.values
        let previousDocuments = OpenDocumentsModel.openDocuments
        defer {
            Preferences.shared.update { $0 = previous }
            OpenDocumentsModel.openDocuments = previousDocuments
            OpenDocumentsModel.shared.refresh()
        }
        Preferences.shared.update { $0.tabPlacement = placement }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let workspace = DocumentWorkspace(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
        defer { workspace.window?.orderOut(nil) }
        var documents: [DocumentWindowController] = []
        for (index, name) in ["One.md", "Two.md"].enumerated() {
            let url = root.appendingPathComponent(name)
            try Data("# \(name)\n\nBody.\n".utf8).write(to: url)
            let document = DocumentWindowController(workspace: workspace)
            try document.open(url, mode: .live)
            workspace.add(document, activate: index == 0)
            documents.append(document)
        }
        OpenDocumentsModel.openDocuments = { documents }
        OpenDocumentsModel.shared.refresh()
        try body(workspace, documents)
    }

    @Test func theHorizontalPlacementShowsTheStripWithOneChipPerDocument() throws {
        try withWorkspace(placement: .horizontal) { _, documents in
            let bar = try #require(documents[0].horizontalTabsBar)
            #expect(!bar.isHidden)
            #expect(bar.chipCountForTesting == 2)
            #expect(documents[0].verticalTabsSidebar.isHidden, "no sidebar in the horizontal placement")
        }
    }

    @Test func aVerticalPlacementShowsTheSidebarAndHidesTheStrip() throws {
        try withWorkspace(placement: .verticalLeading) { _, documents in
            let bar = try #require(documents[0].horizontalTabsBar)
            #expect(bar.isHidden)
            #expect(!documents[0].verticalTabsSidebar.isHidden)
        }
    }

    @Test func clickingAChipActivatesItsDocument() throws {
        try withWorkspace(placement: .horizontal) { workspace, documents in
            let window = try #require(workspace.window)
            window.layoutIfNeeded()
            window.contentView?.layoutSubtreeIfNeeded()
            let bar = try #require(documents[0].horizontalTabsBar)
            bar.layoutSubtreeIfNeeded()
            let second = ObjectIdentifier(documents[1])
            let clickedChip = try #require(bar.chipViewForTesting(second))
            let point = try #require(bar.chipClickPointForTesting(second))

            try WindowInput(window).click(at: point)

            #expect(workspace.active === documents[1])
            #expect(
                bar.chipViewForTesting(second) === clickedChip,
                "activation must update the clicked chip, not rebuild it during mouse-down"
            )
            #expect(clickedChip.superview != nil, "the clicked chip stays in the hierarchy")
        }
    }

    @Test func changingTheStyleSheetRecoloursExistingChipsWithoutRebuilding() throws {
        let lightTheme = try #require(ThemeStore.shared.themes.first { $0.name == "Paper Light" })
        let darkTheme = try #require(ThemeStore.shared.themes.first { $0.name == "Warm Dark" })
        let light = StyleSheet(
            theme: lightTheme, appearance: try #require(NSAppearance(named: .aqua))
        )
        let dark = StyleSheet(
            theme: darkTheme, appearance: try #require(NSAppearance(named: .darkAqua))
        )
        let bar = HorizontalTabsBarView(styleSheet: light)
        let token = NSObject()
        let id = ObjectIdentifier(token)
        bar.update(items: [
            OpenDocumentsModel.Item(
                id: id, title: "README.md", subtitle: "docs", url: nil, isActive: true
            ),
        ])
        let chip = try #require(bar.chipViewForTesting(id))

        bar.styleSheet = dark

        #expect(bar.chipViewForTesting(id) === chip, "a theme change must not rebuild chips")
        func fields(in view: NSView) -> [NSTextField] {
            view.subviews.flatMap { child -> [NSTextField] in
                if let field = child as? NSTextField { return [field] }
                return fields(in: child)
            }
        }
        let title = try #require(fields(in: chip).first { $0.stringValue == "README.md" })
        #expect(title.textColor?.isEqual(dark.text) == true)
    }
}
