import AppKit
import Testing

@testable import MarkdownRender

/// Inline code's tinted background is optional and its colour is overridable;
/// both are style-sheet values so the fragment draw path honours them live.
@MainActor
struct InlineCodeBackgroundSettingTests {
    private static let band = CGRect(x: 6, y: 4, width: 28, height: 12)

    private func sheet(
        enabled: Bool = true,
        override: NSColor? = nil,
        borders: Bool = true
    ) -> StyleSheet {
        StyleSheet(
            theme: .fallback,
            appearance: NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing(),
            inlineCodeBorders: borders,
            inlineCodeBackgroundEnabled: enabled,
            inlineCodeBackgroundOverride: override
        )
    }

    private func renderedBand(of styleSheet: StyleSheet) throws -> NSBitmapImageRep {
        let width = 40
        let height = 20
        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.setFillColor(styleSheet.background.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSTextLayoutFragment.drawInlineCodeBand(Self.band, styleSheet: styleSheet, in: context)
        return NSBitmapImageRep(cgImage: try #require(context.makeImage()))
    }

    private func distance(_ a: NSColor, _ b: NSColor) -> CGFloat {
        guard let lhs = a.usingColorSpace(.deviceRGB), let rhs = b.usingColorSpace(.deviceRGB) else {
            return .greatestFiniteMagnitude
        }
        return abs(lhs.redComponent - rhs.redComponent)
            + abs(lhs.greenComponent - rhs.greenComponent)
            + abs(lhs.blueComponent - rhs.blueComponent)
    }

    @Test func theBackgroundIsDrawnByDefaultAndCanBeDisabled() throws {
        let on = sheet()
        #expect(on.inlineCodeBackgroundEnabled)
        let onBitmap = try renderedBand(of: on)
        let inside = try #require(onBitmap.colorAt(x: Int(Self.band.midX), y: Int(Self.band.midY)))
        #expect(distance(inside, on.inlineCodeBackground) < 0.02)

        let off = sheet(enabled: false)
        #expect(!off.inlineCodeBackgroundEnabled)
        let offBitmap = try renderedBand(of: off)
        let offPixel = try #require(offBitmap.colorAt(x: Int(Self.band.midX), y: Int(Self.band.midY)))
        #expect(distance(offPixel, off.background) < 0.02, "off leaves the page background untouched")
    }

    @Test func aColourOverrideIsResolvedAndPainted() throws {
        let custom = try #require(NSColor(hexString: "#123456"))
        let styleSheet = sheet(override: custom)
        #expect(distance(styleSheet.inlineCodeBackground, custom) < 0.001)
        let bitmap = try renderedBand(of: styleSheet)
        let inside = try #require(bitmap.colorAt(x: Int(Self.band.midX), y: Int(Self.band.midY)))
        #expect(distance(inside, custom) < 0.02)
    }

    @Test func rebuildingForAppearancePreservesReaderChoices() {
        let custom = NSColor(hexString: "#abcdef")
        let original = sheet(enabled: false, override: custom, borders: false)
        let rebuilt = original.rebuilding(
            appearance: NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()
        )
        #expect(!rebuilt.inlineCodeBackgroundEnabled)
        #expect(!rebuilt.inlineCodeBorders)
        #expect(rebuilt.inlineCodeBackgroundOverride == custom)
        #expect(distance(rebuilt.inlineCodeBackground, custom ?? .black) < 0.001)
    }
}
