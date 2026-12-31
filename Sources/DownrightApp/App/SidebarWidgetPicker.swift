import AppKit
import MarkdownRender

/// The centered empty-state affordance shown when an expanded sidebar has no
/// widgets. Its button opens the widget picker for that sidebar side.
@MainActor
final class SidebarWidgetEmptyStateView: NSView {
    var styleSheet: StyleSheet {
        didSet { applyStyle() }
    }

    var onAddWidget: (() -> Void)?
    let addButton = NSButton()

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: L10n.tr("No widgets yet"))
    private let detailLabel = NSTextField(
        wrappingLabelWithString: L10n.tr("Add a widget to customize this sidebar.")
    )
    private let stack = NSStackView()

    init(styleSheet: StyleSheet) {
        self.styleSheet = styleSheet
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.tr("No widgets yet"))

        iconView.image = NSImage(
            systemSymbolName: "rectangle.stack.badge.plus",
            accessibilityDescription: nil
        )
        iconView.imageScaling = .scaleProportionallyDown
        iconView.setAccessibilityElement(false)
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 28),
            iconView.heightAnchor.constraint(equalToConstant: 28),
        ])

        titleLabel.alignment = .center
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.maximumNumberOfLines = 2
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        detailLabel.alignment = .center
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.maximumNumberOfLines = 3
        detailLabel.lineBreakMode = .byWordWrapping
        detailLabel.preferredMaxLayoutWidth = 190
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 190).isActive = true

        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.isBordered = true
        addButton.bezelStyle = .rounded
        addButton.title = L10n.tr("Add Widget")
        addButton.image = NSImage(
            systemSymbolName: "plus",
            accessibilityDescription: nil
        )
        addButton.imagePosition = .imageLeading
        addButton.font = .systemFont(ofSize: 12, weight: .medium)
        addButton.toolTip = L10n.tr("Add Widget")
        addButton.setAccessibilityLabel(L10n.tr("Add Widget"))
        addButton.setAccessibilityHelp(L10n.tr("Choose a widget to add to this sidebar."))
        addButton.target = self
        addButton.action = #selector(addWidget)
        addButton.heightAnchor.constraint(equalToConstant: 26).isActive = true
        addButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true

        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(iconView)
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(detailLabel)
        stack.addArrangedSubview(addButton)
        stack.setCustomSpacing(2, after: titleLabel)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        applyStyle()
    }

    required init?(coder: NSCoder) { nil }

    @objc private func addWidget() {
        onAddWidget?()
    }

    private func applyStyle() {
        iconView.contentTintColor = styleSheet.textSecondary
        titleLabel.textColor = styleSheet.text
        detailLabel.textColor = styleSheet.textSecondary
        addButton.contentTintColor = styleSheet.accent
    }
}

/// The popover list of registered widgets. Each row shows the widget icon,
/// title, summary, and a small text preview; selecting a row adds that widget
/// to the sidebar that opened the picker.
@MainActor
final class SidebarWidgetPickerView: NSView {
    private let definitions: [SidebarWidgetDefinition]
    private let activeIDs: Set<String>
    private let styleSheet: StyleSheet
    private let onSelect: (String) -> Void
    private let stack = NSStackView()
    private var rows: [SidebarWidgetPickerRowView] = []

    init(
        definitions: [SidebarWidgetDefinition],
        activeIDs: Set<String>,
        styleSheet: StyleSheet,
        onSelect: @escaping (String) -> Void
    ) {
        self.definitions = definitions
        self.activeIDs = activeIDs
        self.styleSheet = styleSheet
        self.onSelect = onSelect
        super.init(frame: NSRect(x: 0, y: 0, width: 340, height: 260))
        translatesAutoresizingMaskIntoConstraints = true
        wantsLayer = true
        layer?.backgroundColor = styleSheet.surface.cgColor
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.tr("Add Widget"))

        let title = NSTextField(labelWithString: L10n.tr("Add Widget"))
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = styleSheet.text
        let subtitle = NSTextField(
            wrappingLabelWithString: L10n.tr("Choose a widget to add to this sidebar.")
        )
        subtitle.font = .systemFont(ofSize: 11)
        subtitle.textColor = styleSheet.textSecondary
        subtitle.maximumNumberOfLines = 2
        subtitle.preferredMaxLayoutWidth = 316
        let header = NSStackView(views: [title, subtitle])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 2

        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(header)
        if definitions.isEmpty {
            let empty = NSTextField(labelWithString: L10n.tr("No widgets available"))
            empty.font = .systemFont(ofSize: 11)
            empty.textColor = styleSheet.textSecondary
            stack.addArrangedSubview(empty)
        } else {
            stack.setCustomSpacing(8, after: header)
            for definition in definitions {
                let row = SidebarWidgetPickerRowView(
                    definition: definition,
                    isAdded: activeIDs.contains(definition.id),
                    styleSheet: styleSheet,
                    onSelect: { [weak self] in self?.onSelect(definition.id) }
                )
                rows.append(row)
                stack.addArrangedSubview(row)
            }
        }
        stack.widthAnchor.constraint(equalToConstant: 316).isActive = true
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
        resizeToFit()
    }

    required init?(coder: NSCoder) { nil }

    var preferredSize: NSSize {
        resizeToFit()
        return frame.size
    }

    private func resizeToFit() {
        layoutSubtreeIfNeeded()
        let height = max(80, stack.fittingSize.height + 20)
        frame.size = NSSize(width: 340, height: height)
        layoutSubtreeIfNeeded()
    }

    var rowDefinitionsForTesting: [SidebarWidgetDefinition] { definitions }
    var rowTitlesForTesting: [String] { rows.map(\.titleForTesting) }
    var addedFlagsForTesting: [Bool] { rows.map(\.isAddedForTesting) }
    var rowHeightsForTesting: [CGFloat] { rows.map(\.frame.height) }
    var rowViewsForTesting: [SidebarWidgetPickerRowView] { rows }
    func selectRowForTesting(_ index: Int) {
        guard rows.indices.contains(index) else { return }
        rows[index].select()
    }
}

/// Text inside a picker row is display-only: it never takes first responder
/// and contributes the same pointing-hand cursor as the clickable row.
@MainActor
final class SidebarWidgetPickerLabel: NSTextField {
    private(set) var cursorRectUsesPointingHandForTesting = false

    init(labelWithString string: String) {
        super.init(frame: .zero)
        configureDisplayOnly(string, wraps: false)
    }

    init(wrappingLabelWithString string: String) {
        super.init(frame: .zero)
        configureDisplayOnly(string, wraps: true)
    }

    required init?(coder: NSCoder) { nil }

    private func configureDisplayOnly(_ string: String, wraps: Bool) {
        stringValue = string
        isEditable = false
        isSelectable = false
        isBordered = false
        isBezeled = false
        drawsBackground = false
        refusesFirstResponder = true
        focusRingType = .none
        cell?.isScrollable = false
        cell?.wraps = wraps
        cell?.lineBreakMode = wraps ? .byWordWrapping : .byClipping
        maximumNumberOfLines = wraps ? 0 : 1
    }

    override var acceptsFirstResponder: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
        cursorRectUsesPointingHandForTesting = true
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }
}

/// Non-label row chrome (icon, preview plate) also carries the pointing-hand
/// cursor so no descendant can contribute an I-beam or arrow cursor.
@MainActor
class SidebarWidgetPickerCursorView: NSView {
    private(set) var cursorRectUsesPointingHandForTesting = false

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
        cursorRectUsesPointingHandForTesting = true
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }
}

@MainActor
final class SidebarWidgetPickerImageView: NSImageView {
    private(set) var cursorRectUsesPointingHandForTesting = false

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
        cursorRectUsesPointingHandForTesting = true
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }
}

@MainActor
final class SidebarWidgetPickerRowView: NSView {
    let titleForTesting: String
    let isAddedForTesting: Bool
    private let definition: SidebarWidgetDefinition
    private let styleSheet: StyleSheet
    private let onSelect: () -> Void
    private let iconView = SidebarWidgetPickerImageView()
    private let titleLabel = SidebarWidgetPickerLabel(labelWithString: "")
    private let addedLabel = SidebarWidgetPickerLabel(labelWithString: L10n.tr("Added"))
    private let summaryLabel = SidebarWidgetPickerLabel(wrappingLabelWithString: "")
    private let previewBox = SidebarWidgetPickerCursorView()
    private let previewLabel = SidebarWidgetPickerLabel(wrappingLabelWithString: "")
    private let rowStack = NSStackView()
    private var hovering = false
    private var trackingArea: NSTrackingArea?
    private(set) var cursorRectUsesPointingHandForTesting = false

    var labelViewsForTesting: [SidebarWidgetPickerLabel] {
        [titleLabel, addedLabel, summaryLabel, previewLabel]
    }
    var iconViewForTesting: SidebarWidgetPickerImageView { iconView }
    var previewBoxForTesting: SidebarWidgetPickerCursorView { previewBox }

    func resetCursorRectsForTesting() {
        for label in labelViewsForTesting {
            label.resetCursorRects()
        }
        iconView.resetCursorRects()
        previewBox.resetCursorRects()
        resetCursorRects()
    }

    init(
        definition: SidebarWidgetDefinition,
        isAdded: Bool,
        styleSheet: StyleSheet,
        onSelect: @escaping () -> Void
    ) {
        self.definition = definition
        self.titleForTesting = definition.title
        self.isAddedForTesting = isAdded
        self.styleSheet = styleSheet
        self.onSelect = onSelect
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = NSColor.clear.cgColor

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        let label = isAdded
            ? L10n.tr("%@, already added", definition.title)
            : definition.title
        setAccessibilityLabel(label)
        setAccessibilityHelp(definition.summary.isEmpty ? definition.title : definition.summary)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSImage(
            systemSymbolName: definition.systemImage,
            accessibilityDescription: nil
        )
        iconView.imageScaling = .scaleProportionallyDown
        iconView.contentTintColor = styleSheet.textSecondary
        iconView.setAccessibilityElement(false)
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 22),
            iconView.heightAnchor.constraint(equalToConstant: 22),
        ])

        titleLabel.stringValue = definition.title
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = styleSheet.text
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addedLabel.font = .systemFont(ofSize: 10, weight: .medium)
        addedLabel.textColor = styleSheet.accent
        addedLabel.isHidden = !isAdded

        let titleRow = NSStackView(views: [titleLabel, addedLabel])
        titleRow.orientation = .horizontal
        titleRow.alignment = .firstBaseline
        titleRow.spacing = 6
        titleRow.setHuggingPriority(.defaultLow, for: .horizontal)

        summaryLabel.stringValue = definition.summary
        summaryLabel.font = .systemFont(ofSize: 11)
        summaryLabel.textColor = styleSheet.textSecondary
        summaryLabel.maximumNumberOfLines = 3
        summaryLabel.lineBreakMode = .byWordWrapping
        summaryLabel.preferredMaxLayoutWidth = 250
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        summaryLabel.isHidden = definition.summary.isEmpty

        previewLabel.stringValue = definition.previewLines.joined(separator: "\n")
        previewLabel.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        previewLabel.textColor = styleSheet.textFaint
        previewLabel.maximumNumberOfLines = 3
        previewLabel.lineBreakMode = .byTruncatingTail
        previewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        previewBox.wantsLayer = true
        previewBox.layer?.cornerRadius = 5
        previewBox.layer?.backgroundColor = styleSheet.background.withAlphaComponent(0.65).cgColor
        previewBox.translatesAutoresizingMaskIntoConstraints = false
        previewBox.isHidden = definition.previewLines.isEmpty
        previewBox.addSubview(previewLabel)
        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            previewLabel.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor, constant: 7),
            previewLabel.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor, constant: -7),
            previewLabel.topAnchor.constraint(equalTo: previewBox.topAnchor, constant: 4),
            previewLabel.bottomAnchor.constraint(equalTo: previewBox.bottomAnchor, constant: -4),
        ])

        let contentStack = NSStackView(views: [titleRow, summaryLabel, previewBox])
        contentStack.orientation = .vertical
        contentStack.alignment = .width
        contentStack.spacing = 4

        rowStack.orientation = .horizontal
        rowStack.alignment = .top
        rowStack.spacing = 10
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        rowStack.addArrangedSubview(iconView)
        rowStack.addArrangedSubview(contentStack)
        addSubview(rowStack)
        NSLayoutConstraint.activate([
            rowStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            rowStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            rowStack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            rowStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        let height = max(54, rowStack.fittingSize.height + 16)
        heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    /// The whole row is one click target. Labels, the icon and the preview
    /// float above the row's own drawing, so without routing hit testing back
    /// to the row most of the box swallowed clicks and only uncovered edges
    /// worked.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point), hit === self || hit.isDescendant(of: self) else {
            return nil
        }
        return self
    }

    func hitTestForTesting(_ localPoint: NSPoint) -> NSView? {
        guard let superview else { return nil }
        return hitTest(convert(localPoint, to: superview))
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

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
        cursorRectUsesPointingHandForTesting = true
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        updateHover()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        updateHover()
    }

    override func mouseDown(with event: NSEvent) {
        select()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 49 {
            select()
        } else {
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        select()
        return true
    }

    func select() {
        onSelect()
    }

    private func updateHover() {
        layer?.backgroundColor = hovering
            ? styleSheet.text.withAlphaComponent(0.07).cgColor
            : NSColor.clear.cgColor
    }
}
