import AppKit
import Foundation
import MarkdownRender
import NativeUITestSupport
import Testing

@testable import DownrightApp

@Suite("Widget picker cursor", .serialized)
@MainActor
struct WidgetPickerCursorTests {
    init() {
        _ = NSApplication.shared
    }

    private func makePickerInWindow() -> (SidebarWidgetPickerView, NSWindow) {
        let picker = SidebarWidgetPickerView(
            definitions: SidebarWidgetRegistry.shared.definitions,
            activeIDs: [],
            styleSheet: .current,
            onSelect: { _ in }
        )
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
        return (picker, window)
    }

    @Test func pickerLabelsAreDisplayOnlyAndUsePointerCursorRects() throws {
        let (picker, window) = makePickerInWindow()
        defer { window.close() }
        for row in picker.rowViewsForTesting {
            row.resetCursorRectsForTesting()
            #expect(row.cursorRectUsesPointingHandForTesting)
            #expect(row.iconViewForTesting.cursorRectUsesPointingHandForTesting)
            #expect(row.previewBoxForTesting.cursorRectUsesPointingHandForTesting)
            #expect(row.labelViewsForTesting.count == 4)
            for label in row.labelViewsForTesting {
                #expect(label.isSelectable == false)
                #expect(label.isEditable == false)
                #expect(label.refusesFirstResponder)
                #expect(!label.acceptsFirstResponder)
                #expect(label.cursorRectUsesPointingHandForTesting,
                        "\(type(of: label)) must not contribute a text cursor")
            }
        }
    }

    @Test func everySubregionIsOwnedByTheRowOrPointerCursorChrome() throws {
        let (picker, window) = makePickerInWindow()
        defer { window.close() }
        for row in picker.rowViewsForTesting {
            row.resetCursorRectsForTesting()
            var descendants: [NSView] = []
            func walk(_ view: NSView) {
                if view !== row { descendants.append(view) }
                for child in view.subviews { walk(child) }
            }
            walk(row)
            #expect(!descendants.isEmpty)
            for view in descendants {
                if view is NSTextField {
                    #expect(view is SidebarWidgetPickerLabel)
                    #expect((view as? SidebarWidgetPickerLabel)?.cursorRectUsesPointingHandForTesting == true)
                } else if view is NSImageView {
                    #expect((view as? SidebarWidgetPickerImageView)?.cursorRectUsesPointingHandForTesting == true)
                } else if view === row.previewBoxForTesting {
                    #expect(row.previewBoxForTesting.cursorRectUsesPointingHandForTesting)
                }
            }
        }
    }

    @Test func movingThePointerAcrossThePickerNeverTargetsATextCursorView() throws {
        let (picker, window) = makePickerInWindow()
        defer { window.close() }
        let input = WindowInput(window)
        for row in picker.rowViewsForTesting {
            row.resetCursorRectsForTesting()
            // Clear any cached hover state and verify real mouse-moved events
            // over labels/preview/padding still resolve inside the row.
            for local in [
                NSPoint(x: row.bounds.minX + 4, y: row.bounds.midY),
                NSPoint(x: row.bounds.midX, y: row.bounds.midY),
                NSPoint(x: row.bounds.maxX - 4, y: row.bounds.midY),
                NSPoint(x: row.bounds.midX, y: row.bounds.minY + 4),
            ] {
                let point = row.convert(local, to: nil)
                try input.move(to: point)
                let hit = row.hitTestForTesting(local)
                #expect(hit === row, "mouse move hit \(String(describing: hit)) instead of row")
                #expect(window.isKeyWindow == false)
            }
        }
    }
}
