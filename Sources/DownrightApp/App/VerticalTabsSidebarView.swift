import AppKit
import MarkdownRender

/// The structural vertical tab strip. It lists every open document window in
/// open order and mirrors the native tab groups rather than owning them.
@MainActor
final class VerticalTabsSidebarView: NSView {
    var styleSheet: StyleSheet {
        didSet {
            guard styleSheet != oldValue else { return }
            applyStyle()
            rows.forEach { $0.styleSheet = styleSheet }
            headers.values.forEach { $0.styleSheet = styleSheet }
            widgetHost.styleSheet = styleSheet
            emptyState.styleSheet = styleSheet
        }
    }

    var isCollapsed: Bool = false {
        didSet {
            guard isCollapsed != oldValue else { return }
            let wasGrouping = groupsByProject
                && (!oldValue || collapseStrategy.showsProjectGrouping)
            applyCollapsePresentation()
            let isGrouping = groupsByProject
                && (!isCollapsed || collapseStrategy.showsProjectGrouping)
            if wasGrouping != isGrouping { update(items: items) } else { needsLayout = true }
        }
    }

    /// How the collapsed state is presented. Defaults to fully hidden so the
    /// sidebar no longer leaves a document icon rail behind a collapse.
    var collapseStrategy: any SidebarCollapseStrategy = SidebarCollapseStrategies.hidden {
        didSet {
            guard collapseStrategy.id != oldValue.id else { return }
            let wasGrouping = groupsByProject
                && (!isCollapsed || oldValue.showsProjectGrouping)
            applyCollapsePresentation()
            let isGrouping = groupsByProject
                && (!isCollapsed || collapseStrategy.showsProjectGrouping)
            if wasGrouping != isGrouping { update(items: items) } else { needsLayout = true }
        }
    }

    /// Group documents under their Git project. Opt-in; only the vertical
    /// sidebar changes, and the collapsed rail stays a flat icon list.
    var groupsByProject: Bool = false {
        didSet {
            guard groupsByProject != oldValue else { return }
            update(items: items)
        }
    }

    var projectSortOrder: ProjectSortOrder = .openedFirst {
        didSet {
            guard projectSortOrder != oldValue else { return }
            update(items: items)
            updateSortButton()
        }
    }
    /// Reports a sort chosen from the sidebar so the host can persist it.
    var onSortOrderChange: ((ProjectSortOrder) -> Void)?
    /// Reports folded section ids so the host can persist them.
    var onCollapsedSectionsChange: ((Set<String>) -> Void)?
    /// Opt-in: a document newly opened or activated in a folded project
    /// reveals that project section.
    var autoExpandProjectOnOpen: Bool = false {
        didSet {
            guard autoExpandProjectOnOpen != oldValue else { return }
            update(items: items)
        }
    }
    private var hasPrimedItems = false

    var documentSortOrder: DocumentSortOrder = .workspace {
        didSet {
            guard documentSortOrder != oldValue else { return }
            update(items: items)
            updateDocumentSortButton()
        }
    }
    /// Reports a document order chosen in the sidebar so the host persists it.
    var onDocumentSortOrderChange: ((DocumentSortOrder) -> Void)?

    /// Opt-in nested folder tree inside project sections.
    var nestedFoldersEnabled: Bool = false {
        didSet {
            guard nestedFoldersEnabled != oldValue else { return }
            update(items: items)
            updateFoldersToggleButton()
        }
    }
    /// Action-bar toggle for showing or hiding the nested folder tree.
    var foldersVisible: Bool = true {
        didSet {
            guard foldersVisible != oldValue else { return }
            update(items: items)
            updateFoldersToggleButton()
        }
    }
    var onFoldersVisibleChange: ((Bool) -> Void)?
    var onCollapsedFoldersChange: ((Set<String>) -> Void)?
    private var collapsedFolders: Set<String> = []

    var actionPosition: SidebarActionPosition = .top {
        didSet {
            guard actionPosition != oldValue else { return }
            layoutActionStrip()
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
    /// Requests clearing all opening-order numbers from the sidebar action.
    var onClearOpeningOrder: (() -> Void)?
    var onClose: ((ObjectIdentifier) -> Void)?
    /// Builds the right-click menu for a document row.
    var contextMenuProvider: ((ObjectIdentifier) -> NSMenu?)?

    private(set) var items: [OpenDocumentsModel.Item] = []
    /// The sections currently rendered (one flat pseudo-section when grouping
    /// is off). Internal so tests can assert project membership.
    private(set) var sections: [VerticalSidebarSection] = []
    private var rows: [VerticalTabRowView] = []
    private var headers: [String: ProjectSectionHeaderView] = [:]
    private var collapsedSections: Set<String> = []
    /// Opt-in red count badges on project headers.
    var showsProjectActivityBadges: Bool = false {
        didSet {
            guard showsProjectActivityBadges != oldValue else { return }
            if !showsProjectActivityBadges { sectionActivity.removeAll() }
            update(items: items)
        }
    }
    private var sectionActivity: [String: Int] = [:]
    private var knownItems: Set<ObjectIdentifier> = []
    private var lastUnreadByItem: [ObjectIdentifier: Int] = [:]
    private var hasPrimedActivity = false
    /// The active document as of the last refresh, so a switch clears the
    /// hover highlight left on the previous row.
    private var lastActiveID: ObjectIdentifier?
    /// Manual-refresh feedback, set from the General settings.
    var refreshVisualFeedbackEnabled = true
    var refreshSoundEnabled = false
    /// Test seam for the sound; production plays the system Pop.
    var playRefreshSound: () -> Void = { NSSound(named: "Pop")?.play() }
    private var refreshFeedbackWorkItem: DispatchWorkItem?
    private var groupingActive: Bool {
        groupsByProject && (!isCollapsed || collapseStrategy.showsProjectGrouping)
    }
    private var nestingActive: Bool {
        groupingActive && nestedFoldersEnabled && foldersVisible
    }

    /// Widgets assigned to this sidebar's physical side, below the action strip
    /// and above the open-document list.
    let widgetHost: SidebarWidgetHostView
    private let column = NSStackView()
    private let footerColumn = NSStackView()
    private let emptyState: SidebarWidgetEmptyStateView
    private var columnTrailingConstraint: NSLayoutConstraint?
    private var footerTrailingConstraint: NSLayoutConstraint?
    private var actionStripWidthConstraint: NSLayoutConstraint?
    private let actionStrip = NSView()
    private let actionButtons = NSStackView()
    private let refreshButton = SidebarActionButton()
    private let sortButton = SidebarActionButton()
    private let documentSortButton = SidebarActionButton()
    private let foldersToggleButton = SidebarActionButton()
    private let collapseAllButton = SidebarActionButton()
    private let expandAllButton = SidebarActionButton()
    private let clearOrderButton = SidebarActionButton()
    private let scrollView = PaneScrollView()
    private let documentView = FlippedSidebarContainer()
    private let stack = NSStackView()
    private let separator = NSView()
    private let resizeHandle = SidebarResizeHandle()
    private var separatorLeading: NSLayoutConstraint!
    private var separatorTrailing: NSLayoutConstraint!
    private var handleLeading: NSLayoutConstraint!
    private var handleTrailing: NSLayoutConstraint!

    var preferredWidth: CGFloat { isCollapsed ? collapseStrategy.collapsedWidth : expandedWidth }
    var rowCountForTesting: Int { rows.count }

    /// Applies the resolved widget settings for the physical side this sidebar
    /// currently occupies.
    func configureWidgets(
        side: VerticalTabsPosition,
        settings: [SidebarWidgetSetting],
        registry: SidebarWidgetRegistry = .shared
    ) {
        widgetHost.configure(settings: settings, side: side, registry: registry)
        updateEmptyStateVisibility()
        needsLayout = true
    }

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

    func sectionHeaderViewForTesting(_ id: String) -> NSView? { headers[id] }
    func toggleSectionForTesting(_ id: String) { toggleSection(id) }
    func isSectionCollapsed(_ id: String) -> Bool { collapsedSections.contains(id) }
    func toggleProjectSection(_ id: String) { toggleSection(id) }
    /// Test seam: the persisted set currently driving the headers.
    var collapsedSectionIDsForTesting: Set<String> { collapsedSections }
    func activityCountForTesting(_ sectionID: String) -> Int { sectionActivity[sectionID] ?? 0 }
    /// The project section holding a document, when grouping is on.
    func projectSectionID(containing documentID: ObjectIdentifier) -> String? {
        sections.first { $0.isProject && $0.items.contains { $0.id == documentID } }?.id
    }

#if DEBUG
    func sectionActivityBadgeForTesting(_ sectionID: String) -> String? {
        headers[sectionID]?.activityBadgeValueForTesting
    }
    func sectionCountBadgeForTesting(_ sectionID: String) -> String? {
        headers[sectionID]?.countBadgeValueForTesting
    }
    func sectionCountBadgeCornerRadiusForTesting(_ sectionID: String) -> CGFloat {
        headers[sectionID]?.countBadgeCornerRadiusForTesting ?? 0
    }
    func sectionCountBadgeBackgroundColorForTesting(_ sectionID: String) -> CGColor? {
        headers[sectionID]?.countBadgeBackgroundColorForTesting
    }
    func sectionCountBadgeTextRectForTesting(_ sectionID: String) -> NSRect? {
        headers[sectionID]?.countBadgeTextDrawRectForTesting
    }
    func sectionCountBadgeFrameForTesting(_ sectionID: String) -> NSRect? {
        headers[sectionID]?.countBadgeFrameInHeaderForTesting
    }
    func sectionActivityBadgeTextRectForTesting(_ sectionID: String) -> NSRect? {
        headers[sectionID]?.activityBadgeTextDrawRectForTesting
    }
    func sectionActivityBadgeFrameForTesting(_ sectionID: String) -> NSRect? {
        headers[sectionID]?.activityBadgeFrameInHeaderForTesting
    }
    func rowBadgeTextRectForTesting(_ id: ObjectIdentifier) -> NSRect? {
        rows.first { $0.id == id }?.badgeTextDrawRectForTesting
    }
    func sectionActivityBadgeBackgroundColorForTesting(_ sectionID: String) -> CGColor? {
        headers[sectionID]?.activityBadgeBackgroundColorForTesting
    }
    var actionButtonTitlesForTesting: [String] {
        actionButtons.arrangedSubviews.compactMap { ($0 as? NSButton)?.title }
    }
    var actionButtonCountForTesting: Int { actionButtons.arrangedSubviews.count }
    var actionButtonViewsForTesting: [NSButton] {
        actionButtons.arrangedSubviews.compactMap { $0 as? NSButton }
    }
    var actionStripIsHiddenForTesting: Bool { actionStrip.isHidden }
    var collapseStrategyIDForTesting: String { collapseStrategy.id }
    var resizeHandleIsHiddenForTesting: Bool { resizeHandle.isHidden }
    var resizeHandleWindowFrameForTesting: NSRect? {
        resizeHandle.window == nil ? nil : resizeHandle.convert(resizeHandle.bounds, to: nil)
    }
    var documentListIsVisibleForTesting: Bool { !scrollView.isHidden }
    var documentScrollViewForTesting: NSScrollView { scrollView }
    var addWidgetButtonForTesting: NSButton { emptyState.addButton }
    var emptyStateIsVisibleForTesting: Bool { !emptyState.isHidden }
    var widgetsAreVisibleForTesting: Bool { !widgetHost.isHidden }
    func toggleSortForTesting() { toggleSortOrder() }
    func cycleDocumentSortForTesting() { cycleDocumentSort() }
    func collapseAllSectionsForTesting() { collapseAllSections() }
    func expandAllSectionsForTesting() { expandAllSections() }
    func clearOpeningOrderForTesting() { clearOpeningOrder() }
    var clearOrderButtonIsEnabledForTesting: Bool { clearOrderButton.isEnabled }
    var foldersButtonIsPresentForTesting: Bool {
        actionButtons.arrangedSubviews.contains { $0 === foldersToggleButton }
    }
    func folderHeaderViewForTesting(_ id: String) -> NSView? { headers[id] }
    func toggleFolderForTesting(_ id: String) { toggleFolder(id) }
    func toggleFoldersVisibleForTesting() { toggleFoldersVisible() }
    var collapsedFolderIDsForTesting: Set<String> { collapsedFolders }
    func rowIndentationForTesting(_ id: ObjectIdentifier) -> CGFloat? {
        rows.first { $0.id == id }?.indentationForTesting
    }
    var documentSortButtonCountForTesting: Int { actionButtons.arrangedSubviews.count }
    func setRowHoveredForTesting(_ id: ObjectIdentifier, _ hovered: Bool) {
        rows.first { $0.id == id }?.setHoveredForTesting(hovered)
    }
    func rowBadgeTextForTesting(_ id: ObjectIdentifier) -> String? {
        rows.first { $0.id == id }?.badgeTextForTesting
    }
    func isRowHoveredForTesting(_ id: ObjectIdentifier) -> Bool {
        rows.first { $0.id == id }?.isHoveredForTesting ?? false
    }
    var refreshFeedbackShownForTesting: Bool { refreshFeedbackWorkItem != nil }
    func clearRefreshFeedbackForTesting() {
        refreshFeedbackWorkItem?.cancel()
        refreshFeedbackWorkItem = nil
    }
#endif

    var rowOrderForTesting: [ObjectIdentifier] { rows.map(\.id) }

    init(styleSheet: StyleSheet) {
        self.styleSheet = styleSheet
        self.widgetHost = SidebarWidgetHostView(styleSheet: styleSheet)
        self.emptyState = SidebarWidgetEmptyStateView(styleSheet: styleSheet)
        super.init(frame: .zero)
        wantsLayer = true

        for stack in [column, footerColumn] {
            stack.orientation = .vertical
            // `.width` is not a valid vertical NSStackView alignment (AppKit
            // ignores it), which left widget cards narrow and trailing-aligned.
            stack.alignment = .leading
            stack.spacing = 0
            stack.detachesHiddenViews = true
            stack.translatesAutoresizingMaskIntoConstraints = false
            stack.wantsLayer = true
            stack.setContentHuggingPriority(.required, for: .vertical)
        }

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        addSubview(column)
        addSubview(footerColumn)
        emptyState.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyState)
        emptyState.onAddWidget = { [weak self] in self?.presentWidgetPicker() }
        widgetHost.onActiveWidgetsChange = { [weak self] in self?.updateEmptyStateVisibility() }

        configureActionStrip()
        column.addArrangedSubview(widgetHost)
        widgetHost.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        layoutActionStrip()

        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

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
        let scrollerLane = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay)
        let columnTrailing = column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -scrollerLane)
        let footerTrailing = footerColumn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -scrollerLane)
        columnTrailingConstraint = columnTrailing
        footerTrailingConstraint = footerTrailing
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            columnTrailing,
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),

            footerColumn.leadingAnchor.constraint(equalTo: leadingAnchor),
            footerTrailing,
            footerColumn.bottomAnchor.constraint(equalTo: bottomAnchor),
            footerColumn.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),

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
        NSLayoutConstraint.activate([
            emptyState.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyState.centerYAnchor.constraint(equalTo: centerYAnchor),
            emptyState.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            emptyState.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -22),
            emptyState.widthAnchor.constraint(lessThanOrEqualToConstant: 200),
        ])
        updateSeparatorSide()
        applyStyle()
        applyCollapsePresentation()
        updateEmptyStateVisibility()
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.tr("Open tabs"))
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.invalidateCursorRects(for: resizeHandle)
    }

    override func layout() {
        let lane = isCollapsed
            ? 0 : NSScroller.scrollerWidth(for: .regular, scrollerStyle: scrollView.scrollerStyle)
        if columnTrailingConstraint?.constant != -lane {
            columnTrailingConstraint?.constant = -lane
            footerTrailingConstraint?.constant = -lane
        }
        super.layout()
        let topInset = column.isHidden ? 0 : min(bounds.height, max(0, column.frame.maxY - bounds.minY))
        let bottomInset = footerColumn.isHidden
            ? 0 : min(bounds.height, max(0, bounds.maxY - footerColumn.frame.minY))
        if abs(scrollView.contentInsets.top - topInset) > 0.5
            || abs(scrollView.contentInsets.bottom - bottomInset) > 0.5 {
            scrollView.contentInsets = NSEdgeInsets(
                top: topInset, left: 0, bottom: bottomInset, right: 0
            )
        }
    }

    /// Reuses the row view for a document across changes to its title or
    /// active state. Rebuilding every row during a mouse-down destroyed the
    /// view AppKit was still tracking, so selecting an inactive row froze the
    /// window before the click could finish.
    func update(items: [OpenDocumentsModel.Item]) {
        let previousItems = self.items
        self.items = items
        let sections = VerticalSidebarTree.sections(
            items: items,
            sortOrder: projectSortOrder,
            documentSort: documentSortOrder,
            grouping: groupingActive
        )
        self.sections = sections

        if autoExpandProjectOnOpen, hasPrimedItems, groupingActive {
            let previousIDs = Set(previousItems.map(\.id))
            let previousActiveID = previousItems.first(where: \.isActive)?.id
            let activeChanged = items.first(where: \.isActive)?.id != previousActiveID
            let targets = sections.filter { section in
                section.items.contains { item in
                    !previousIDs.contains(item.id) || (activeChanged && item.isActive)
                }
            }.map(\.id).filter { collapsedSections.contains($0) }
            if !targets.isEmpty {
                targets.forEach { collapsedSections.remove($0) }
                onCollapsedSectionsChange?(collapsedSections)
            }
        }
        if !items.isEmpty { hasPrimedItems = true }

        if showsProjectActivityBadges {
            var sectionForItem: [ObjectIdentifier: String] = [:]
            for section in sections {
                for item in section.items { sectionForItem[item.id] = section.id }
            }
            if hasPrimedActivity {
                for item in items {
                    guard let sectionID = sectionForItem[item.id] else { continue }
                    if !knownItems.contains(item.id) {
                        sectionActivity[sectionID, default: 0] += 1
                    } else if item.unreadChangeCount > (lastUnreadByItem[item.id] ?? 0) {
                        sectionActivity[sectionID, default: 0] += 1
                    }
                }
            } else {
                for item in items where item.unreadChangeCount > 0 {
                    if let sectionID = sectionForItem[item.id] {
                        sectionActivity[sectionID, default: 0] += 1
                    }
                }
            }
            let liveIDs = Set(items.map(\.id))
            knownItems = liveIDs
            lastUnreadByItem = Dictionary(items.map { ($0.id, $0.unreadChangeCount) }, uniquingKeysWith: { first, _ in first })
            let liveSections = Set(sections.map(\.id))
            sectionActivity = sectionActivity.filter { liveSections.contains($0.key) }
            if !items.isEmpty { hasPrimedActivity = true }
        } else {
            knownItems = Set(items.map(\.id))
            lastUnreadByItem = Dictionary(items.map { ($0.id, $0.unreadChangeCount) }, uniquingKeysWith: { first, _ in first })
            if !items.isEmpty { hasPrimedActivity = true }
        }

        var outlines: [String: [SidebarOutlineEntry]] = [:]
        var depthByItem: [ObjectIdentifier: Int] = [:]
        if nestingActive {
            for section in sections where section.isProject {
                let entries = VerticalSidebarTree.outline(
                    section: section,
                    collapsedFolders: collapsedFolders
                )
                outlines[section.id] = entries
                for entry in entries {
                    if case .document(let id, let depth, _) = entry {
                        depthByItem[id] = depth
                    }
                }
            }
        }

        let existing = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var nextRows: [VerticalTabRowView] = []
        nextRows.reserveCapacity(items.count)
        for item in sections.flatMap(\.items) {
            let row: VerticalTabRowView
            if let existingRow = existing[item.id] {
                existingRow.update(item: item)
                row = existingRow
            } else {
                row = VerticalTabRowView(item: item, styleSheet: styleSheet, collapsed: isCollapsed)
                row.onSelect = { [weak self] id in self?.onSelect?(id) }
                row.onDragEnded = { [weak self] windowPoint in
                    self?.finishDrag(of: row, at: windowPoint)
                }
                row.onClose = { [weak self] id in self?.onClose?(id) }
                row.contextMenuProvider = { [weak self] id in self?.contextMenuProvider?(id) }
            }
            row.indentation = groupingActive
                ? 14 + CGFloat(depthByItem[item.id] ?? 0) * 12
                : 0
            nextRows.append(row)
        }
        let rowByID = Dictionary(uniqueKeysWithValues: nextRows.map { ($0.id, $0) })
        let retained = Set(nextRows.map(\.id))
        for row in rows where !retained.contains(row.id) {
            row.widthConstraint?.isActive = false
            row.removeFromSuperview()
        }
        for row in nextRows where row.widthConstraint == nil {
            stack.addArrangedSubview(row)
            // The stack keeps 6 pt on each side; the row fills the left inset
            // and runs to the sidebar's inner edge, so no sliver shows
            // between a row and the separator/resize handle.
            let width = row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -6)
            width.isActive = true
            row.widthConstraint = width
        }
        rows = nextRows
        if let active = nextRows.first(where: { $0.item.isActive })?.id {
            if active != lastActiveID {
                // The pointer may still rest over the row we just left; its
                // grey hover fill beside the new blue active row reads as two
                // selections. It comes back on the next mouse-enter.
                for row in nextRows where row.id != active { row.clearHoverHighlight() }
                lastActiveID = active
            }
        } else {
            lastActiveID = nil
        }

        var orderedViews: [NSView] = []
        var liveHeaderIDs: Set<String> = []
        if groupingActive {
            for section in sections {
                liveHeaderIDs.insert(section.id)
                let header = headers[section.id] ?? makeHeader(for: section)
                let collapsed = collapsedSections.contains(section.id)
                header.update(
                    title: section.isProject ? section.title : L10n.tr("Non-project"),
                    documentCount: section.items.count,
                    isCollapsed: collapsed,
                    activityCount: showsProjectActivityBadges ? sectionActivity[section.id, default: 0] : 0
                )
                orderedViews.append(header)
                let entries = outlines[section.id] ?? section.items.map {
                    SidebarOutlineEntry.document(id: $0.id, depth: 0, isHiddenByFold: false)
                }
                for entry in entries {
                    switch entry {
                    case .folder(let folder):
                        liveHeaderIDs.insert(folder.id)
                        let folderHeader = headers[folder.id] ?? makeFolderHeader(for: folder)
                        folderHeader.update(
                            title: folder.title,
                            documentCount: folder.documentCount,
                            isCollapsed: folder.isCollapsed,
                            activityCount: 0,
                            indentation: CGFloat(folder.depth) * 12
                        )
                        folderHeader.isHidden = collapsed || folder.isHiddenByFold
                        orderedViews.append(folderHeader)
                    case .document(let id, let depth, let hiddenByFold):
                        guard let row = rowByID[id] else { continue }
                        row.isHidden = collapsed || hiddenByFold
                        row.indentation = 14 + CGFloat(depth) * 12
                        orderedViews.append(row)
                    }
                }
            }
        } else {
            nextRows.forEach { $0.isHidden = false; $0.indentation = 0 }
            orderedViews = nextRows
        }
        for (id, header) in headers where !liveHeaderIDs.contains(id) {
            header.widthConstraint?.isActive = false
            header.removeFromSuperview()
            headers[id] = nil
        }
        reconcileOrder(orderedViews)
        actionStrip.isHidden = isCollapsed && !collapseStrategy.showsActionStrip
        for button in [refreshButton, sortButton, documentSortButton, collapseAllButton, expandAllButton] {
            button.isHidden = !groupingActive
        }
        let showsFoldersAction = nestedFoldersEnabled && groupingActive
        let foldersInStrip = actionButtons.arrangedSubviews.contains { $0 === foldersToggleButton }
        if showsFoldersAction && !foldersInStrip {
            actionButtons.insertArrangedSubview(
                foldersToggleButton,
                at: min(3, actionButtons.arrangedSubviews.count)
            )
        } else if !showsFoldersAction && foldersInStrip {
            actionButtons.removeArrangedSubview(foldersToggleButton)
            foldersToggleButton.removeFromSuperview()
        }
        foldersToggleButton.isHidden = !showsFoldersAction
        updateFoldersToggleButton()
        clearOrderButton.isEnabled = items.contains { $0.openOrder > 0 }
        collapseAllButton.isEnabled = !sections.isEmpty
        expandAllButton.isEnabled = !collapsedSections.isEmpty
        updateEmptyStateVisibility()
        needsLayout = true
    }

    private func updateEmptyStateVisibility() {
        emptyState.isHidden = isCollapsed || !items.isEmpty
            || widgetHost.hasActiveWidgets || widgetHost.isSuppressedByCollapse
    }

    private func presentWidgetPicker() {
        guard !emptyState.isHidden else { return }
        widgetHost.presentWidgetPicker(from: emptyState.addButton)
    }

    private func applyCollapsePresentation() {
        let compactRows = isCollapsed && collapseStrategy.showsDocuments
        rows.forEach { $0.isCollapsed = compactRows }
        scrollView.isHidden = isCollapsed && !collapseStrategy.showsDocuments
        actionStrip.isHidden = isCollapsed && !collapseStrategy.showsActionStrip
        // The collapse strategy describes the *collapsed* presentation:
        // showsResizeHandle == false must hide the handle only while collapsed,
        // never on an expanded sidebar that the reader is dragging.
        resizeHandle.isHidden = isCollapsed && !collapseStrategy.showsResizeHandle
        separator.isHidden = isCollapsed && !collapseStrategy.showsSeparator
        widgetHost.isCollapsed = compactRows && collapseStrategy.showsWidgets
        widgetHost.isSuppressedByCollapse = isCollapsed && !collapseStrategy.showsWidgets
        resizeHandle.window?.invalidateCursorRects(for: resizeHandle)
        updateEmptyStateVisibility()
    }

    private func makeHeader(for section: VerticalSidebarSection) -> ProjectSectionHeaderView {
        let header = ProjectSectionHeaderView(sectionID: section.id, styleSheet: styleSheet)
        header.onToggle = { [weak self] id in self?.toggleSection(id) }
        stack.addArrangedSubview(header)
        let width = header.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -6)
        width.isActive = true
        header.widthConstraint = width
        headers[section.id] = header
        return header
    }

    /// Applies folded section ids restored from the persisted state without
    /// reporting a change back to the host.
    func restoreCollapsedSections(_ ids: Set<String>) {
        guard collapsedSections != ids else { return }
        collapsedSections = ids
        update(items: items)
    }

    func restoreCollapsedFolders(_ ids: Set<String>) {
        guard collapsedFolders != ids else { return }
        collapsedFolders = ids
        update(items: items)
    }

    private func toggleFolder(_ id: String) {
        if collapsedFolders.contains(id) {
            collapsedFolders.remove(id)
        } else {
            collapsedFolders.insert(id)
        }
        onCollapsedFoldersChange?(collapsedFolders)
        update(items: items)
    }

    private func toggleSection(_ id: String) {
        let collapsing = !collapsedSections.contains(id)
        PerformanceTrace.span(
            "ui.sidebar",
            collapsing ? "fold" : "unfold",
            metadata: ["section": id]
        ) {
            if collapsedSections.contains(id) {
                collapsedSections.remove(id)
            } else {
                collapsedSections.insert(id)
            }
            if sectionActivity[id] != nil {
                sectionActivity[id] = nil
            }
            onCollapsedSectionsChange?(collapsedSections)
            update(items: items)
        }
    }

    /// Reorders arranged subviews without removing them from the hierarchy:
    /// the clicked row/header must stay attached while AppKit tracks it.
    private func reconcileOrder(_ desired: [NSView]) {
        // Identity is the row's contract; a duplicated entry would make
        // AppKit remove the same view twice and raise.
        var seen: Set<ObjectIdentifier> = []
        let desired = desired.filter { seen.insert(ObjectIdentifier($0)).inserted }
        let current = stack.arrangedSubviews
        guard current.count != desired.count
            || zip(current, desired).contains(where: { $0 !== $1 })
        else { return }
        // A view can already have left the arrangement (NSStackView detaches
        // hidden views), so only remove the ones it still owns.
        let arranged = Set(current.map(ObjectIdentifier.init))
        for view in desired where arranged.contains(ObjectIdentifier(view)) {
            stack.removeArrangedSubview(view)
        }
        for (index, view) in desired.enumerated() {
            stack.insertArrangedSubview(view, at: index)
        }
    }

    private func configureActionStrip() {
        actionStrip.translatesAutoresizingMaskIntoConstraints = false
        actionButtons.orientation = .horizontal
        actionButtons.spacing = 2
        actionButtons.translatesAutoresizingMaskIntoConstraints = false
        actionStrip.addSubview(actionButtons)

        func configure(
            _ button: SidebarActionButton,
            symbol: String,
            tooltip: String,
            addToStack: Bool = true
        ) {
            button.translatesAutoresizingMaskIntoConstraints = false
            button.styleSheet = styleSheet
            button.isBordered = false
            button.title = ""
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageOnly
            button.toolTip = tooltip
            button.setAccessibilityLabel(tooltip)
            button.widthAnchor.constraint(equalToConstant: 24).isActive = true
            button.heightAnchor.constraint(equalToConstant: 22).isActive = true
            if addToStack {
                actionButtons.addArrangedSubview(button)
            }
        }

        configure(refreshButton, symbol: "arrow.clockwise", tooltip: L10n.tr("Refresh"))
        refreshButton.target = self
        refreshButton.action = #selector(refreshProjects)
        refreshButton.setAccessibilityLabel(L10n.tr("Refresh project groups"))

        configure(sortButton, symbol: "arrow.up.arrow.down", tooltip: "")
        sortButton.target = self
        sortButton.action = #selector(toggleSortOrder)
        updateSortButton()

        configure(documentSortButton, symbol: "list.bullet", tooltip: "")
        documentSortButton.target = self
        documentSortButton.action = #selector(cycleDocumentSort)
        updateDocumentSortButton()

        configure(
            foldersToggleButton,
            symbol: "folder.fill",
            tooltip: L10n.tr("Hide folders"),
            addToStack: false
        )
        foldersToggleButton.target = self
        foldersToggleButton.action = #selector(toggleFoldersVisible)
        updateFoldersToggleButton()

        configure(
            collapseAllButton,
            symbol: Self.collapseAllSymbol,
            tooltip: L10n.tr("Collapse all projects")
        )
        collapseAllButton.target = self
        collapseAllButton.action = #selector(collapseAllSections)

        configure(
            expandAllButton,
            symbol: Self.expandAllSymbol,
            tooltip: L10n.tr("Expand all projects")
        )
        expandAllButton.target = self
        expandAllButton.action = #selector(expandAllSections)

        configure(
            clearOrderButton,
            symbol: "number.circle",
            tooltip: L10n.tr("Clear opening-order numbers")
        )
        clearOrderButton.target = self
        clearOrderButton.action = #selector(clearOpeningOrder)

        NSLayoutConstraint.activate([
            actionStrip.heightAnchor.constraint(equalToConstant: 32),
            actionButtons.leadingAnchor.constraint(equalTo: actionStrip.leadingAnchor, constant: 8),
            actionButtons.trailingAnchor.constraint(lessThanOrEqualTo: actionStrip.trailingAnchor, constant: -8),
            actionButtons.centerYAnchor.constraint(equalTo: actionStrip.centerYAnchor),
        ])
        actionStrip.isHidden = true
    }

    @objc func clearOpeningOrder() {
        onClearOpeningOrder?()
    }

    /// Folds every rendered project and the Non-project section at once.
    @objc func collapseAllSections() {
        PerformanceTrace.span("ui.sidebar", "collapse-all") {
            let ids = Set(sections.map(\.id))
            guard !ids.isEmpty else { return }
            collapsedSections.formUnion(ids)
            onCollapsedSectionsChange?(collapsedSections)
            update(items: items)
        }
    }

    /// Unfolds every section, including any persisted folded project that is
    /// not currently rendered.
    @objc func expandAllSections() {
        PerformanceTrace.span("ui.sidebar", "expand-all") {
            guard !collapsedSections.isEmpty else { return }
            collapsedSections.removeAll()
            onCollapsedSectionsChange?(collapsedSections)
            update(items: items)
        }
    }

    @objc private func toggleSortOrder() {
        projectSortOrder = projectSortOrder == .openedFirst ? .alphabetical : .openedFirst
        onSortOrderChange?(projectSortOrder)
    }

    @objc private func cycleDocumentSort() {
        let all = DocumentSortOrder.allCases
        let index = all.firstIndex(of: documentSortOrder) ?? 0
        documentSortOrder = all[(index + 1) % all.count]
        onDocumentSortOrderChange?(documentSortOrder)
    }

    @objc func toggleFoldersVisible() {
        let next = !foldersVisible
        foldersVisible = next
        onFoldersVisibleChange?(next)
    }

    private func updateFoldersToggleButton() {
        foldersToggleButton.image = NSImage(
            systemSymbolName: foldersVisible ? "folder.fill" : "folder",
            accessibilityDescription: nil
        )
        let tooltip = foldersVisible ? L10n.tr("Hide folders") : L10n.tr("Show folders")
        foldersToggleButton.toolTip = tooltip
        foldersToggleButton.setAccessibilityLabel(tooltip)
    }

    private func makeFolderHeader(for folder: SidebarFolderRow) -> ProjectSectionHeaderView {
        let header = ProjectSectionHeaderView(sectionID: folder.id, styleSheet: styleSheet)
        header.onToggle = { [weak self] id in self?.toggleFolder(id) }
        stack.addArrangedSubview(header)
        let width = header.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -6)
        width.isActive = true
        header.widthConstraint = width
        headers[folder.id] = header
        return header
    }

    static let collapseAllSymbol = "rectangle.compress.vertical"
    static let expandAllSymbol = "rectangle.expand.vertical"

    static func documentSortSymbol(for order: DocumentSortOrder) -> String {
        switch order {
        case .workspace: return "list.bullet"
        case .openOrder: return "number.square"
        case .openOrderDescending: return "arrow.down.circle"
        case .title: return "textformat.abc"
        }
    }

    static func projectSortActionSymbol(for order: ProjectSortOrder) -> String {
        order == .alphabetical ? "clock.arrow.circlepath" : "arrow.up.arrow.down"
    }

    private func updateDocumentSortButton() {
        let symbol = Self.documentSortSymbol(for: documentSortOrder)
        documentSortButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        let tooltip = L10n.tr("Document order: %@", documentSortOrder.localizedTitle)
        documentSortButton.toolTip = tooltip
        documentSortButton.setAccessibilityLabel(tooltip)
    }

    /// The sort button shows the order it will switch *to*, so the glyph and
    /// tooltip always describe the next action.
    private func updateSortButton() {
        let alphabetical = projectSortOrder == .alphabetical
        sortButton.image = NSImage(
            systemSymbolName: Self.projectSortActionSymbol(for: projectSortOrder),
            accessibilityDescription: nil
        )
        let tooltip = alphabetical
            ? L10n.tr("Sort projects by first opened")
            : L10n.tr("Sort projects alphabetically")
        sortButton.toolTip = tooltip
        sortButton.setAccessibilityLabel(tooltip)
    }

    @objc func refreshProjects() {
        reloadProjects(withFeedback: true)
    }

    /// `feedback` is for the manual button only: a focus or timer refresh must
    /// not chirp or flash while the reader is doing something else.
    func reloadProjects(withFeedback feedback: Bool) {
        update(items: items)
        guard feedback else { return }
        if refreshVisualFeedbackEnabled { showRefreshConfirmation() }
        if refreshSoundEnabled { playRefreshSound() }
    }

    private func showRefreshConfirmation() {
        refreshFeedbackWorkItem?.cancel()
        refreshButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
        let work = DispatchWorkItem { [weak self] in
            self?.refreshButton.image = NSImage(
                systemSymbolName: "arrow.clockwise", accessibilityDescription: nil
            )
            self?.refreshFeedbackWorkItem = nil
        }
        refreshFeedbackWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func layoutActionStrip() {
        if column.arrangedSubviews.contains(actionStrip) {
            column.removeArrangedSubview(actionStrip)
            actionStrip.removeFromSuperview()
        }
        if footerColumn.arrangedSubviews.contains(actionStrip) {
            footerColumn.removeArrangedSubview(actionStrip)
            actionStrip.removeFromSuperview()
        }
        actionStripWidthConstraint?.isActive = false
        let target = actionPosition == .top ? column : footerColumn
        if actionPosition == .top {
            column.insertArrangedSubview(actionStrip, at: 0)
        } else {
            footerColumn.addArrangedSubview(actionStrip)
        }
        actionStripWidthConstraint = actionStrip.widthAnchor.constraint(equalTo: target.widthAnchor)
        actionStripWidthConstraint?.isActive = true
        needsLayout = true
    }

    private func applyStyle() {
        layer?.backgroundColor = styleSheet.surface.cgColor
        column.layer?.backgroundColor = styleSheet.surface.cgColor
        footerColumn.layer?.backgroundColor = styleSheet.surface.cgColor
        separator.layer?.backgroundColor = styleSheet.rule.cgColor
        for button in [refreshButton, sortButton, documentSortButton, collapseAllButton, expandAllButton, clearOrderButton] {
            button.styleSheet = styleSheet
        }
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
final class SidebarResizeHandle: NSView {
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

/// Small rounded count badge with explicitly centered digit drawing.
///
/// NSTextField's cell metrics left digits visually high/low inside a 14 pt
/// badge. Drawing the text from an explicit centered rect keeps the number in
/// the optical middle for every digit count and pill width.
@MainActor
final class SidebarCountBadgeView: NSView {
    var value: String = "" {
        didSet {
            guard value != oldValue else { return }
            isHidden = value.isEmpty
            needsDisplay = true
        }
    }
    var font: NSFont = .monospacedDigitSystemFont(ofSize: 9, weight: .bold) {
        didSet { needsDisplay = true }
    }
    var fillColor: NSColor = .white {
        didSet {
            layer?.backgroundColor = fillColor.cgColor
            needsDisplay = true
        }
    }
    var textColor: NSColor = .white {
        didSet { needsDisplay = true }
    }
    var badgeCornerRadius: CGFloat = 7 {
        didSet {
            layer?.cornerRadius = badgeCornerRadius
            layer?.cornerCurve = .continuous
        }
    }

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        setAccessibilityElement(false)
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    private var attributedText: NSAttributedString {
        NSAttributedString(string: value, attributes: [
            .font: font,
            .foregroundColor: textColor,
        ])
    }

    var textDrawRectForTesting: NSRect {
        let size = attributedText.size()
        return NSRect(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !value.isEmpty else { return }
        let rect = textDrawRectForTesting
        attributedText.draw(at: rect.origin)
    }
}

/// A collapsible project header above its indented document rows.
@MainActor
private final class ProjectSectionHeaderView: NSView {
    let sectionID: String
    var styleSheet: StyleSheet { didSet { applyStyle() } }
    var widthConstraint: NSLayoutConstraint?
    var onToggle: ((String) -> Void)?
    var chevronLeading: NSLayoutConstraint!
    var indentation: CGFloat = 0 {
        didSet {
            guard indentation != oldValue else { return }
            chevronLeading?.constant = 8 + indentation
            needsLayout = true
        }
    }

    private let chevron = NSImageView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let activityBadge = SidebarCountBadgeView()
    private var activityBadgeWidth: NSLayoutConstraint!
    private let countLabel = SidebarCountBadgeView()
    private var countBadgeWidth: NSLayoutConstraint!
    private var isCollapsed = false
    private var isHovered = false { didSet { applyStyle() } }
    private var trackingArea: NSTrackingArea?

    init(sectionID: String, styleSheet: StyleSheet) {
        self.sectionID = sectionID
        self.styleSheet = styleSheet
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous

        chevron.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        chevron.imageScaling = .scaleProportionallyDown
        iconView.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        iconView.imageScaling = .scaleProportionallyDown
        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        // The total document count is a Dock-style red badge; the optional
        // activity badge uses the theme accent so the two counts never read
        // as duplicate red badges.
        countLabel.font = .monospacedDigitSystemFont(ofSize: 9, weight: .bold)
        countLabel.textColor = .white
        countLabel.badgeCornerRadius = 7
        countLabel.isHidden = true
        activityBadge.font = .monospacedDigitSystemFont(ofSize: 9, weight: .bold)
        activityBadge.textColor = .white
        activityBadge.badgeCornerRadius = 7
        activityBadge.isHidden = true

        for view in [chevron, iconView, titleLabel, activityBadge, countLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        activityBadgeWidth = activityBadge.widthAnchor.constraint(equalToConstant: 0)
        countBadgeWidth = countLabel.widthAnchor.constraint(equalToConstant: 0)
        chevronLeading = chevron.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            chevronLeading,
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 10),
            iconView.leadingAnchor.constraint(equalTo: chevron.trailingAnchor, constant: 5),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            activityBadge.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 4),
            activityBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            activityBadge.heightAnchor.constraint(equalToConstant: 14),
            activityBadgeWidth,
            countLabel.leadingAnchor.constraint(equalTo: activityBadge.trailingAnchor, constant: 4),
            countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            countLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            countLabel.heightAnchor.constraint(equalToConstant: 14),
            countBadgeWidth,
        ])
        applyStyle()
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { nil }

    func update(
        title: String,
        documentCount: Int,
        isCollapsed: Bool,
        activityCount: Int = 0,
        indentation: CGFloat = 0
    ) {
        self.indentation = indentation
        titleLabel.stringValue = title
        let shownCount = max(0, documentCount)
        countLabel.value = shownCount > 0 ? "\(shownCount)" : ""
        countLabel.isHidden = shownCount == 0
        countBadgeWidth.constant = shownCount > 0
            ? max(16, CGFloat(shownCount.description.count * 6 + 6)) : 0
        let shownActivity = max(0, activityCount)
        activityBadge.value = shownActivity > 0 ? "\(shownActivity)" : ""
        activityBadge.isHidden = shownActivity == 0
        activityBadgeWidth.constant = shownActivity > 0 ? max(16, CGFloat(shownActivity.description.count * 6 + 6)) : 0
        if self.isCollapsed != isCollapsed {
            self.isCollapsed = isCollapsed
            chevron.image = NSImage(
                systemSymbolName: isCollapsed ? "chevron.right" : "chevron.down",
                accessibilityDescription: nil
            )
        }
        let activityLabel = shownActivity > 0
            ? ", \(L10n.tr("%lld new or updated documents", shownActivity))" : ""
        let countDescription = L10n.tr("%lld open documents", shownCount)
        setAccessibilityLabel("\(title), \(countDescription)\(activityLabel)")
        setAccessibilityValue(isCollapsed ? L10n.tr("Collapsed") : L10n.tr("Expanded"))
        setAccessibilityHelp(isCollapsed ? L10n.tr("Expand project") : L10n.tr("Collapse project"))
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
    override func mouseDown(with event: NSEvent) { onToggle?(sectionID) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func clearHoverHighlight() { isHovered = false }

#if DEBUG
    func setHoveredForTesting(_ hovered: Bool) { isHovered = hovered }
    var isHoveredForTesting: Bool { isHovered }
    var activityBadgeValueForTesting: String? {
        activityBadge.isHidden ? nil : activityBadge.value
    }
    var countBadgeValueForTesting: String? {
        countLabel.isHidden ? nil : countLabel.value
    }
    var countBadgeCornerRadiusForTesting: CGFloat { countLabel.badgeCornerRadius }
    var countBadgeBackgroundColorForTesting: CGColor? { countLabel.layer?.backgroundColor }
    var activityBadgeBackgroundColorForTesting: CGColor? { activityBadge.layer?.backgroundColor }
    var countBadgeTextDrawRectForTesting: NSRect { countLabel.textDrawRectForTesting }
    var activityBadgeTextDrawRectForTesting: NSRect { activityBadge.textDrawRectForTesting }
    var countBadgeFrameForTesting: NSRect { countLabel.frame }
    var activityBadgeFrameForTesting: NSRect { activityBadge.frame }
    var countBadgeFrameInHeaderForTesting: NSRect {
        countLabel.convert(countLabel.bounds, to: self)
    }
    var activityBadgeFrameInHeaderForTesting: NSRect {
        activityBadge.convert(activityBadge.bounds, to: self)
    }
#endif

    private func applyStyle() {
        titleLabel.textColor = styleSheet.textSecondary
        countLabel.textColor = .white
        countLabel.fillColor = styleSheet.calloutColor(.danger)
        countLabel.layer?.backgroundColor = styleSheet.calloutColor(.danger).cgColor
        activityBadge.textColor = .white
        activityBadge.fillColor = styleSheet.accent
        activityBadge.layer?.backgroundColor = styleSheet.accent.cgColor
        chevron.contentTintColor = styleSheet.textFaint
        iconView.contentTintColor = styleSheet.textFaint
        layer?.backgroundColor = isHovered
            ? styleSheet.text.withAlphaComponent(0.05).cgColor
            : NSColor.clear.cgColor
    }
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
            badgeTrailingExpanded.isActive = !isCollapsed
            badgeTrailingCollapsed.isActive = isCollapsed
            needsLayout = true
        }
    }
    var onSelect: ((ObjectIdentifier) -> Void)?
    var onClose: ((ObjectIdentifier) -> Void)?
    var contextMenuProvider: ((ObjectIdentifier) -> NSMenu?)?
    /// Extra leading inset when the row is a child of a project section.
    var indentation: CGFloat = 0 {
        didSet {
            guard indentation != oldValue else { return }
            iconLeading.constant = 10 + indentation
            needsLayout = true
        }
    }

    private(set) var item: OpenDocumentsModel.Item
    var widthConstraint: NSLayoutConstraint?
    private var iconLeading: NSLayoutConstraint!
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let textStack = NSStackView()
    private let orderBadge = SidebarCountBadgeView()
    private var badgeTrailingExpanded: NSLayoutConstraint!
    private var badgeTrailingCollapsed: NSLayoutConstraint!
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

        orderBadge.font = .monospacedDigitSystemFont(ofSize: 9, weight: .medium)
        orderBadge.badgeCornerRadius = 3
        orderBadge.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(textStack)
        addSubview(orderBadge)
        addSubview(closeButton)

        let expandedHeight: CGFloat = 44
        iconLeading = iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: expandedHeight),
            iconLeading,
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 9),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: orderBadge.leadingAnchor, constant: -4),

            orderBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            orderBadge.widthAnchor.constraint(equalToConstant: 16),
            orderBadge.heightAnchor.constraint(equalToConstant: 13),

            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
            closeButton.heightAnchor.constraint(equalToConstant: 18),
        ])
        badgeTrailingExpanded = orderBadge.trailingAnchor.constraint(
            equalTo: closeButton.leadingAnchor, constant: -2
        )
        badgeTrailingCollapsed = orderBadge.trailingAnchor.constraint(
            equalTo: trailingAnchor, constant: -3
        )
        badgeTrailingExpanded.isActive = true

        isCollapsed = collapsed
        applyStyle()
        setAccessibilityRole(.button)
        orderBadge.value = item.openOrder > 0 ? "\(item.openOrder)" : ""
        orderBadge.isHidden = item.openOrder <= 0
        setAccessibilityLabel(accessibilityText)
        toolTip = item.url?.path ?? item.title
    }

    private var accessibilityText: String {
        var parts = [item.title]
        if !item.subtitle.isEmpty { parts.append(item.subtitle) }
        if item.openOrder > 0 {
            parts.append(L10n.tr("opened #%lld", item.openOrder))
        }
        return parts.joined(separator: ", ")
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
        orderBadge.value = newItem.openOrder > 0 ? "\(newItem.openOrder)" : ""
        orderBadge.isHidden = newItem.openOrder <= 0
        if previous.url != newItem.url {
            iconView.image = newItem.url.map { NSWorkspace.shared.icon(forFile: $0.path) }
                ?? NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
        }
        setAccessibilityLabel(accessibilityText)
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

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenuProvider?(id)
    }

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

    func clearHoverHighlight() { isHovered = false }
    var badgeTextForTesting: String { orderBadge.value }
    var badgeTextDrawRectForTesting: NSRect { orderBadge.textDrawRectForTesting }
    var indentationForTesting: CGFloat { indentation }

#if DEBUG
    func setHoveredForTesting(_ hovered: Bool) { isHovered = hovered }
    var isHoveredForTesting: Bool { isHovered }
#endif

    private func applyStyle() {
        titleLabel.textColor = styleSheet.text
        subtitleLabel.textColor = styleSheet.textFaint
        orderBadge.textColor = styleSheet.textFaint
        orderBadge.fillColor = styleSheet.text.withAlphaComponent(0.08)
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
