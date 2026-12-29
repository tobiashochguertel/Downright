import AppKit
import MarkdownRender

/// The second vertical sidebar shown by the opt-in dual-sidebar layout.
///
/// It lives on the opposite side of the document from the open-documents
/// sidebar and owns its own width and collapsed rail. Widgets will share this
/// host.
@MainActor
final class SecondarySidebarView: NSView {
    var styleSheet: StyleSheet {
        didSet {
            applyStyle()
            toggleButton.contentTintColor = styleSheet.textSecondary
            titleLabel.textColor = styleSheet.textSecondary
            emptyLabel.textColor = styleSheet.textSecondary
            widgetHost.styleSheet = styleSheet
        }
    }

    var isCollapsed: Bool = false {
        didSet {
            guard isCollapsed != oldValue else { return }
            applyCollapsePresentation()
            updateEmptyState()
            updateToggleButton()
            needsLayout = true
        }
    }

    var collapseStrategy: any SidebarCollapseStrategy = SidebarCollapseStrategies.hidden {
        didSet {
            guard collapseStrategy.id != oldValue.id else { return }
            applyCollapsePresentation()
            updateEmptyState()
            needsLayout = true
        }
    }

    private func applyCollapsePresentation() {
        resizeHandle.isHidden = isCollapsed || !collapseStrategy.showsResizeHandle
        titleLabel.isHidden = isCollapsed && !collapseStrategy.showsDocuments
        toggleButton.isHidden = isCollapsed && !collapseStrategy.showsActionStrip
        separator.isHidden = isCollapsed && !collapseStrategy.showsSeparator
        widgetHost.isCollapsed = isCollapsed && collapseStrategy.showsWidgets
        widgetHost.isSuppressedByCollapse = isCollapsed && !collapseStrategy.showsWidgets
    }

    var position: VerticalTabsPosition = .left {
        didSet {
            guard position != oldValue else { return }
            updateSeparatorSide()
            needsDisplay = true
        }
    }

    private(set) var expandedWidth: CGFloat = 220
    var onWidthChange: ((CGFloat, Bool) -> Void)?
    var onToggleCollapse: (() -> Void)?

    static let railWidth: CGFloat = VerticalTabsSidebarView.railWidth
    static let minimumExpandedWidth: CGFloat = VerticalTabsSidebarView.minimumExpandedWidth
    static let maximumExpandedWidth: CGFloat = VerticalTabsSidebarView.maximumExpandedWidth

    static func clampedWidth(_ width: CGFloat) -> CGFloat {
        guard width.isFinite else { return 220 }
        return min(maximumExpandedWidth, max(minimumExpandedWidth, width))
    }

    func setExpandedWidth(_ width: CGFloat) {
        expandedWidth = Self.clampedWidth(width)
        needsLayout = true
    }

    var preferredWidth: CGFloat { isCollapsed ? collapseStrategy.collapsedWidth : expandedWidth }

    let widgetHost: SidebarWidgetHostView
    private let column = NSStackView()
    private let header = NSView()
    private let toggleButton = NSButton()
    private let titleLabel = NSTextField(labelWithString: L10n.tr("Sidebar"))
    private let emptyLabel = NSTextField(wrappingLabelWithString: L10n.tr("No widgets on this sidebar. Add them in Settings."))
    private let separator = NSView()
    private let resizeHandle = SidebarResizeHandle()
    private var separatorLeading: NSLayoutConstraint!
    private var separatorTrailing: NSLayoutConstraint!
    private var handleLeading: NSLayoutConstraint!
    private var handleTrailing: NSLayoutConstraint!

    init(styleSheet: StyleSheet) {
        self.styleSheet = styleSheet
        self.widgetHost = SidebarWidgetHostView(styleSheet: styleSheet)
        super.init(frame: .zero)
        wantsLayer = true

        column.orientation = .vertical
        column.alignment = .width
        column.spacing = 0
        column.detachesHiddenViews = true
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)

        header.translatesAutoresizingMaskIntoConstraints = false
        header.heightAnchor.constraint(equalToConstant: 36).isActive = true
        column.addArrangedSubview(header)
        column.addArrangedSubview(widgetHost)

        emptyLabel.font = .systemFont(ofSize: 11)
        emptyLabel.textColor = styleSheet.textSecondary
        emptyLabel.alignment = .center
        emptyLabel.maximumNumberOfLines = 3
        emptyLabel.preferredMaxLayoutWidth = 180
        column.addArrangedSubview(emptyLabel)
        updateEmptyState()

        toggleButton.translatesAutoresizingMaskIntoConstraints = false
        toggleButton.isBordered = false
        toggleButton.title = ""
        toggleButton.imagePosition = .imageOnly
        toggleButton.target = self
        toggleButton.action = #selector(toggleCollapse)
        toggleButton.contentTintColor = styleSheet.textSecondary
        toggleButton.setAccessibilityLabel(L10n.tr("Collapse sidebar"))
        header.addSubview(toggleButton)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textColor = styleSheet.textSecondary
        header.addSubview(titleLabel)

        separator.wantsLayer = true
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        resizeHandle.currentWidth = { [weak self] in self?.expandedWidth ?? 220 }
        resizeHandle.onResize = { [weak self] width in
            guard let self else { return }
            let clamped = Self.clampedWidth(width)
            guard clamped != expandedWidth else { return }
            expandedWidth = clamped
            needsLayout = true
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
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),

            toggleButton.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 8),
            toggleButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            toggleButton.widthAnchor.constraint(equalToConstant: 24),
            toggleButton.heightAnchor.constraint(equalToConstant: 22),
            titleLabel.leadingAnchor.constraint(equalTo: toggleButton.trailingAnchor, constant: 4),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: header.trailingAnchor, constant: -8),
            titleLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            separator.widthAnchor.constraint(equalToConstant: 1),
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            resizeHandle.widthAnchor.constraint(equalToConstant: 6),
            resizeHandle.topAnchor.constraint(equalTo: topAnchor),
            resizeHandle.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        updateSeparatorSide()
        applyCollapsePresentation()
        updateToggleButton()
        applyStyle()
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.tr("Sidebar"))
    }

    required init?(coder: NSCoder) { nil }

    private func applyStyle() {
        layer?.backgroundColor = styleSheet.surface.cgColor
        separator.layer?.backgroundColor = styleSheet.rule.cgColor
    }

    /// Applies the resolved widgets assigned to the physical side this
    /// secondary sidebar occupies.
    func configureWidgets(
        side: VerticalTabsPosition,
        settings: [SidebarWidgetSetting],
        registry: SidebarWidgetRegistry = .shared
    ) {
        widgetHost.configure(settings: settings, side: side, registry: registry)
        updateEmptyState()
    }

    private func updateEmptyState() {
        emptyLabel.isHidden = isCollapsed || widgetHost.hasActiveWidgets
            || collapseStrategy.hidesSidebarWhenCollapsed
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

    private func updateToggleButton() {
        let symbol = isCollapsed
            ? (position == .left ? "sidebar.left" : "sidebar.right")
            : (position == .left ? "sidebar.left" : "sidebar.right")
        toggleButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        toggleButton.setAccessibilityLabel(isCollapsed ? L10n.tr("Expand sidebar") : L10n.tr("Collapse sidebar"))
    }

    @objc private func toggleCollapse() {
        onToggleCollapse?()
    }

#if DEBUG
    func toggleCollapseForTesting() { toggleCollapse() }
    func dragResizeForTesting(by delta: CGFloat, finished: Bool = true) {
        resizeHandle.dragForTesting(by: delta, finished: finished)
    }
#endif
}
