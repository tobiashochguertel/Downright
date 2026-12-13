import AppKit
import Testing
@testable import DownrightApp

/// A glass toolbar button keeps its glyph in the middle of the circle.
///
/// The glyph used to be positioned with `symbolView.frame = bounds.insetBy(dx:
/// 8, dy: 8)` in the button's `layout()`, i.e. measured against the button while
/// its superview — the glass's content view — had not been resized yet. When
/// that ordering went the other way the magnifier landed at the bottom-left of
/// the circle, small and half outside it.
@Suite(.serialized)
@MainActor
struct ToolbarGlyphCentringTests {
    private func button() -> ToolbarActionButton {
        ToolbarActionButton(
            symbol: "magnifyingglass",
            label: "Find",
            help: "Find in this document",
            target: nil,
            action: #selector(NSApplication.terminate(_:)),
            usesGlassSurface: true
        )
    }

    @Test func theGlyphIsCentredAtEveryControlSize() {
        for side in [CGFloat(24), 28, 34, 44, 60] {
            let control = button()
            control.frame = NSRect(x: 0, y: 0, width: side, height: side)
            control.layoutSubtreeIfNeeded()

            let glyph = control.symbolFrameForTesting
            #expect(abs(glyph.midX - side / 2) < 1, "side \(side): glyph x \(glyph.midX)")
            #expect(abs(glyph.midY - side / 2) < 1, "side \(side): glyph y \(glyph.midY)")
        }
    }

    @Test func theGlyphKeepsItsOwnSizeAtEveryControlSize() {
        var widths: [CGFloat] = []
        for side in [CGFloat(24), 34, 60] {
            let control = button()
            control.frame = NSRect(x: 0, y: 0, width: side, height: side)
            control.layoutSubtreeIfNeeded()
            widths.append(control.symbolFrameForTesting.width)
        }
        // A 15 pt symbol stays a 15 pt symbol; it must not scale with the button.
        #expect(widths.max()! - widths.min()! < 0.5, "glyph widths \(widths)")
        #expect(widths[0] > 4 && widths[0] < 30)
    }

    @Test func theGlyphIsInsideTheCircleAtASmallSize() {
        let control = button()
        control.frame = NSRect(x: 0, y: 0, width: 28, height: 28)
        control.layoutSubtreeIfNeeded()
        let glyph = control.symbolFrameForTesting
        #expect(glyph.minX >= 0 && glyph.minY >= 0)
        #expect(glyph.maxX <= 28 && glyph.maxY <= 28)
    }

    @Test func aPlainButtonStillCarriesItsImage() {
        let plain = ToolbarActionButton(
            symbol: "magnifyingglass",
            label: "Find",
            help: "Find in this document",
            target: nil,
            action: #selector(NSApplication.terminate(_:))
        )
        #expect(plain.image != nil, "a non-glass button draws the glyph as its own image")
    }
}
