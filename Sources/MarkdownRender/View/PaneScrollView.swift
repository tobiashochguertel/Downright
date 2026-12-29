import AppKit

/// A scroll view whose vertical scroller can extend above its own frame (or
/// span the full pane height) when fixed chrome — a breadcrumb lane, a sidebar
/// header — reserves space above the scrolling content.
///
/// AppKit clips the scroller to the scroll view's content inset and bounds.
/// The document container keeps its content coordinates unchanged (top is
/// always zero) and asks for `scrollerTopExtension` instead; the sidebar uses
/// full-height tiling with `contentInsets.top`. Both give the scroller a thumb
/// that starts at the top of the pane rather than below the chrome lane.
public final class PaneScrollView: NSScrollView {
    /// Extra distance the vertical scroller extends above the scroll view's
    /// own top edge, in points. Content coordinates and insets are untouched.
    public var scrollerTopExtension: CGFloat = 0 {
        didSet {
            guard abs(oldValue - scrollerTopExtension) > 0.01 else { return }
            tile()
            needsDisplay = true
        }
    }

    public override func tile() {
        super.tile()
        guard let scroller = verticalScroller, !scroller.isHidden else { return }
        let bounds = self.bounds
        guard bounds.height > 0 else { return }
        let frame = scroller.frame
        guard frame.height > 0 else { return }
        let bottomGap = max(0, bounds.height - contentInsets.bottom - frame.maxY)
        var expanded = frame
        expanded.origin.y = -scrollerTopExtension
        expanded.size.height = max(0, bounds.height + scrollerTopExtension - bottomGap)
        if expanded != frame {
            scroller.frame = expanded
            scroller.needsDisplay = true
        }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if !bounds.contains(local),
           let scroller = verticalScroller,
           !scroller.isHidden,
           scroller.frame.contains(local) {
            return scroller
        }
        return super.hitTest(point)
    }
}
