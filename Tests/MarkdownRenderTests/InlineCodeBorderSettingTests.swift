import AppKit
import Testing

@testable import MarkdownRender

/// Inline code pills draw a hairline edge by default and only the tint when the
/// setting is off.
///
/// Both branches are checked at the pixel level rather than by inspecting the
/// drawing code: the point of the setting is what lands on screen, and the edge
/// is a 1pt stroke at the band's boundary — exactly the sort of thing a refactor
/// can drop without any Swift type noticing.
@MainActor
struct InlineCodeBorderSettingTests {
    private static let band = CGRect(x: 6, y: 4, width: 28, height: 12)

    private func sheet(borders: Bool) -> StyleSheet {
        StyleSheet(
            theme: .fallback,
            appearance: NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing(),
            inlineCodeBorders: borders
        )
    }

    /// Renders one band onto a known ground and returns the sampled pixel at the
    /// band's left edge, plus one well inside it.
    private func pixels(borders: Bool) throws -> (edge: NSColor, inside: NSColor) {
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
        let styleSheet = sheet(borders: borders)
        context.setFillColor(styleSheet.background.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSTextLayoutFragment.drawInlineCodeBand(Self.band, styleSheet: styleSheet, in: context)

        let image = try #require(context.makeImage())
        let bitmap = NSBitmapImageRep(cgImage: image)
        let edge = try #require(
            bitmap.colorAt(x: Int(Self.band.minX), y: Int(Self.band.midY))
        )
        let inside = try #require(
            bitmap.colorAt(x: Int(Self.band.midX), y: Int(Self.band.midY))
        )
        return (edge, inside)
    }

    private func distance(_ a: NSColor, _ b: NSColor) -> CGFloat {
        guard let lhs = a.usingColorSpace(.deviceRGB), let rhs = b.usingColorSpace(.deviceRGB) else {
            return .greatestFiniteMagnitude
        }
        return abs(lhs.redComponent - rhs.redComponent)
            + abs(lhs.greenComponent - rhs.greenComponent)
            + abs(lhs.blueComponent - rhs.blueComponent)
    }

    @Test func bordersAreDrawnByDefault() throws {
        let styleSheet = sheet(borders: true)
        #expect(styleSheet.inlineCodeBorders)

        let (edge, inside) = try pixels(borders: true)
        // The edge is the stroke, the inside is the fill: they differ.
        #expect(distance(edge, inside) > 0.02, "the edge should not be the fill colour")
        #expect(distance(edge, styleSheet.inlineCodeBackground) > 0.02)
    }

    @Test func theSettingLeavesOnlyTheTint() throws {
        let styleSheet = sheet(borders: false)
        #expect(!styleSheet.inlineCodeBorders)

        let (edge, inside) = try pixels(borders: false)
        // No stroke: the band's edge is the fill, all the way out.
        #expect(distance(edge, inside) < 0.02, "with borders off the edge must be the fill")
        #expect(distance(edge, styleSheet.inlineCodeBackground) < 0.02)
    }

    @Test func theFillIsDrawnInBothCases() throws {
        let (_, on) = try pixels(borders: true)
        let (_, off) = try pixels(borders: false)
        #expect(distance(on, off) < 0.02, "turning the border off must not change the tint")
    }

    @Test func theSheetDefaultsToBorders() {
        let styleSheet = StyleSheet(
            theme: .fallback,
            appearance: NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing()
        )
        #expect(styleSheet.inlineCodeBorders)
    }
}
