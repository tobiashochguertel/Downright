import AppKit
import Foundation
import MarkdownRender
import NativeUITestSupport
import Testing

@testable import DownrightApp

@Suite("Widget picker row clicks", .serialized)
@MainActor
struct WidgetPickerRowClickTests {
    init() {
        _ = NSApplication.shared
    }

    private func makePicker(selected: @escaping (String) -> Void = { _ in }) -> SidebarWidgetPickerView {
        let picker = SidebarWidgetPickerView(
            definitions: SidebarWidgetRegistry.shared.definitions,
            activeIDs: [],
            styleSheet: .current,
            onSelect: selected
        )
        let size = picker.preferredSize
        picker.frame = NSRect(origin: .zero, size: size)
        picker.layoutSubtreeIfNeeded()
        return picker
    }

    private func hostInWindow(_ picker: SidebarWidgetPickerView) -> (NSWindow, WindowInput) {
        let size = picker.preferredSize
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = picker
        picker.frame = NSRect(origin: .zero, size: size)
        window.layoutIfNeeded()
        picker.layoutSubtreeIfNeeded()
        return (window, WindowInput(window))
    }

    private func descendantCenterPoints(of row: NSView, in root: NSView) -> [(name: String, point: NSPoint)] {
        var points: [(String, NSPoint)] = []
        func walk(_ view: NSView) {
            if view !== row, !view.isHidden {
                let center = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: root)
                points.append(("\(type(of: view))", center))
            }
            for child in view.subviews { walk(child) }
        }
        walk(row)
        return points
    }

    @Test func hitTestReturnsTheRowAtEveryPointIncludingSubviews() throws {
        let picker = makePicker()
        let (window, _) = hostInWindow(picker)
        defer { window.close() }
        picker.layoutSubtreeIfNeeded()

        #expect(picker.rowViewsForTesting.count == 2)
        for row in picker.rowViewsForTesting {
            let bounds = row.bounds
            #expect(bounds.width > 250 && bounds.height > 50)
            var points: [NSPoint] = []
            // Grid over the full box, including the previously dead centre.
            for fx in [0.02, 0.25, 0.5, 0.75, 0.98] {
                for fy in [0.05, 0.25, 0.5, 0.75, 0.95] {
                    points.append(NSPoint(x: bounds.minX + bounds.width * fx,
                                          y: bounds.minY + bounds.height * fy))
                }
            }
            for descendant in descendantCenterPoints(of: row, in: row) {
                points.append(descendant.point)
            }
            for point in points {
                let hit = row.hitTestForTesting(point)
                #expect(hit === row,
                        "at \(point) hit \(hit.map { String(describing: type(of: $0)) } ?? "nil") instead of the row")
            }
            #expect(row.hitTestForTesting(NSPoint(x: bounds.maxX + 25, y: bounds.midY)) == nil)
        }
    }

    @Test func realPointerClicksOverEverySubregionAddTheWidget() throws {
        var selected: [String] = []
        let picker = makePicker(selected: { selected.append($0) })
        let (window, input) = hostInWindow(picker)
        defer { window.close() }
        picker.layoutSubtreeIfNeeded()

        for (index, row) in picker.rowViewsForTesting.enumerated() {
            let expected = picker.rowDefinitionsForTesting[index].id
            var localPoints: [NSPoint] = [
                NSPoint(x: row.bounds.minX + 3, y: row.bounds.midY),
                NSPoint(x: row.bounds.midX, y: row.bounds.midY),
                NSPoint(x: row.bounds.maxX - 3, y: row.bounds.midY),
                NSPoint(x: row.bounds.midX, y: row.bounds.minY + 3),
                NSPoint(x: row.bounds.midX, y: row.bounds.maxY - 3),
            ]
            localPoints.append(contentsOf: descendantCenterPoints(of: row, in: row).map(\.point))
            for local in localPoints {
                let windowPoint = row.convert(local, to: nil)
                let before = selected.count
                try input.click(at: windowPoint)
                #expect(selected.count == before + 1,
                        "click at \(local) in row \(index) did not select")
                #expect(selected.last == expected)
            }
        }
    }

    @Test func keyboardAndAccessibilityActivationStillSelectExactlyOnce() throws {
        var selected: [String] = []
        let picker = makePicker(selected: { selected.append($0) })
        let (window, _) = hostInWindow(picker)
        defer { window.close() }
        try #require(picker.rowViewsForTesting.count == 2)
        let row = try #require(picker.rowViewsForTesting[1] as? SidebarWidgetPickerRowView)
        #expect(row.acceptsFirstResponder)
        #expect(row.accessibilityPerformPress())
        #expect(selected == [SidebarWidgetSetting.outlineID])
    }

}
