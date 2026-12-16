import AppKit

/// The tinted band behind an inline code span (§11.3).
///
/// A pill is a *behind the glyphs* effect, so the only geometry that can be
/// right for it is the geometry TextKit used to place those glyphs.  This is
/// therefore measured from the fragment's own line fragments, at draw time, in
/// the fragment's own drawing space — never from an absolute rectangle looked
/// up by source range and remembered.
///
/// Two whole classes of defect fall out of that choice rather than being
/// defended against:
///
///   * **Stale geometry.**  An absolute rectangle is only valid against the
///     layout it was measured in, and TextKit 2 relays out constantly — lazily
///     resolving estimates, reflowing an edited paragraph, re-measuring an
///     object.  The pill then stayed painted where the text used to be while
///     the span on screen had none.  A line fragment cannot be stale: it is
///     handed to `draw(at:in:)` by the pass that is drawing it.
///
///   * **Pills with no text under them.**  The runs a fragment draws itself —
///     a table's cells, a diagram, a collapsed block — never reach this code,
///     because those fragments suppress their glyphs and never ask for pills.
///     Hidden syntax is likewise absent from the element's display string, so
///     there is nothing to enumerate over it.
extension NSTextLayoutFragment {

    /// Horizontal air on each side of the code run, when no style sheet is at
    /// hand (measurement in tests). The drawn value comes from the typography
    /// setting, `StyleSheet.inlineCodePadding`.
    ///
    /// The pill is measured from the glyphs, so this is the whole of the gap
    /// between a code word and the space that follows it: at 3pt the adjacent
    /// word sat against the box. 5pt separates the two without turning a short
    /// span into a wide lozenge.
    static let inlineCodePillPadX: CGFloat = 5

    /// The widest a pill can overhang its glyphs, so a fragment's drawing
    /// surface can be widened by it whatever the setting says.
    static let inlineCodePillMaxPadX: CGFloat = 12


    /// Bands for every `.drInlineCode` run this fragment lays out, one per
    /// visual line, in the fragment's own drawing space anchored at `point`.
    ///
    /// `textOffset` is the vertical offset the fragment draws its glyphs at —
    /// `DownrightFragment` shifts them down by its top padding — so the band
    /// travels with the text rather than with the fragment box.
    func inlineCodePillBands(
        at point: CGPoint,
        textOffset: CGFloat = 0,
        padX: CGFloat = NSTextLayoutFragment.inlineCodePillPadX
    ) -> [CGRect] {
        var bands: [CGRect] = []
        for line in textLineFragments {
            let string = line.attributedString
            let lineRange = NSIntersectionRange(
                line.characterRange,
                NSRange(location: 0, length: string.length)
            )
            guard lineRange.length > 0 else { continue }
            let bounds = line.typographicBounds
            string.enumerateAttribute(.drInlineCode, in: lineRange) { value, range, _ in
                guard value != nil else { return }
                // TextKit reports the first glyph after a kerned neighbour half
                // a kern early; the lead metadata records the kerning we put
                // on the preceding source character so the band starts at the
                // real glyph edge. The trailing edge includes the trailing kern
                // on the last code glyph, so subtract it to get the glyph end.
                let leadCorrection = inlineCodeLeadCorrection(
                    in: string, before: range.location, lineRange: lineRange
                )
                let trailPad = CGFloat(
                    (string.attribute(
                        .drInlineCodeTrail, at: range.upperBound - 1, effectiveRange: nil
                    ) as? NSNumber)?.doubleValue ?? 0
                )
                let leading = line.locationForCharacter(at: range.location).x + leadCorrection
                let trailing = line.trailingEdge(
                    after: range.upperBound, past: leading, in: lineRange, bounds: bounds
                ) - trailPad / 2
                guard trailing > leading else { return }
                // Draw the pill around the inline-code glyphs, not the full
                // paragraph line box. The line box includes leading for the
                // body face, which made every code word sit in a tall slab
                // unrelated to its own glyph height. Measure the code font's
                // ascent and descent from the line's baseline, add a small
                // vertical pad, and clamp to the line box so adjacent lines
                // never paint over one another. The x extents already include
                // the layout air reserved by DecorationEngine's marker kern.
                let font = string.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
                let localBaseline = line.locationForCharacter(at: range.location).y
                let baseline = bounds.minY + localBaseline
                let glyphTop = baseline - (font?.ascender ?? (bounds.maxY - baseline))
                let glyphBottom = baseline - (font?.descender ?? (bounds.minY - baseline))
                let verticalPad = RenderMetrics.inlineCodePillPadY
                let minY = max(bounds.minY, glyphTop - verticalPad)
                let maxY = min(bounds.maxY, glyphBottom + verticalPad)
                bands.append(CGRect(
                    x: point.x + leading - padX,
                    y: point.y + minY + textOffset,
                    width: trailing - leading + padX * 2,
                    height: max(1, maxY - minY)
                ))
            }
        }
        return bands
    }

    /// Half of the kerning placed on the source character before an inline
    /// code span, which TextKit omits from the first glyph's reported offset.
    /// Walking back over the zero-width hidden marker joiners finds that
    /// character in the same line; absent metadata means no correction.
    private func inlineCodeLeadCorrection(
        in string: NSAttributedString, before location: Int, lineRange: NSRange
    ) -> CGFloat {
        var index = location - 1
        let ns = string.string as NSString
        while index >= lineRange.location && index < ns.length {
            if ns.character(at: index) == 0x2060 {
                index -= 1
                continue
            }
            guard let number = string.attribute(
                .drInlineCodeLead, at: index, effectiveRange: nil
            ) as? NSNumber else { return 0 }
            return CGFloat(number.doubleValue) / 2
        }
        return 0
    }

    /// One box per invisible character this fragment lays out, in the same
    /// drawing space as the pills and for the same reason: measured from the
    /// line that is being drawn, a mark cannot land on a line that has moved.
    ///
    /// The `.drInvisible` attribute is only on the text while the setting is
    /// on, so its presence is the whole gate.
    func invisibleMarkBoxes(at point: CGPoint, textOffset: CGFloat = 0) -> [(box: CGRect, isTab: Bool)] {
        var boxes: [(CGRect, Bool)] = []
        for line in textLineFragments {
            let string = line.attributedString
            let lineRange = NSIntersectionRange(
                line.characterRange,
                NSRange(location: 0, length: string.length)
            )
            guard lineRange.length > 0 else { continue }
            let text = string.string as NSString
            let bounds = line.typographicBounds
            string.enumerateAttribute(.drInvisible, in: lineRange) { value, range, _ in
                guard value != nil else { return }
                for index in range.location..<range.upperBound {
                    let leading = line.locationForCharacter(at: index).x
                    let trailing = line.trailingEdge(
                        after: index + 1, past: leading, in: lineRange, bounds: bounds
                    )
                    guard trailing > leading else { continue }
                    boxes.append((
                        CGRect(
                            x: point.x + leading,
                            y: point.y + bounds.minY + textOffset,
                            width: trailing - leading,
                            height: bounds.height
                        ),
                        text.character(at: index) == 0x09
                    ))
                }
            }
        }
        return boxes
    }

    /// A dot for a space, a small arrow for a tab.
    func drawInvisibleMarks(
        at point: CGPoint,
        textOffset: CGFloat = 0,
        styleSheet: StyleSheet,
        in cg: CGContext
    ) {
        let boxes = invisibleMarkBoxes(at: point, textOffset: textOffset)
        guard !boxes.isEmpty else { return }
        cg.saveGState()
        cg.setStrokeColor(styleSheet.textFaint.cgColor)
        cg.setFillColor(styleSheet.textFaint.cgColor)
        cg.setLineWidth(1)
        for (box, isTab) in boxes {
            let middle = CGPoint(x: box.midX, y: box.midY)
            if isTab {
                cg.move(to: CGPoint(x: box.minX, y: middle.y))
                cg.addLine(to: CGPoint(x: box.maxX, y: middle.y))
                cg.addLine(to: CGPoint(x: box.maxX - 3, y: middle.y - 2))
                cg.move(to: CGPoint(x: box.maxX, y: middle.y))
                cg.addLine(to: CGPoint(x: box.maxX - 3, y: middle.y + 2))
                cg.strokePath()
            } else {
                cg.fillEllipse(in: CGRect(x: middle.x - 1, y: middle.y - 1, width: 2, height: 2))
            }
        }
        cg.restoreGState()
    }

    /// Paints those bands.  Called from the fragment's own `draw(at:in:)`
    /// before the glyphs, so the tint sits behind the code and moves with it.
    func drawInlineCodePills(
        at point: CGPoint,
        textOffset: CGFloat = 0,
        styleSheet: StyleSheet,
        suppress: Bool = false,
        in cg: CGContext
    ) {
        // A selected paragraph is already marked by the selection fill. Drawing
        // the pill over it stacks a rounded box on the highlight, which is what
        // made a selected code word look like a box inside the text.
        guard styleSheet.inlineCodeBackgroundEnabled, !suppress else { return }
        let bands = inlineCodePillBands(
            at: point, textOffset: textOffset, padX: styleSheet.inlineCodePadding
        )
        guard !bands.isEmpty else { return }
        cg.saveGState()
        for band in bands {
            Self.drawInlineCodeBand(band, styleSheet: styleSheet, in: cg)
        }
        cg.restoreGState()
    }

    /// Paints one band: the fill, plus the hairline edge when the theme asks
    /// for it.
    ///
    /// On a dark ground the fill alone is a faint smudge that has to be pushed
    /// brighter to read at all, and pushed brighter it turns into a slab; a 1px
    /// edge lets the fill stay quiet and still bound the span. That is why the
    /// edge is the default — and why it is a setting rather than a constant,
    /// since some readers find the fill on its own easier to read through.
    static func drawInlineCodeBand(
        _ band: CGRect,
        styleSheet: StyleSheet,
        in cg: CGContext
    ) {
        guard styleSheet.inlineCodeBackgroundEnabled else { return }
        let path = CGPath(
            roundedRect: band.insetBy(dx: 0.5, dy: 0.5),
            cornerWidth: RenderMetrics.inlineCodeCornerRadius,
            cornerHeight: RenderMetrics.inlineCodeCornerRadius,
            transform: nil
        )
        cg.setFillColor(styleSheet.inlineCodeBackground.cgColor)
        cg.addPath(path)
        cg.fillPath()
        guard styleSheet.inlineCodeBorders else { return }
        cg.setStrokeColor(styleSheet.codeRule.withAlphaComponent(0.5).cgColor)
        cg.setLineWidth(1)
        cg.addPath(path)
        cg.strokePath()
    }
}

extension NSTextLineFragment {
    /// Where the run ending at `index` stops, in the line's own x.
    ///
    /// The obvious answer — the location of the character after the run — is
    /// wrong at the end of a line.  Hidden Markdown syntax is present in the
    /// display string as zero-width joiners, and the *last* one on a line
    /// reports x = 0 rather than the line's right edge.  A closing backtick is
    /// exactly that character, so every code span that ended its line measured
    /// as zero width and its pill silently vanished — `Scripts/bundle-app.sh`
    /// on a list line of its own, or a span that ends a sentence.
    ///
    /// So step past any such character to the first one that really is to the
    /// right, and fall back to the line's own right edge, which is where a run
    /// that reaches the end of the line ends anyway.
    func trailingEdge(
        after index: Int, past leading: CGFloat, in lineRange: NSRange, bounds: CGRect
    ) -> CGFloat {
        var probe = index
        while probe <= lineRange.upperBound {
            let x = locationForCharacter(at: probe).x
            if x > leading { return min(x, bounds.maxX) }
            probe += 1
        }
        return bounds.maxX
    }
}
