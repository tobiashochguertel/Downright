import AppKit
import Foundation
import MarkdownRender
import NativeUITestSupport
import Testing

@testable import DownrightApp

@Suite("Widget picker layout", .serialized)
@MainActor
struct WidgetPickerLayoutTests {
    init() {
        _ = NSApplication.shared
    }

    private func styleSheet(dark: Bool) -> StyleSheet {
        let themes = ThemeStore.shared.themes
        let theme = themes.first { $0.name == (dark ? "Warm Dark" : "Paper Light") }
            ?? ThemeStore.shared.current
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? .currentDrawing()
        return AppTheme.styleSheet(theme: theme, appearance: appearance)
    }

    private func makePicker(
        activeIDs: Set<String> = [],
        dark: Bool = false,
        onSelect: @escaping (String) -> Void = { _ in }
    ) -> SidebarWidgetPickerView {
        let picker = SidebarWidgetPickerView(
            definitions: SidebarWidgetRegistry.shared.definitions,
            activeIDs: activeIDs,
            styleSheet: styleSheet(dark: dark),
            onSelect: onSelect
        )
        let size = picker.preferredSize
        picker.frame = NSRect(origin: .zero, size: size)
        picker.layoutSubtreeIfNeeded()
        return picker
    }

    private func host(_ picker: SidebarWidgetPickerView) -> (NSWindow, WindowInput) {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: picker.frame.size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = picker
        picker.frame = NSRect(origin: .zero, size: picker.frame.size)
        window.layoutIfNeeded()
        picker.layoutSubtreeIfNeeded()
        return (window, WindowInput(window))
    }

    @Test func headerAndRowsShareFullWidthAndOrderedHierarchy() throws {
        let picker = makePicker()
        let stack = picker.stackFrameForTesting
        let header = picker.headerFrameForTesting
        #expect(abs(stack.minX - 12) < 1)
        #expect(abs(stack.width - 316) < 1)
        #expect(abs(header.minX - stack.minX) < 1)
        #expect(abs(header.width - stack.width) < 1)
        #expect(header.minY >= stack.minY - 1)
        #expect(picker.rowViewsForTesting.count == 2)

        for row in picker.rowViewsForTesting {
            let rowFrame = row.convert(row.bounds, to: picker)
            #expect(abs(rowFrame.minX - stack.minX) < 1)
            #expect(abs(rowFrame.width - stack.width) < 1, "row \(rowFrame) differs from stack \(stack)")
            #expect(rowFrame.minX >= 0 && rowFrame.maxX <= picker.bounds.maxX + 1)
            #expect(row.frame.height >= 70)
            #expect(row.titleAlignmentForTesting == .left)
            #expect(row.titleIsVisibleForTesting)
            let icon = row.iconFrameForTesting
            let title = row.titleFrameForTesting
            let summary = row.summaryFrameForTesting
            let preview = row.previewFrameForTesting
            #expect(icon.minX >= 8 && abs(icon.minX - 10) < 1)
            #expect(title.minX >= icon.maxX + 1, "title overlaps the icon")
            #expect(summary.minX >= icon.maxX + 1)
            #expect(preview.minX >= icon.maxX + 1)
            #expect(abs(title.minX - summary.minX) < 1, "title and summary start at the same column")
            #expect(abs(preview.minX - summary.minX) < 1, "preview floats away from the text column")
            #expect(preview.maxX <= row.bounds.maxX - 8)
            #expect(preview.maxY <= summary.minY + 1, "summary overlaps the preview")
            #expect(summary.maxY <= title.minY + 1, "title overlaps the summary")
            #expect(preview.height > 10)
            #expect(preview.height < row.bounds.height)
            #expect(row.titleFrameForTesting.height > 0)
        }
    }

    @Test func addedStateStaysInsideTheRowAndPickerHeightFitsContent() throws {
        let picker = makePicker(activeIDs: [SidebarWidgetSetting.documentStatsID])
        #expect(picker.addedFlagsForTesting == [true, false])
        let first = try #require(picker.rowViewsForTesting.first)
        #expect(first.addedLabelVisibleForTesting)
        let title = first.titleFrameForTesting
        let rowFrame = first.convert(first.bounds, to: picker)
        #expect(title.maxX <= rowFrame.maxX - 8)
        #expect(first.summaryFrameForTesting.maxY < rowFrame.maxY)
        #expect(first.previewFrameForTesting.maxY <= rowFrame.maxY - 5)

        let stack = picker.stackFrameForTesting
        let last = try #require(picker.rowViewsForTesting.last)
        let lastFrame = last.convert(last.bounds, to: picker)
        #expect(lastFrame.maxY <= picker.bounds.maxY - 1, "last row is clipped by the picker")
        #expect(abs((stack.maxY + 10) - picker.bounds.maxY) < 2, "picker height does not fit the stack")
        let preferred = picker.preferredSize
        #expect(preferred.width == 340)
        #expect(abs(preferred.height - picker.frame.height) < 2)
    }

    @Test func lightAndDarkThemesStyleTheRedesignedPicker() throws {
        for dark in [false, true] {
            let picker = makePicker(dark: dark)
            let sheet = styleSheet(dark: dark)
            func firstTextField(_ view: NSView) -> NSTextField? {
                if let field = view as? NSTextField { return field }
                for child in view.subviews {
                    if let found = firstTextField(child) { return found }
                }
                return nil
            }
            let title = try #require(firstTextField(picker))
            #expect(title.textColor == sheet.text)
            #expect(picker.layer?.backgroundColor == sheet.surface.cgColor)
            for row in picker.rowViewsForTesting {
                #expect(row.labelViewsForTesting.allSatisfy {
                    $0.textColor?.isEqual(sheet.text)
                        == true || $0.textColor?.isEqual(sheet.textSecondary) == true
                        || $0.textColor?.isEqual(sheet.textFaint) == true
                        || $0.textColor?.isEqual(sheet.accent) == true
                })
                #expect(row.previewBoxForTesting.layer?.backgroundColor
                    == sheet.background.withAlphaComponent(0.65).cgColor)
            }
        }
    }

    @Test func realWindowClickOnRedesignedRowStillSelectsAndFramesStayStable() throws {
        var selected: [String] = []
        let picker = makePicker(onSelect: { selected.append($0) })
        let (window, input) = host(picker)
        defer { window.close() }
        let before = picker.rowViewsForTesting.map { $0.convert($0.bounds, to: picker) }

        let second = picker.rowViewsForTesting[1]
        let title = second.titleFrameForTesting
        let point = second.convert(NSPoint(x: title.midX, y: title.midY), to: nil)
        try input.click(at: point)
        #expect(selected == [SidebarWidgetSetting.outlineID])

        let previewPoint = second.convert(
            NSPoint(x: second.previewFrameForTesting.midX, y: second.previewFrameForTesting.midY),
            to: nil
        )
        try input.click(at: previewPoint)
        #expect(selected == [SidebarWidgetSetting.outlineID, SidebarWidgetSetting.outlineID])
        let after = picker.rowViewsForTesting.map { $0.convert($0.bounds, to: picker) }
        #expect(before == after, "clicking the redesigned row moved its layout")
        #expect(window.isKeyWindow == false)
    }
}

private extension SidebarWidgetPickerRowView {
    var titleIsVisibleForTesting: Bool {
        // Title text and frame stay visible in every definition.
        titleFrameForTesting.width > 20 && titleFrameForTesting.height > 5
    }
}
