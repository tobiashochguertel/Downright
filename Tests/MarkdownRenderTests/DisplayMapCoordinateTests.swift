import Foundation
import Testing

@testable import MarkdownRender

/// Invariants of the source ↔ TextKit conversion. These are the properties the
/// rest of the renderer assumes but had no test for: monotonicity, bounds and
/// the documented round trips.
@Suite("Display map coordinates")
struct DisplayMapCoordinateTests {
    /// Deterministic so a failing case can be replayed from its seed.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    private func fixture(seed: UInt64) -> (map: DisplayMap, sourceLength: Int, displayLength: Int) {
        var rng = SeededGenerator(state: seed)
        let text = (0..<6)
            .map { "Paragraph \($0) with **bold**, a `code` span and plain words." }
            .joined(separator: "\n")
        let source = text as NSString
        let paragraphs = ParagraphIndex(text: source)

        var substitutions: [DisplaySubstitution] = []
        var cursor = 0
        for index in 0..<paragraphs.starts.count {
            let start = paragraphs.starts[index]
            let end = paragraphs.end(ofParagraphAt: index)
            guard end - start > 10 else { continue }
            cursor = max(cursor, start + 2)
            guard cursor < end - 2 else { continue }
            let location = Int.random(in: cursor..<(end - 2), using: &rng)
            let length = Int.random(in: 1...min(5, end - 2 - location), using: &rng)
            let range = NSRange(location: location, length: length)
            if Bool.random(using: &rng) {
                substitutions.append(.hide(range))
            } else {
                substitutions.append(DisplaySubstitution(
                    sourceRange: range,
                    displayLength: length,
                    replacement: NSAttributedString(string: String(repeating: "x", count: length)),
                    isHidden: true,
                    preservesSourceOffsets: true
                ))
            }
            cursor = range.upperBound + 1
        }

        let map = DisplayMap(paragraphs: paragraphs, substitutions: substitutions)
        return (map, source.length, map.textKitOffset(forSource: source.length))
    }

    @Test(arguments: (1...20).map(UInt64.init))
    func sourceToTextKitIsBoundedAndMonotonic(seed: UInt64) {
        let (map, sourceLength, displayLength) = fixture(seed: seed)
        var previous = -1
        for sourceOffset in 0...sourceLength {
            let textKit = map.textKitOffset(forSource: sourceOffset)
            #expect(textKit >= 0)
            #expect(textKit <= displayLength)
            #expect(textKit >= previous, "a later source offset must never map backwards")
            previous = textKit
            if map.isCanonical(sourceOffset) {
                #expect(map.sourceOffset(forTextKit: textKit) == sourceOffset)
            }
        }
    }

    @Test(arguments: (1...20).map(UInt64.init))
    func textKitToSourceIsBoundedAndStable(seed: UInt64) {
        let (map, sourceLength, displayLength) = fixture(seed: seed)
        for textKit in 0...displayLength {
            let sourceOffset = map.sourceOffset(forTextKit: textKit)
            #expect(sourceOffset >= 0)
            #expect(sourceOffset <= sourceLength)
            // The resolver deliberately steps past hidden runs, so
            // TextKit → source → TextKit is not the identity at the start of a
            // same-length hidden run. Resolving the result again must not
            // drift further, though.
            #expect(
                map.sourceOffset(forTextKit: map.textKitOffset(forSource: sourceOffset)) == sourceOffset,
                "a resolved source offset must be stable under another round trip"
            )
        }
    }

    @Test(arguments: (1...20).map(UInt64.init))
    func rangeConversionStaysInTheDocument(seed: UInt64) {
        var rng = SeededGenerator(state: seed &+ 1_000)
        let (map, sourceLength, _) = fixture(seed: seed)
        for _ in 0..<12 {
            let location = Int.random(in: 0...sourceLength, using: &rng)
            let length = Int.random(in: 0...(sourceLength - location), using: &rng)
            let range = NSRange(location: location, length: length)
            let textKit = map.textKitRange(forSource: range)
            #expect(textKit.location >= 0)
            let back = map.sourceRange(forTextKit: textKit)
            #expect(back.location >= 0)
            #expect(back.upperBound <= sourceLength)
        }
    }
}
