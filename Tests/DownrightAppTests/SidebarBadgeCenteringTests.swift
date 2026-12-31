import AppKit
import Foundation
import NativeUITestSupport
import Testing

@testable import DownrightApp

@Suite("Sidebar badge centering", .serialized)
@MainActor
struct SidebarBadgeCenteringTests {
    init() {
        _ = NSApplication.shared
    }

    private func assertCentered(_ rect: NSRect, in bounds: NSRect, label: String) {
        #expect(abs(rect.midX - bounds.midX) < 0.51, "\(label): text midX \(rect.midX) != badge midX \(bounds.midX)")
        #expect(abs(rect.midY - bounds.midY) < 0.51, "\(label): text midY \(rect.midY) != badge midY \(bounds.midY)")
        #expect(rect.width > 0 && rect.height > 0, "\(label): empty text rect \(rect)")
        #expect(rect.minX >= -0.5 && rect.maxX <= bounds.maxX + 0.5, "\(label): text clipped horizontally")
        #expect(rect.minY >= -0.5 && rect.maxY <= bounds.maxY + 0.5, "\(label): text clipped vertically")
    }

    @Test func badgeTextRectIsCenteredForEveryCountWidth() {
        let badge = SidebarCountBadgeView()
        badge.textColor = .white
        badge.fillColor = .systemRed
        for (value, width) in [("1", 16.0), ("2", 16.0), ("9", 16.0), ("10", 18.0), ("99", 18.0), ("100", 24.0)] {
            badge.value = value
            badge.frame = NSRect(x: 0, y: 0, width: width, height: 14)
            badge.layoutSubtreeIfNeeded()
            assertCentered(badge.textDrawRectForTesting, in: badge.bounds, label: "value \(value)")
            #expect(badge.badgeCornerRadius == 7)
            #expect(badge.layer?.backgroundColor == NSColor.systemRed.cgColor)
            #expect(badge.isHidden == false)
        }
        badge.value = ""
        #expect(badge.isHidden)
    }

    @Test func headerCountAndActivityBadgesCenterTheirDigits() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("badge-center-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(at: project.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let firstURL = project.appendingPathComponent("one.md")
        let secondURL = project.appendingPathComponent("two.md")
        try "one\n".write(to: firstURL, atomically: true, encoding: .utf8)
        try "two\n".write(to: secondURL, atomically: true, encoding: .utf8)
        let tokens = [NSObject(), NSObject(), NSObject()]
        let firstID = ObjectIdentifier(tokens[0])
        let secondID = ObjectIdentifier(tokens[1])
        let items = [
            OpenDocumentsModel.Item(id: firstID, title: "one.md", subtitle: "Project",
                                    url: firstURL, isActive: true, openOrder: 1),
            OpenDocumentsModel.Item(id: secondID, title: "two.md", subtitle: "Project",
                                    url: secondURL, isActive: false, openOrder: 2),
        ]
        let sidebar = VerticalTabsSidebarView(styleSheet: .current)
        sidebar.frame = NSRect(x: 0, y: 0, width: 220, height: 400)
        sidebar.groupsByProject = true
        sidebar.showsProjectActivityBadges = true
        sidebar.update(items: items)
        sidebar.layoutSubtreeIfNeeded()
        let sectionID = try #require(sidebar.sections.first?.id)
        let header = try #require(sidebar.sectionHeaderViewForTesting(sectionID))

        let countRect = try #require(sidebar.sectionCountBadgeTextRectForTesting(sectionID))
        let countFrame = try #require(sidebar.sectionCountBadgeFrameForTesting(sectionID))
        assertCentered(countRect, in: NSRect(origin: .zero, size: countFrame.size), label: "count 2")
        #expect(header.bounds.contains(countFrame), "badge leaves the header")
        #expect(sidebar.sectionCountBadgeForTesting(sectionID) == "2")

        let thirdURL = project.appendingPathComponent("three.md")
        try "three\n".write(to: thirdURL, atomically: true, encoding: .utf8)
        let third = OpenDocumentsModel.Item(
            id: ObjectIdentifier(tokens[2]), title: "three.md", subtitle: "Project",
            url: thirdURL, isActive: false, openOrder: 3
        )
        sidebar.update(items: items + [third])
        sidebar.layoutSubtreeIfNeeded()
        header.needsLayout = true
        header.layoutSubtreeIfNeeded()
        let activityRect = try #require(sidebar.sectionActivityBadgeTextRectForTesting(sectionID))
        let activityFrame = try #require(sidebar.sectionActivityBadgeFrameForTesting(sectionID))
        assertCentered(activityRect, in: NSRect(origin: .zero, size: activityFrame.size), label: "activity 1")
        #expect(sidebar.sectionActivityBadgeForTesting(sectionID) == "1")

        let rowRect = try #require(sidebar.rowBadgeTextRectForTesting(firstID))
        let row = try #require(sidebar.rowViewForTesting(firstID))
        assertCentered(rowRect, in: NSRect(x: 0, y: 0, width: 16, height: 13), label: "row order 1")
        #expect(row.bounds.width > 0)
    }

    @Test func groupedSidebarBadgeIsCenteredInARealDocumentWindow() async throws {
        let previous = Preferences.shared.values
        let previousProvider = OpenDocumentsModel.openDocuments
        defer {
            OpenDocumentsModel.openDocuments = previousProvider
            OpenDocumentsModel.shared.refresh()
            Preferences.shared.update { $0 = previous }
        }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.groupVerticalTabsByProject = true
            $0.secondSidebarEnabled = false
        }
        try await UIDriver.withDocument("# Title\n\nBody.\n") { ui in
            let git = ui.root.appendingPathComponent(".git", isDirectory: true)
            try FileManager.default.createDirectory(at: git, withIntermediateDirectories: true)
            OpenDocumentsModel.openDocuments = { [ui.controller] }
            OpenDocumentsModel.shared.refresh()
            ui.layout()
            let sidebar = try #require(ui.controller.verticalTabsSidebar)
            sidebar.refreshProjects()
            ui.layout()
            sidebar.layoutSubtreeIfNeeded()
            let sectionID = try #require(sidebar.sections.first?.id)
            let countRect = try #require(sidebar.sectionCountBadgeTextRectForTesting(sectionID))
            let countFrame = try #require(sidebar.sectionCountBadgeFrameForTesting(sectionID))
            assertCentered(countRect, in: NSRect(origin: .zero, size: countFrame.size), label: "e2e count")
            let header = try #require(sidebar.sectionHeaderViewForTesting(sectionID))
            #expect(header.bounds.contains(countFrame))
            #expect(sidebar.sectionCountBadgeForTesting(sectionID) == "1")
        }
    }
}
