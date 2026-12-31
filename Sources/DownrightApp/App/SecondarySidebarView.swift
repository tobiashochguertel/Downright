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
            guard styleSheet != oldValue else { return }
            applyStyle()
            emptyState.styleSheet = styleSheet
            widgetHost.styleSheet = styleSheet
        }
    }

    var isCollapsed: Bool = false {
        didSet {
            guard isCollapsed != oldValue else { return }
            applyCollapsePresentation()
            updateEmptyState()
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
        // showsResizeHandle is about the collapsed presentation; an expanded
        // sidebar always keeps its inner-edge drag handle available.
        resizeHandle.isHidden = isCollapsed && !collapseStrategy.showsResizeHandle
        separator.isHidden = isCollapsed && !collapseStrategy.showsSeparator
        widgetHost.isCollapsed = isCollapsed && collapseStrategy.showsWidgets
        widgetHost.isSuppressedByCollapse = isCollapsed && !collapseStrategy.showsWidgets
        resizeHandle.window?.invalidateCursorRects(for: resizeHandle)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.invalidateCursorRects(for: resizeHandle)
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
    var addWidgetButtonForTesting: NSButton { emptyState.addButton }
    var emptyStateIsVisibleForTesting: Bool { !emptyState.isHidden }
    var resizeHandleIsHiddenForTesting: Bool { resizeHandle.isHidden }
    var resizeHandleWindowFrameForTesting: NSRect? {
        resizeHandle.window == nil ? nil : resizeHandle.convert(resizeHandle.bounds, to: nil)
    }

    let widgetHost: SidebarWidgetHostView
    private let column = NSStackView()
    private let emptyState: SidebarWidgetEmptyStateView
    private let separator = NSView()
    private let resizeHandle = SidebarResizeHandle()
    private var separatorLeading: NSLayoutConstraint!
    private var separatorTrailing: NSLayoutConstraint!
    private var handleLeading: NSLayoutConstraint!
    private var handleTrailing: NSLayoutConstraint!

    init(styleSheet: StyleSheet) {
        self.styleSheet = styleSheet
        self.widgetHost = SidebarWidgetHostView(styleSheet: styleSheet)
        self.emptyState = SidebarWidgetEmptyStateView(styleSheet: styleSheet)
        super.init(frame: .zero)
        wantsLayer = true

        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 0
        column.detachesHiddenViews = true
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)

        column.addArrangedSubview(widgetHost)
        widgetHost.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        emptyState.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyState)
        emptyState.onAddWidget = { [weak self] in self?.presentWidgetPicker() }
        widgetHost.onActiveWidgetsChange = { [weak self] in self?.updateEmptyState() }
        NSLayoutConstraint.activate([
            emptyState.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyState.centerYAnchor.constraint(equalTo: centerYAnchor),
            emptyState.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            emptyState.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18),
            emptyState.widthAnchor.constraint(lessThanOrEqualToConstant: 200),
        ])
        updateEmptyState()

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

            separator.widthAnchor.constraint(equalToConstant: 1),
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            resizeHandle.widthAnchor.constraint(equalToConstant: 6),
            resizeHandle.topAnchor.constraint(equalTo: topAnchor),
            resizeHandle.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        updateSeparatorSide()
        applyCollapsePresentation()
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
        emptyState.isHidden = isCollapsed || widgetHost.hasActiveWidgets
    }

    private func presentWidgetPicker() {
        guard !isCollapsed, !widgetHost.hasActiveWidgets else { return }
        widgetHost.presentWidgetPicker(from: emptyState.addButton)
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

    private func toggleCollapse() {
        onToggleCollapse?()
    }

#if DEBUG
    var headerButtonCountForTesting: Int { 0 }
    var headerTitleForTesting: String? { nil }
    func toggleCollapseForTesting() { toggleCollapse() }
    func dragResizeForTesting(by delta: CGFloat, finished: Bool = true) {
        resizeHandle.dragForTesting(by: delta, finished: finished)
    }
#endif
}
