import AppKit
import MarkdownRender

/// The horizontal tab surface: the same documents the vertical sidebar lists,
/// drawn as a strip above the editor.
///
/// It is our own view, not AppKit's window tab bar. Window tabs belong to
/// windows (workspaces); documents live inside one window and must not create
/// a per-document window or a native strip.
@MainActor
final class HorizontalTabsBarView: NSView {
    var styleSheet: StyleSheet {
        didSet {
            guard styleSheet != oldValue else { return }
            applyStyle()
            chips.forEach { $0.styleSheet = styleSheet }
        }
    }

    var onSelect: ((ObjectIdentifier) -> Void)?
    var onClose: ((ObjectIdentifier) -> Void)?
    /// A chip was dropped on another position: (document id, target index).
    var onReorder: ((ObjectIdentifier, Int) -> Void)?

    private(set) var items: [OpenDocumentsModel.Item] = []
    private var chips: [HorizontalTabChipView] = []

    private let scrollView = NSScrollView()
    private let documentView = FlippedTabsContainer()
    private let stack = NSStackView()
    private let separator = NSView()
    private let leadingFade = GradientFadeView()
    private let trailingFade = GradientFadeView()
    /// Guards the scroll-to-active pass: scrolling inside `layout()` re-enters
    /// layout, and the second pass has nothing left to do.
    private var isScrollingActive = false

    var chipCountForTesting: Int { chips.count }

    /// Test seam: a point in the chip's leading padding, in window coordinates.
    func chipClickPointForTesting(_ id: ObjectIdentifier) -> NSPoint? {
        guard let chip = chips.first(where: { $0.id == id }) else { return nil }
        return chip.convert(NSPoint(x: chip.bounds.minX + 3, y: chip.bounds.midY), to: nil)
    }

    init(styleSheet: StyleSheet) {
        self.styleSheet = styleSheet
        super.init(frame: .zero)
        wantsLayer = true

        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 2, left: 8, bottom: 2, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stack)
        scrollView.documentView = documentView

        separator.wantsLayer = true
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        // The strip scrolls, so a chip past the edge is simply gone. A shade at
        // the edge is the only thing that says "there is more over there".
        for fade in [leadingFade, trailingFade] {
            fade.wantsLayer = true
            fade.translatesAutoresizingMaskIntoConstraints = false
            fade.isHidden = true
            addSubview(fade)
        }

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: separator.topAnchor),

            // The scroll content is as wide as its chips, never clamped to the
            // clip: pinning it to the clip made the strip's width a required
            // minimum, and AppKit widened the window to satisfy it.
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor),
            stack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: documentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),

            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),

            leadingFade.leadingAnchor.constraint(equalTo: leadingAnchor),
            leadingFade.topAnchor.constraint(equalTo: topAnchor),
            leadingFade.bottomAnchor.constraint(equalTo: separator.topAnchor),
            leadingFade.widthAnchor.constraint(equalToConstant: 22),
            trailingFade.trailingAnchor.constraint(equalTo: trailingAnchor),
            trailingFade.topAnchor.constraint(equalTo: topAnchor),
            trailingFade.bottomAnchor.constraint(equalTo: separator.topAnchor),
            trailingFade.widthAnchor.constraint(equalToConstant: 22),
        ])
        applyStyle()
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel(L10n.tr("Open tabs"))
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        for fade in [leadingFade, trailingFade] {
            fade.gradient?.frame = fade.bounds
        }
        updateOverflowFades()
        scrollActiveChipIntoView()
    }

    /// A shade on whichever edge has content beyond it. Both hidden when the
    /// chips fit, which is the common case.
    private func updateOverflowFades() {
        let clip = scrollView.contentView.bounds
        let content = documentView.frame.width
        let overflow = content - clip.width
        let showsLeading = clip.minX > 0.5 && overflow > 0.5
        let showsTrailing = clip.maxX < content - 0.5 && overflow > 0.5
        leadingFade.isHidden = !showsLeading
        trailingFade.isHidden = !showsTrailing
    }

    /// Scrolls the active chip into the strip. Selecting a document from the
    /// palette, a link or the sidebar must not leave its chip out of sight.
    private func scrollActiveChipIntoView() {
        guard !isScrollingActive, let chip = chips.first(where: { $0.item.isActive }) else { return }
        let visible = scrollView.contentView.bounds
        let frame = chip.convert(chip.bounds, to: documentView)
        guard !visible.contains(frame) else { return }
        isScrollingActive = true
        defer { isScrollingActive = false }
        let target = frame.insetBy(dx: -8, dy: 0)
        documentView.scrollToVisible(target)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    var overflowFadesForTesting: (leading: Bool, trailing: Bool) {
        (!leadingFade.isHidden, !trailingFade.isHidden)
    }

    var chipFrameInClipForTesting: ((ObjectIdentifier) -> CGRect)? {
        { [weak self] id in
            guard let self, let chip = chips.first(where: { $0.id == id }) else { return .zero }
            return chip.convert(chip.bounds, to: scrollView.contentView)
        }
    }

    /// Test seam: the chip view showing `id`, so a click can prove the view
    /// stays in the hierarchy while activation changes its active state.
    func chipViewForTesting(_ id: ObjectIdentifier) -> NSView? {
        chips.first(where: { $0.id == id })
    }

    var chipOrderForTesting: [ObjectIdentifier] { chips.map(\.id) }

    /// Reuses chips across title and active-state changes. A rebuild during
    /// the mouse-down that caused the switch removed the chip AppKit was
    /// tracking and could freeze the click.
    func update(items: [OpenDocumentsModel.Item]) {
        self.items = items
        let existing = Dictionary(chips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var nextChips: [HorizontalTabChipView] = []
        nextChips.reserveCapacity(items.count)
        for item in items {
            if let chip = existing[item.id] {
                chip.update(item: item)
                nextChips.append(chip)
            } else {
                let chip = HorizontalTabChipView(item: item, styleSheet: styleSheet)
                chip.onSelect = { [weak self] id in self?.onSelect?(id) }
                chip.onClose = { [weak self] id in self?.onClose?(id) }
                chip.onDragEnded = { [weak self] windowPoint in
                    self?.finishDrag(of: chip, at: windowPoint)
                }
                stack.addArrangedSubview(chip)
                nextChips.append(chip)
            }
        }
        let retained = Set(nextChips.map(\.id))
        for chip in chips where !retained.contains(chip.id) {
            chip.removeFromSuperview()
        }
        let currentOrder = stack.arrangedSubviews
        if currentOrder.count != nextChips.count
            || zip(currentOrder, nextChips).contains(where: { $0 !== $1 })
        {
            for chip in nextChips { stack.removeArrangedSubview(chip) }
            for (index, chip) in nextChips.enumerated() {
                stack.insertArrangedSubview(chip, at: index)
            }
        }
        chips = nextChips
        needsLayout = true
    }

    /// The chip index a drop at `point` (in this view) lands on.
    func reorderIndex(for point: NSPoint) -> Int? {
        chips.firstIndex { chip in
            let frame = chip.convert(chip.bounds, to: self)
            return point.x >= frame.minX && point.x <= frame.maxX
        }
    }

    private func finishDrag(of chip: HorizontalTabChipView, at windowPoint: NSPoint) {
        guard let index = reorderIndex(for: convert(windowPoint, from: nil)) else { return }
        onReorder?(chip.id, index)
    }

    private func applyStyle() {
        layer?.backgroundColor = styleSheet.surface.cgColor
        separator.layer?.backgroundColor = styleSheet.rule.cgColor
        leadingFade.layer?.backgroundColor = NSColor.clear.cgColor
        trailingFade.layer?.backgroundColor = NSColor.clear.cgColor
        configureFade(leadingFade, fromLeading: true)
        configureFade(trailingFade, fromLeading: false)
    }

    /// A gradient from the strip's own surface to nothing, over the chip below.
    private func configureFade(_ view: GradientFadeView, fromLeading: Bool) {
        guard let gradient = view.gradient else { return }
        gradient.colors = [
            styleSheet.surface.cgColor,
            styleSheet.surface.withAlphaComponent(0).cgColor,
        ]
        gradient.startPoint = CGPoint(x: fromLeading ? 0 : 1, y: 0.5)
        gradient.endPoint = CGPoint(x: fromLeading ? 1 : 0, y: 0.5)
    }
}

private final class FlippedTabsContainer: NSView {
    override var isFlipped: Bool { true }
}

/// A layer-backed view whose backing layer is a gradient, so an edge shade is
/// one layer property rather than a drawn path that has to be invalidated.
private final class GradientFadeView: NSView {
    var gradient: CAGradientLayer? { layer as? CAGradientLayer }

    override func makeBackingLayer() -> CALayer { CAGradientLayer() }
}

/// One document in the horizontal strip: icon, name, and a close button that
/// appears on hover. Selecting goes through the shared service.
@MainActor
private final class HorizontalTabChipView: NSView {
    let id: ObjectIdentifier
    var styleSheet: StyleSheet { didSet { applyStyle() } }
    var onSelect: ((ObjectIdentifier) -> Void)?
    var onClose: ((ObjectIdentifier) -> Void)?
    /// A chip was dropped on another position: (document id, target index).
    var onReorder: ((ObjectIdentifier, Int) -> Void)?

    private(set) var item: OpenDocumentsModel.Item
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let closeButton: NSButton
    private var trackingArea: NSTrackingArea?
    private var isHovered = false {
        didSet {
            guard isHovered != oldValue else { return }
            closeButton.isHidden = !isHovered
            applyStyle()
        }
    }

    init(item: OpenDocumentsModel.Item, styleSheet: StyleSheet) {
        self.id = item.id
        self.item = item
        self.styleSheet = styleSheet
        closeButton = NSButton(
            image: NSImage(systemSymbolName: "xmark", accessibilityDescription: L10n.tr("Close Tab"))
                ?? NSImage(),
            target: nil,
            action: nil
        )
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous

        iconView.image = item.url.map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = item.title
        titleLabel.font = .systemFont(ofSize: 12, weight: item.isActive ? .semibold : .regular)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.maximumNumberOfLines = 1
        titleLabel.textColor = styleSheet.text
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        closeButton.isBordered = false
        closeButton.imagePosition = .imageOnly
        closeButton.contentTintColor = styleSheet.textSecondary
        closeButton.target = self
        closeButton.action = #selector(closeTab(_:))
        closeButton.toolTip = L10n.tr("Close Tab")
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.isHidden = true

        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(closeButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 26),
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 14),
            iconView.heightAnchor.constraint(equalToConstant: 14),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -4),
            titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 200),

            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 14),
            closeButton.heightAnchor.constraint(equalToConstant: 14),
        ])

        applyStyle()
        setAccessibilityRole(.button)
        setAccessibilityLabel(item.subtitle.isEmpty ? item.title : "\(item.title), \(item.subtitle)")
        toolTip = item.url?.path ?? item.title
    }

    required init?(coder: NSCoder) { nil }

    func update(item newItem: OpenDocumentsModel.Item) {
        guard newItem != item else { return }
        let previous = item
        item = newItem
        titleLabel.stringValue = newItem.title
        if previous.isActive != newItem.isActive {
            titleLabel.font = .systemFont(
                ofSize: 12, weight: newItem.isActive ? .semibold : .regular
            )
        }
        if previous.url != newItem.url {
            iconView.image = newItem.url.map { NSWorkspace.shared.icon(forFile: $0.path) }
                ?? NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
        }
        setAccessibilityLabel(
            newItem.subtitle.isEmpty
                ? newItem.title
                : "\(newItem.title), \(newItem.subtitle)"
        )
        toolTip = newItem.url?.path ?? newItem.title
        if previous.isActive != newItem.isActive { applyStyle() }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    /// A drag moves the tab; it is only a drag once the pointer has travelled,
    /// so a click still selects immediately.
    private var dragOrigin: NSPoint?
    private var isDraggingTab = false
    var onDragEnded: ((NSPoint) -> Void)?

    override func mouseDown(with event: NSEvent) {
        TabSwitchTrace.noteHorizontalClick(document: id)
        onSelect?(id)
        dragOrigin = event.locationInWindow
        isDraggingTab = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isDraggingTab, let origin = dragOrigin else { return }
        if hypot(event.locationInWindow.x - origin.x, event.locationInWindow.y - origin.y) > 4 {
            isDraggingTab = true
            NSCursor.closedHand.push()
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isDraggingTab {
            NSCursor.pop()
            onDragEnded?(event.locationInWindow)
        }
        dragOrigin = nil
        isDraggingTab = false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func closeTab(_ sender: Any?) {
        onClose?(id)
    }

    private func applyStyle() {
        titleLabel.textColor = styleSheet.text
        closeButton.contentTintColor = styleSheet.textSecondary
        if item.isActive {
            layer?.backgroundColor = styleSheet.accent.withAlphaComponent(0.16).cgColor
        } else if isHovered {
            layer?.backgroundColor = styleSheet.text.withAlphaComponent(0.06).cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}
