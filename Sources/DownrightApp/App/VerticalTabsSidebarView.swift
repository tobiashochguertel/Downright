import AppKit
import MarkdownRender

/// The structural vertical tab strip. It lists every open document window in
/// open order and mirrors the native tab groups rather than owning them.
@MainActor
final class VerticalTabsSidebarView: NSView {
    var styleSheet: StyleSheet {
        didSet {
            applyStyle()
            rows.forEach { $0.styleSheet = styleSheet }
        }
    }

    var isCollapsed: Bool = false {
        didSet {
            guard isCollapsed != oldValue else { return }
            rows.forEach { $0.isCollapsed = isCollapsed }
            resizeHandle.isHidden = isCollapsed
            needsLayout = true
        }
    }

    /// Expanded width in points. The controller owns the layout constraint and
    /// persistence; a drag only reports the width it produced.
    private(set) var expandedWidth: CGFloat = 220
    /// (width, finished): called while dragging and once more on mouse-up.
    var onWidthChange: ((CGFloat, Bool) -> Void)?

    static let railWidth: CGFloat = 46
    static let minimumExpandedWidth: CGFloat = 160
    static let maximumExpandedWidth: CGFloat = 420
    static func clampedWidth(_ width: CGFloat) -> CGFloat {
        guard width.isFinite else { return 220 }
        return min(maximumExpandedWidth, max(minimumExpandedWidth, width))
    }

    func setExpandedWidth(_ width: CGFloat) {
        expandedWidth = Self.clampedWidth(width)
    }

    var position: VerticalTabsPosition = .left {
        didSet {
            guard position != oldValue else { return }
            updateSeparatorSide()
            needsDisplay = true
        }
    }

    var onSelect: ((ObjectIdentifier) -> Void)?
    /// A row was dropped on another position: (document id, target index).
    var onReorder: ((ObjectIdentifier, Int) -> Void)?
    var onClose: ((ObjectIdentifier) -> Void)?

    private(set) var items: [OpenDocumentsModel.Item] = []
    private var rows: [VerticalTabRowView] = []

    private let scrollView = NSScrollView()
    private let documentView = FlippedSidebarContainer()
    private let stack = NSStackView()
    private let separator = NSView()
    private let resizeHandle = SidebarResizeHandle()
    private var separatorLeading: NSLayoutConstraint!
    private var separatorTrailing: NSLayoutConstraint!
    private var handleLeading: NSLayoutConstraint!
    private var handleTrailing: NSLayoutConstraint!

    var preferredWidth: CGFloat { isCollapsed ? Self.railWidth : expandedWidth }
    var rowCountForTesting: Int { rows.count }

    /// Test seam: a point in the row's leading padding, in window coordinates.
    /// The padding is the one spot no subview covers, so a synthetic click
    /// reaches the row's own `mouseDown`.
    /// The row index a drop at `point` (in this view) lands on.
    func reorderIndex(for point: NSPoint) -> Int? {
        rows.firstIndex { row in
            let frame = row.convert(row.bounds, to: self)
            return point.y >= frame.minY && point.y <= frame.maxY
        }
    }

    private func finishDrag(of row: VerticalTabRowView, at windowPoint: NSPoint) {
        guard let index = reorderIndex(for: convert(windowPoint, from: nil)) else { return }
        onReorder?(row.id, index)
    }

    func rowClickPointForTesting(_ id: ObjectIdentifier) -> NSPoint? {
        guard let row = rows.first(where: { $0.id == id }) else { return nil }
        return row.convert(NSPoint(x: row.bounds.minX + 3, y: row.bounds.midY), to: nil)
    }

    /// Test seam: the row view showing `id`, so a test can prove a click on an
    /// inactive row keeps the clicked view in the hierarchy.
    func rowViewForTesting(_ id: ObjectIdentifier) -> NSView? {
        rows.first(where: { $0.id == id })
    }

    var rowOrderForTesting: [ObjectIdentifier] { rows.map(\.id) }

    init(styleSheet: StyleSheet) {
        self.styleSheet = styleSheet
        super.init(frame: .zero)
        wantsLayer = true

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stack)
        scrollView.documentView = documentView

        separator.wantsLayer = true
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        // A six-point invisible strip over the rule: wide enough to grab, thin
        // enough never to cover a row's text or close button.
        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        resizeHandle.currentWidth = { [weak self] in self?.expandedWidth ?? 220 }
        resizeHandle.onResize = { [weak self] width in
            guard let self else { return }
            let clamped = Self.clampedWidth(width)
            guard clamped != expandedWidth else { return }
            expandedWidth = clamped
            onWidthChange?(clamped, false)
        }
        resizeHandle.onResizeEnded = { [weak self] in
            guard let self else { return }
            onWidthChange?(expandedWidth, true)
        }
        addSubview(resizeHandle)

        separatorLeading = separator.leadingAnchor.constraint(equalTo: leadingAnchor)
        separatorTrailing = separator.trailingAnchor.constraint(equalTo: trailingAnchor)
        handleLeading = resizeHandle.leadingAnchor.constraint(equalTo: leadingAnchor)
        handleTrailing = resizeHandle.trailingAnchor.constraint(equalTo: trailingAnchor)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: documentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),

            separator.widthAnchor.constraint(equalToConstant: 1),
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),

            resizeHandle.widthAnchor.constraint(equalToConstant: 6),
            resizeHandle.topAnchor.constraint(equalTo: topAnchor),
            resizeHandle.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        updateSeparatorSide()
        applyStyle()
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.tr("Open tabs"))
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// Reuses the row view for a document across changes to its title or
    /// active state. Rebuilding every row during a mouse-down destroyed the
    /// view AppKit was still tracking, so selecting an inactive row froze the
    /// window before the click could finish.
    func update(items: [OpenDocumentsModel.Item]) {
        self.items = items
        let existing = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var nextRows: [VerticalTabRowView] = []
        nextRows.reserveCapacity(items.count)
        for item in items {
            if let row = existing[item.id] {
                row.update(item: item)
                nextRows.append(row)
            } else {
                let row = VerticalTabRowView(item: item, styleSheet: styleSheet, collapsed: isCollapsed)
                row.onSelect = { [weak self] id in self?.onSelect?(id) }
                row.onDragEnded = { [weak self] windowPoint in
                    self?.finishDrag(of: row, at: windowPoint)
                }
                row.onClose = { [weak self] id in self?.onClose?(id) }
                nextRows.append(row)
            }
        }
        let retained = Set(nextRows.map(\.id))
        for row in rows where !retained.contains(row.id) {
            row.widthConstraint?.isActive = false
            row.removeFromSuperview()
        }
        for row in nextRows where row.widthConstraint == nil {
            stack.addArrangedSubview(row)
            let width = row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -12)
            width.isActive = true
            row.widthConstraint = width
        }
        let currentOrder = stack.arrangedSubviews
        if currentOrder.count != nextRows.count
            || zip(currentOrder, nextRows).contains(where: { $0 !== $1 })
        {
            for row in nextRows { stack.removeArrangedSubview(row) }
            for (index, row) in nextRows.enumerated() {
                stack.insertArrangedSubview(row, at: index)
            }
        }
        rows = nextRows
        needsLayout = true
    }

    private func applyStyle() {
        layer?.backgroundColor = styleSheet.surface.cgColor
        separator.layer?.backgroundColor = styleSheet.rule.cgColor
    }

    private func updateSeparatorSide() {
        separatorLeading.isActive = false
        separatorTrailing.isActive = false
        handleLeading.isActive = false
        handleTrailing.isActive = false
        if position == .left {
            separatorTrailing.isActive = true
            handleTrailing.isActive = true
        } else {
            separatorLeading.isActive = true
            handleLeading.isActive = true
        }
        resizeHandle.direction = position == .left ? 1 : -1
        resizeHandle.window?.invalidateCursorRects(for: resizeHandle)
    }

#if DEBUG
    /// Test seam: drives the same resize closures a pointer drag uses.
    func dragResizeForTesting(by delta: CGFloat, finished: Bool = true) {
        resizeHandle.dragForTesting(by: delta, finished: finished)
    }
#endif
}

/// The grab strip on the sidebar's inner edge. It owns no width itself; it
/// reports the width a drag would produce and the sidebar clamps and forwards it.
private final class SidebarResizeHandle: NSView {
    var currentWidth: () -> CGFloat = { 0 }
    /// Positive when widening means dragging right (a left sidebar).
    var direction: CGFloat = 1
    var onResize: ((CGFloat) -> Void)?
    var onResizeEnded: (() -> Void)?

    private var startX: CGFloat = 0
    private var startWidth: CGFloat = 0

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        startX = event.locationInWindow.x
        startWidth = currentWidth()
    }

    override func mouseDragged(with event: NSEvent) {
        let delta = (event.locationInWindow.x - startX) * direction
        onResize?(startWidth + delta)
    }

    override func mouseUp(with event: NSEvent) {
        onResizeEnded?()
    }

#if DEBUG
    func dragForTesting(by delta: CGFloat, finished: Bool) {
        onResize?(currentWidth() + delta * direction)
        if finished { onResizeEnded?() }
    }
#endif
}

private final class FlippedSidebarContainer: NSView {
    override var isFlipped: Bool { true }
}

/// One document row: icon, name and folder when expanded; icon only in the
/// rail. Selecting goes through the model so tab groups stay coherent.
@MainActor
private final class VerticalTabRowView: NSView {
    let id: ObjectIdentifier
    var styleSheet: StyleSheet { didSet { applyStyle() } }
    var isCollapsed: Bool = false {
        didSet {
            guard isCollapsed != oldValue else { return }
            textStack.isHidden = isCollapsed
            closeButton.isHidden = isCollapsed || !isHovered
            needsLayout = true
        }
    }
    var onSelect: ((ObjectIdentifier) -> Void)?
    var onClose: ((ObjectIdentifier) -> Void)?

    private(set) var item: OpenDocumentsModel.Item
    var widthConstraint: NSLayoutConstraint?
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let textStack = NSStackView()
    private let closeButton: NSButton
    private var trackingArea: NSTrackingArea?
    private var isHovered = false {
        didSet {
            guard isHovered != oldValue else { return }
            closeButton.isHidden = isCollapsed || !isHovered
            applyStyle()
        }
    }

    init(item: OpenDocumentsModel.Item, styleSheet: StyleSheet, collapsed: Bool) {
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
        layer?.cornerRadius = 7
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

        subtitleLabel.stringValue = item.subtitle
        subtitleLabel.font = .systemFont(ofSize: 10)
        subtitleLabel.lineBreakMode = .byTruncatingMiddle
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.textColor = styleSheet.textFaint
        subtitleLabel.isHidden = item.subtitle.isEmpty

        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.detachesHiddenViews = true
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(subtitleLabel)

        closeButton.isBordered = false
        closeButton.imagePosition = .imageOnly
        closeButton.contentTintColor = styleSheet.textSecondary
        closeButton.target = self
        closeButton.action = #selector(closeTab(_:))
        closeButton.toolTip = L10n.tr("Close Tab")
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.isHidden = true

        addSubview(iconView)
        addSubview(textStack)
        addSubview(closeButton)

        let expandedHeight: CGFloat = 44
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: expandedHeight),
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 9),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -4),

            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
            closeButton.heightAnchor.constraint(equalToConstant: 18),
        ])

        isCollapsed = collapsed
        applyStyle()
        setAccessibilityRole(.button)
        setAccessibilityLabel(
            item.subtitle.isEmpty ? item.title : "\(item.title), \(item.subtitle)"
        )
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
        subtitleLabel.stringValue = newItem.subtitle
        subtitleLabel.isHidden = newItem.subtitle.isEmpty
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

    /// A drag moves the row; it is only a drag once the pointer has travelled,
    /// so a click still selects immediately.
    private var dragOrigin: NSPoint?
    private var isDraggingTab = false
    var onDragEnded: ((NSPoint) -> Void)?

    override func mouseDown(with event: NSEvent) {
        // The click is the start of a switch measurement; the service finishes
        // it when the target window is key.
        TabSwitchTrace.noteVerticalClick(document: id)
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
        subtitleLabel.textColor = styleSheet.textFaint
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
