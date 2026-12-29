import AppKit

/// A scroll view whose vertical scroller spans the full pane height even when
/// `contentInsets` reserves top or bottom room for fixed chrome (a breadcrumb
/// lane, a sidebar header, or an action strip).
///
/// AppKit's default tiling also insets the scrollers by `contentInsets`, which
/// leaves the scroller thumb starting below the reserved lane — visibly short
/// of the top of the pane. The content still begins after the inset; only the
/// scroller's frame is extended to the pane edges here.
public final class PaneScrollView: NSScrollView {
    public override func tile() {
        super.tile()
        guard let scroller = verticalScroller, !scroller.isHidden else { return }
        let bounds = self.bounds
        guard bounds.height > 0 else { return }
        let frame = scroller.frame
        guard frame.height > 0 else { return }
        // AppKit keeps a small style-specific bottom gap (zero for legacy
        // scrollers, a few points for overlay). Preserve that gap while
        // removing the content-inset offsets from both pane edges.
        let bottomGap = max(0, bounds.height - contentInsets.bottom - frame.maxY)
        var expanded = frame
        expanded.origin.y = 0
        expanded.size.height = max(0, bounds.height - bottomGap)
        if expanded != frame {
            scroller.frame = expanded
            scroller.needsDisplay = true
        }
    }
}
