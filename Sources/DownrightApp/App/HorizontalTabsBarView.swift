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
            applyStyle()
            chips.forEach { $0.styleSheet = styleSheet }
        }
    }

    var onSelect: ((ObjectIdentifier) -> Void)?
    var onClose: ((ObjectIdentifier) -> Void)?

    private(set) var items: [OpenDocumentsModel.Item] = []
    private var chips: [HorizontalTabChipView] = []

    private let scrollView = NSScrollView()
    private let documentView = FlippedTabsContainer()
    private let stack = NSStackView()
    private let separator = NSView()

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
        ])
        applyStyle()
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel(L10n.tr("Open tabs"))
    }

    required init?(coder: NSCoder) { nil }

    func update(items: [OpenDocumentsModel.Item]) {
        self.items = items
        for chip in chips { chip.removeFromSuperview() }
        chips = []
        for item in items {
            let chip = HorizontalTabChipView(item: item, styleSheet: styleSheet)
            chip.onSelect = { [weak self] id in self?.onSelect?(id) }
            chip.onClose = { [weak self] id in self?.onClose?(id) }
            stack.addArrangedSubview(chip)
            chips.append(chip)
        }
        needsLayout = true
    }

    private func applyStyle() {
        layer?.backgroundColor = styleSheet.surface.cgColor
        separator.layer?.backgroundColor = styleSheet.rule.cgColor
    }
}

private final class FlippedTabsContainer: NSView {
    override var isFlipped: Bool { true }
}

/// One document in the horizontal strip: icon, name, and a close button that
/// appears on hover. Selecting goes through the shared service.
@MainActor
private final class HorizontalTabChipView: NSView {
    let id: ObjectIdentifier
    var styleSheet: StyleSheet { didSet { applyStyle() } }
    var onSelect: ((ObjectIdentifier) -> Void)?
    var onClose: ((ObjectIdentifier) -> Void)?

    private let item: OpenDocumentsModel.Item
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

    override func mouseDown(with event: NSEvent) {
        TabSwitchTrace.noteHorizontalClick(document: id)
        onSelect?(id)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func closeTab(_ sender: Any?) {
        onClose?(id)
    }

    private func applyStyle() {
        if item.isActive {
            layer?.backgroundColor = styleSheet.accent.withAlphaComponent(0.16).cgColor
        } else if isHovered {
            layer?.backgroundColor = styleSheet.text.withAlphaComponent(0.06).cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}
