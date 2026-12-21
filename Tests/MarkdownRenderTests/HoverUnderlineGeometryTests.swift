import AppKit
import Foundation
import Testing

@testable import MarkdownRender

/// The hover underline is drawn in a flipped view: `minY` is the top of the
/// line, so its position must come from TextKit's baseline, not from `minY`.
@Suite("Hover underline geometry")
struct HoverUnderlineGeometryTests {
    @Test(arguments: [CGFloat(14), 18, 24, 32])
    func theLineSitsBelowTheBaselineAndInsideTheSegment(height: CGFloat) {
        let segment = CGRect(x: 0, y: 0, width: 200, height: height)
        let baseline = height * 0.75

        let y = HoverUnderlineGeometry.lineY(segment: segment, baseline: baseline)

        #expect(y > segment.minY + baseline, "the underline must be below the baseline")
        #expect(y <= segment.maxY, "the underline must stay inside the line segment")
    }

    @Test func aTightSegmentClampsToItsBottomEdge() {
        let segment = CGRect(x: 0, y: 0, width: 100, height: 12)

        let y = HoverUnderlineGeometry.lineY(segment: segment, baseline: 11.5)

        #expect(y <= segment.maxY)
        #expect(y >= segment.minY + 11.5)
    }
}
