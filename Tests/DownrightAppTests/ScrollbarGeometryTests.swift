import AppKit
import Foundation
import MarkdownCore
import MarkdownRender
import Testing

@testable import DownrightApp

@Suite("Sidebar and document scrollbar geometry", .serialized)
@MainActor
struct ScrollbarGeometryTests {
    private func findScrollViews(in view: NSView) -> [NSScrollView] {
        var out: [NSScrollView] = []
        if let scroll = view as? NSScrollView { out.append(scroll) }
        for child in view.subviews { out.append(contentsOf: findScrollViews(in: child)) }
        return out
    }

    @Test func documentScrollerSpansTheBreadcrumbLaneWithoutMovingContent() throws {
        let text = (0..<200).map { "## Section \($0)\n\nParagraph body \($0)." }.joined(separator: "\n\n")
        let storage = NSTextStorage(string: text)
        let container = MarkdownContainerView(storage: storage)
        let breadcrumb = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 28))
        container.topAccessory = breadcrumb
        container.topAccessoryOverlaysContent = false
        container.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        container.textView.update(document: MarkdownParser.parse(text), dirty: .wholesale)
        container.layoutSubtreeIfNeeded()

        let scroll = container.scrollView
        let lane = container.topLaneHeight
        #expect(lane > 0)
        #expect(scroll.frame.minY == lane, "content coordinates keep their existing top below the breadcrumb lane")
        #expect(scroll.contentInsets.top == 0)
        #expect(scroll.contentView.bounds.origin.y == 0)
        let scroller = try #require(scroll.verticalScroller)
        #expect(abs(scroll.frame.minY + scroller.frame.minY) < 0.5,
                "the scroller extends up through the lane to the top of the pane")
        #expect(scroller.frame.height > scroll.bounds.height - 0.5,
                "the scroller spans the full pane, not only the content below the lane")
        let knob = scroller.rect(for: .knob)
        let slot = scroller.rect(for: .knobSlot)
        #expect(abs(knob.minY - slot.minY) < 0.5, "at the top scroll position the knob is flush with its slot")
    }

    @Test func sidebarScrollerSpansTheFullPaneWhileContentStartsBelowTheActionStrip() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 260
        }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scrollbar-geometry-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("long.md")
        try Data("Body\n".utf8).write(to: file)

        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(file, mode: .live)
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 1100, height: 700))
        window.layoutIfNeeded()
        let sidebar = try #require(controller.verticalTabsSidebar)
        let tokens = (0..<80).map { _ in NSObject() }
        sidebar.update(items: (0..<80).map { index in
            OpenDocumentsModel.Item(
                id: ObjectIdentifier(tokens[index]),
                title: "Document \(index)",
                subtitle: "project",
                url: URL(fileURLWithPath: "/tmp/doc\(index).md"),
                isActive: index == 0,
                openOrder: index + 1
            )
        })
        sidebar.needsLayout = true
        window.layoutIfNeeded()
        sidebar.layoutSubtreeIfNeeded()

        let scroll = sidebar.documentScrollViewForTesting
        let scroller = try #require(scroll.verticalScroller)
        #expect(scroll.frame.minY == 0)
        #expect(abs(scroll.frame.height - sidebar.bounds.height) < 0.5)
        #expect(scroll.contentInsets.top > 0, "the document list still starts below the action strip")
        #expect(scroller.frame.minY == 0, "the sidebar thumb starts at the top of the sidebar")
        #expect(scroller.frame.height >= scroll.bounds.height - 0.5)
        let knob = scroller.rect(for: .knob)
        let slot = scroller.rect(for: .knobSlot)
        #expect(abs(knob.minY - slot.minY) < 0.5)
    }

    @Test func bottomActionStripKeepsTheScrollerFullHeight() throws {
        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.actionPosition = .bottom
        sidebar.frame = NSRect(x: 0, y: 0, width: 220, height: 600)
        sidebar.layoutSubtreeIfNeeded()
        let scroll = sidebar.documentScrollViewForTesting
        #expect(scroll.frame.minY == 0)
        #expect(scroll.frame.height == 600)
        #expect(scroll.contentInsets.bottom > 0)
        let scroller = try #require(scroll.verticalScroller)
        #expect(scroller.frame.minY == 0)
    }
}
