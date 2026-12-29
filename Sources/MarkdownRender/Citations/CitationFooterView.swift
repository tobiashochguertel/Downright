import AppKit
import MarkdownCore

/// A presentation-only reference list drawn below the document's text view.
/// The source bytes are untouched; the view scrolls as a child of the text
/// view and passes all mouse events through to the editor above it.
final class CitationFooterView: NSView {
    private struct EntryLayout {
        var key: String
        var attributed: NSAttributedString
        var frame: CGRect
    }

    private var configuredResolution: CitationResolution?
    private var configuredStyleToken: Int = -1
    private var configuredWidth: CGFloat = -1
    private var heading = NSAttributedString()
    private var headingHeight: CGFloat = 0
    private var ruleY: CGFloat = 0
    private var entryLayouts: [EntryLayout] = []
    private var totalHeight: CGFloat = 0

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    /// The reference list is decoration, never a second hit-test surface.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    @discardableResult
    func configure(
        resolution: CitationResolution?,
        styleSheet: StyleSheet,
        width: CGFloat
    ) -> CGFloat {
        let token = StyleToken.of(styleSheet)
        guard let resolution, !resolution.entries.isEmpty, width > 1 else {
            clear()
            return 0
        }
        if configuredResolution == resolution,
           configuredStyleToken == token,
           abs(configuredWidth - width) < 0.5 {
            return totalHeight
        }
        configuredResolution = resolution
        configuredStyleToken = token
        configuredWidth = width

        let headingAttributes: [NSAttributedString.Key: Any] = [
            .font: styleSheet.headingFont(level: 2),
            .foregroundColor: styleSheet.headingColor(level: 2),
        ]
        heading = NSAttributedString(string: "References", attributes: headingAttributes)
        let headingBounds = heading.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        headingHeight = max(styleSheet.lineHeight, ceil(headingBounds.height))
        ruleY = headingHeight + 7
        let entriesStart = ruleY + 15

        let body = styleSheet.bodyFont()
        let font = body.withSize(max(10, body.pointSize * 0.94))
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = max(1, styleSheet.lineHeight * 0.12)
        paragraph.headIndent = 26
        paragraph.firstLineHeadIndent = 0
        paragraph.tailIndent = 0
        paragraph.paragraphSpacing = 0
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: styleSheet.text,
            .paragraphStyle: paragraph,
        ]

        var layouts: [EntryLayout] = []
        layouts.reserveCapacity(resolution.entries.count)
        var y = entriesStart
        let entryGap = max(8, styleSheet.lineHeight * 0.45)
        for entry in resolution.entries {
            let text = NSAttributedString(string: entry.text, attributes: attributes)
            let bounds = text.boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            )
            let height = max(styleSheet.lineHeight, ceil(bounds.height))
            layouts.append(EntryLayout(
                key: entry.key,
                attributed: text,
                frame: CGRect(x: 0, y: y, width: width, height: height)
            ))
            y += height + entryGap
        }
        entryLayouts = layouts
        totalHeight = max(0, y - entryGap + 6)
        needsDisplay = true
        return totalHeight
    }

    private func clear() {
        configuredResolution = nil
        configuredStyleToken = -1
        configuredWidth = -1
        heading = NSAttributedString()
        headingHeight = 0
        ruleY = 0
        entryLayouts = []
        totalHeight = 0
        needsDisplay = true
    }

    func rect(forKey key: String) -> CGRect? {
        entryLayouts.first { $0.key == key }?.frame
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !entryLayouts.isEmpty else { return }
        let width = bounds.width
        heading.draw(
            with: CGRect(x: 0, y: 0, width: width, height: headingHeight),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        if let context = NSGraphicsContext.current?.cgContext {
            context.fillRect(
                CGRect(x: 0, y: ruleY, width: width, height: 1),
                color: (textViewStyleSheet()?.rule ?? NSColor.separatorColor).withAlphaComponent(0.55)
            )
        }
        for layout in entryLayouts {
            let frame = layout.frame
            guard frame.maxY >= dirtyRect.minY, frame.minY <= dirtyRect.maxY else { continue }
            layout.attributed.draw(
                with: frame,
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            )
        }
    }

    private weak var ownerTextView: MarkdownTextView?
    func attach(to textView: MarkdownTextView) {
        ownerTextView = textView
    }
    private func textViewStyleSheet() -> StyleSheet? {
        ownerTextView?.styleSheet
    }
}
