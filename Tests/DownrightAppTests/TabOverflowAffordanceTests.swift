import AppKit
import Testing

@testable import DownrightApp

/// A long strip says there is more of it, and keeps the active chip in sight.
///
/// The strip scrolls, which used to be the only hint: with twenty documents the
/// chips past the edge simply were not there, and nothing said so.
@Suite(.serialized)
@MainActor
struct TabOverflowAffordanceTests {
    private func item(_ index: Int, active: Bool = false) -> OpenDocumentsModel.Item {
        OpenDocumentsModel.Item(
            id: ObjectIdentifier(NSObject()),
            title: "Document \(index) with a long enough name",
            subtitle: "",
            url: nil,
            isActive: active
        )
    }

    private func strip(count: Int, activeIndex: Int = 0, width: CGFloat) -> (HorizontalTabsBarView, [OpenDocumentsModel.Item]) {
        let bar = HorizontalTabsBarView(styleSheet: .current)
        bar.frame = NSRect(x: 0, y: 0, width: width, height: 32)
        let items = (0..<count).map { item($0, active: $0 == activeIndex) }
        bar.update(items: items)
        bar.layoutSubtreeIfNeeded()
        return (bar, items)
    }

    @Test func aStripThatFitsShowsNoEdgeShade() {
        let (bar, _) = strip(count: 2, width: 900)
        let fades = bar.overflowFadesForTesting
        #expect(!fades.leading && !fades.trailing, "nothing is hidden, so nothing is shaded")
    }

    @Test func aStripThatOverflowsShadesTheForwardEdge() {
        let (bar, _) = strip(count: 20, width: 420)
        let fades = bar.overflowFadesForTesting
        #expect(fades.trailing, "there is more to the right")
        #expect(!fades.leading, "the strip starts at the first chip")
    }

    @Test func theActiveChipIsScrolledIntoView() {
        // Active last, in a strip that cannot show them all.
        let (bar, items) = strip(count: 20, activeIndex: 19, width: 420)
        bar.layoutSubtreeIfNeeded()

        let frame = bar.chipFrameInClipForTesting?(items[19].id) ?? .zero
        let visible = bar.bounds
        #expect(frame.width > 0, "the chip exists")
        #expect(visible.intersects(frame), "the active chip must be on screen, not scrolled past")
    }

    @Test func aChipThatIsAlreadyVisibleIsNotScrolled() {
        let (bar, items) = strip(count: 3, activeIndex: 1, width: 900)
        let before = bar.chipFrameInClipForTesting?(items[1].id) ?? .zero
        bar.layoutSubtreeIfNeeded()
        let after = bar.chipFrameInClipForTesting?(items[1].id) ?? .zero
        #expect(before == after, "a visible chip is left where it is")
    }
}
