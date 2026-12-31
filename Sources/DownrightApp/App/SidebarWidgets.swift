import AppKit
import MarkdownRender

/// One widget's persisted configuration. Array order in Preferences is the
/// reader's chosen order; widgets are assigned to a physical sidebar side.
struct SidebarWidgetSetting: Codable, Equatable, Sendable {
    static let documentStatsID = "document-stats"
    static let outlineID = "document-outline"
    static let defaults = [
        SidebarWidgetSetting(id: documentStatsID, enabled: false, position: .left),
        SidebarWidgetSetting(id: outlineID, enabled: false, position: .left),
    ]

    let id: String
    var enabled: Bool
    var position: VerticalTabsPosition
    /// Optional reader-chosen widget body height in points. `nil` keeps the
    /// widget's content-fitted height. Optional so settings files written
    /// before height resizing decode unchanged.
    var height: CGFloat? = nil

    init(
        id: String,
        enabled: Bool,
        position: VerticalTabsPosition,
        height: CGFloat? = nil
    ) {
        self.id = id
        self.enabled = enabled
        self.position = position
        self.height = height
    }
}

/// The extension point for sidebar widgets.
///
/// A widget owns its content view and receives the active theme and collapsed
/// rail state. Adding a widget means registering a `SidebarWidgetDefinition`
/// with a stable id; neither the open-documents tree nor the sidebar layout
/// needs to know about it.
@MainActor
protocol SidebarWidget: AnyObject {
    var widgetView: NSView { get }
    func applyStyleSheet(_ styleSheet: StyleSheet)
    func setCollapsed(_ collapsed: Bool)
    func refresh()
}

extension SidebarWidget {
    func refresh() {}
}

struct SidebarWidgetDefinition {
    let id: String
    let title: String
    let systemImage: String
    /// One-line explanation shown in the widget picker and accessibility help.
    let summary: String
    /// A compact text preview of what the widget shows in the sidebar.
    let previewLines: [String]
    let makeWidget: @MainActor () -> SidebarWidget

    init(
        id: String,
        title: String,
        systemImage: String,
        summary: String = "",
        previewLines: [String] = [],
        makeWidget: @escaping @MainActor () -> SidebarWidget
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.summary = summary
        self.previewLines = previewLines
        self.makeWidget = makeWidget
    }
}

@MainActor
final class SidebarWidgetRegistry {
    static let shared = SidebarWidgetRegistry()

    private(set) var definitions: [SidebarWidgetDefinition]

    static var builtInDefinitions: [SidebarWidgetDefinition] {
        [
            SidebarWidgetDefinition(
                id: SidebarWidgetSetting.documentStatsID,
                title: L10n.tr("Document statistics"),
                systemImage: "doc.text",
                summary: L10n.tr("Shows the active document title, word count and reading time."),
                previewLines: [
                    L10n.tr("Document title"),
                    L10n.tr("420 words · 2 min read"),
                ],
                makeWidget: { DocumentStatsWidget() }
            ),
            SidebarWidgetDefinition(
                id: SidebarWidgetSetting.outlineID,
                title: L10n.tr("Outline"),
                systemImage: "list.bullet.indent",
                summary: L10n.tr("Lists the active document headings and jumps to them."),
                previewLines: [
                    L10n.tr("Heading 1"),
                    "  " + L10n.tr("Heading 2"),
                ],
                makeWidget: { SidebarOutlineWidget() }
            ),
        ]
    }

    init(definitions: [SidebarWidgetDefinition]? = nil) {
        self.definitions = definitions ?? Self.builtInDefinitions
    }

    func register(_ definition: SidebarWidgetDefinition) {
        if let index = definitions.firstIndex(where: { $0.id == definition.id }) {
            definitions[index] = definition
        } else {
            definitions.append(definition)
        }
    }

    func definition(for id: String) -> SidebarWidgetDefinition? {
        definitions.first { $0.id == id }
    }
}

/// Reconciles saved widget settings with the registered widgets: unknown
/// saved ids are ignored and newly registered widgets are appended disabled.
@MainActor
enum SidebarWidgetPreferences {
    static func resolved(
        _ saved: [SidebarWidgetSetting],
        registry: SidebarWidgetRegistry = .shared
    ) -> [SidebarWidgetSetting] {
        var result: [SidebarWidgetSetting] = []
        var seen: Set<String> = []
        for setting in saved {
            guard registry.definition(for: setting.id) != nil, !seen.contains(setting.id) else { continue }
            result.append(setting)
            seen.insert(setting.id)
        }
        for definition in registry.definitions where !seen.contains(definition.id) {
            result.append(
                SidebarWidgetSetting(id: definition.id, enabled: false, position: .left)
            )
        }
        return result
    }

    static func updating(
        _ saved: [SidebarWidgetSetting],
        id: String,
        registry: SidebarWidgetRegistry = .shared,
        _ mutate: (inout SidebarWidgetSetting) -> Void
    ) -> [SidebarWidgetSetting] {
        var settings = resolved(saved, registry: registry)
        guard let index = settings.firstIndex(where: { $0.id == id }) else { return settings }
        mutate(&settings[index])
        return settings
    }

    /// Adds a widget to the sidebar side that requested it (enabling it and
    /// placing it there if it was previously on the other side).
    static func adding(
        _ saved: [SidebarWidgetSetting],
        id: String,
        side: VerticalTabsPosition,
        registry: SidebarWidgetRegistry = .shared
    ) -> [SidebarWidgetSetting] {
        updating(saved, id: id, registry: registry) { setting in
            setting.enabled = true
            setting.position = side
        }
    }

    /// Removes a widget from the visible sidebars without forgetting its row
    /// in Settings, so it can be added again later.
    static func removing(
        _ saved: [SidebarWidgetSetting],
        id: String,
        registry: SidebarWidgetRegistry = .shared
    ) -> [SidebarWidgetSetting] {
        updating(saved, id: id, registry: registry) { setting in
            setting.enabled = false
        }
    }

    static func settingHeight(
        _ saved: [SidebarWidgetSetting],
        id: String,
        height: CGFloat,
        registry: SidebarWidgetRegistry = .shared
    ) -> [SidebarWidgetSetting] {
        updating(saved, id: id, registry: registry) { setting in
            setting.height = height
        }
    }

    static func moving(
        _ saved: [SidebarWidgetSetting],
        id: String,
        by delta: Int,
        registry: SidebarWidgetRegistry = .shared
    ) -> [SidebarWidgetSetting] {
        var settings = resolved(saved, registry: registry)
        guard let index = settings.firstIndex(where: { $0.id == id }),
              settings.indices.contains(index + delta) else { return settings }
        let item = settings.remove(at: index)
        settings.insert(item, at: index + delta)
        return settings
    }
}

/// Hosts the enabled widgets assigned to one physical sidebar side.
@MainActor
final class SidebarWidgetHostView: NSStackView {
    var styleSheet: StyleSheet {
        didSet {
            guard styleSheet != oldValue else { return }
            applyStyle()
        }
    }

    var isCollapsed: Bool = false {
        didSet {
            guard isCollapsed != oldValue else { return }
            rebuild()
        }
    }

    /// A fully hidden sidebar suppresses widgets entirely instead of showing
    /// compact rail items. Internal to the collapse strategy integration.
    var isSuppressedByCollapse: Bool = false {
        didSet {
            guard isSuppressedByCollapse != oldValue else { return }
            if isSuppressedByCollapse {
                // The sidebar itself is hidden by the hidden collapse strategy.
                // Keep the rendered cards and widgets alive so reopening the
                // sidebar does not recreate tables, scroll views and layers.
                isHidden = true
                invalidateIntrinsicContentSize()
            } else if !activeDefinitions.isEmpty,
                      renderedDefinitionIDs == activeDefinitions.map(\.id) {
                isHidden = false
                invalidateIntrinsicContentSize()
            } else {
                rebuild()
            }
        }
    }

    /// Called whenever the active widget set for this side changes, so the
    /// sidebar can show or hide its empty-state add button.
    var onActiveWidgetsChange: (() -> Void)?

    private(set) var side: VerticalTabsPosition = .left
    private var registry: SidebarWidgetRegistry = .shared
    private var activeDefinitions: [SidebarWidgetDefinition] = []
    private var renderedDefinitionIDs: [String] = []
    private var settings: [SidebarWidgetSetting] = []
    private var collapsedWidgetIDs: Set<String> = []
    private var widgets: [String: SidebarWidget] = [:]
    private var cards: [String: SidebarWidgetCardView] = [:]
    private var railItems: [String: SidebarWidgetRailItem] = [:]
    private var observer: NSObjectProtocol?
    private var widgetPickerPopover: NSPopover?

    init(styleSheet: StyleSheet) {
        self.styleSheet = styleSheet
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 0
        detachesHiddenViews = true
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        isHidden = true
        observer = NotificationCenter.default.addObserver(
            forName: OpenDocumentsModel.didChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshWidgets() }
        }
        applyStyle()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var hasActiveWidgets: Bool { !activeDefinitions.isEmpty }
    var widgetIDsForTesting: [String] { activeDefinitions.map(\.id) }
    var cardCountForTesting: Int { cards.count }
    var railItemCountForTesting: Int { railItems.count }
    var activeWidgetsForTesting: [String: SidebarWidget] { widgets }
    var cardTitlesForTesting: [String] {
        arrangedSubviews.compactMap { ($0 as? SidebarWidgetCardView)?.titleForTesting }
    }
    var railLabelsForTesting: [String] {
        arrangedSubviews.compactMap { ($0 as? SidebarWidgetRailItem)?.accessibilityLabel() }
    }
    func cardTitleColorForTesting(_ id: String) -> NSColor? {
        cards[id]?.titleColorForTesting
    }
    func cardForTesting(_ id: String) -> NSView? {
        cards[id]
    }
    func cardIsCollapsedForTesting(_ id: String) -> Bool? {
        cards[id]?.isSectionCollapsedForTesting
    }
    func cardWidgetViewIsHiddenForTesting(_ id: String) -> Bool? {
        cards[id]?.widgetViewIsHiddenForTesting
    }
    func cardHeaderIsVisibleForTesting(_ id: String) -> Bool? {
        cards[id]?.headerIsVisibleForTesting
    }
    func cardOverflowMenuTitlesForTesting(_ id: String) -> [String] {
        cards[id]?.overflowMenuTitlesForTesting ?? []
    }
    func cardOverflowMenuEnabledStatesForTesting(_ id: String) -> [Bool] {
        cards[id]?.overflowMenuEnabledStatesForTesting ?? []
    }
    func toggleCardSectionForTesting(_ id: String) {
        toggleCollapse(id)
    }
    func cardBodyHeightForTesting(_ id: String) -> CGFloat? {
        cards[id]?.bodyHeightForTesting
    }
    func cardResizeHandleWindowFrameForTesting(_ id: String) -> NSRect? {
        cards[id]?.resizeHandleWindowFrameForTesting
    }
    func cardResizeHandleIsHiddenForTesting(_ id: String) -> Bool? {
        cards[id]?.resizeHandleIsHiddenForTesting
    }
#if DEBUG
    func dragCardHeightForTesting(_ id: String, by delta: CGFloat, finished: Bool = true) {
        cards[id]?.dragBodyHeightForTesting(by: delta, finished: finished)
    }
#endif
    func performCardActionForTesting(_ id: String, _ action: SidebarWidgetCardAction) {
        cards[id]?.performOverflowActionForTesting(action)
    }
    var isWidgetPickerShownForTesting: Bool { widgetPickerPopover?.isShown == true }

    func configure(
        settings: [SidebarWidgetSetting],
        side: VerticalTabsPosition,
        registry: SidebarWidgetRegistry = .shared
    ) {
        let resolved = SidebarWidgetPreferences.resolved(settings, registry: registry)
        let previousSettings = self.settings
        self.settings = resolved
        let next = resolved
            .filter { $0.enabled && $0.position == side }
            .compactMap { registry.definition(for: $0.id) }
        self.side = side
        let sameRegistry = self.registry === registry
        self.registry = registry
        let sameDefinitionIDs = next.map(\.id) == activeDefinitions.map(\.id)
        if sameRegistry && sameDefinitionIDs {
            if resolved != previousSettings {
                applyHeights()
            }
            if renderedDefinitionIDs != activeDefinitions.map(\.id) {
                rebuild()
            }
            return
        }
        activeDefinitions = next
        rebuild()
        onActiveWidgetsChange?()
    }

    func refreshWidgets() {
        widgets.values.forEach { $0.refresh() }
        invalidateIntrinsicContentSize()
    }

    /// Adds a widget to the physical sidebar side this host belongs to and
    /// persists the resolved widget order/placement.
    func addWidget(id: String) {
        guard registry.definition(for: id) != nil else { return }
        let updated = SidebarWidgetPreferences.adding(
            settings, id: id, side: side, registry: registry
        )
        persist(updated)
    }

    /// Hides a widget from the sidebars while keeping its Settings row.
    func removeWidget(id: String) {
        guard registry.definition(for: id) != nil else { return }
        collapsedWidgetIDs.remove(id)
        let updated = SidebarWidgetPreferences.removing(settings, id: id, registry: registry)
        persist(updated)
    }

    func moveWidget(id: String, by delta: Int) {
        guard registry.definition(for: id) != nil else { return }
        let updated = SidebarWidgetPreferences.moving(
            settings, id: id, by: delta, registry: registry
        )
        persist(updated)
    }

    private func persist(_ updated: [SidebarWidgetSetting]) {
        Preferences.shared.update { $0.sidebarWidgets = updated }
        configure(settings: Preferences.shared.values.sidebarWidgets, side: side, registry: registry)
    }

    private func updateWidgetHeight(id: String, height: CGFloat, persist: Bool) {
        PerformanceTrace.span(
            "ui.sidebar.widget", persist ? "drag-end" : "drag-update",
            metadata: ["widget": id]
        ) {
            let clamped = SidebarWidgetCardView.clampedBodyHeight(height)
            let previousHeight = settings.first { $0.id == id }?.height
            if let index = settings.firstIndex(where: { $0.id == id }) {
                settings[index].height = clamped
            }
            if let card = cards[id], card.preferredBodyHeight != clamped {
                card.setPreferredBodyHeight(clamped)
            }
            if previousHeight != clamped {
                invalidateIntrinsicContentSize()
            }
            guard persist else { return }
            let updated = SidebarWidgetPreferences.settingHeight(
                settings, id: id, height: clamped, registry: registry
            )
            Preferences.shared.update { $0.sidebarWidgets = updated }
        }
    }

    private func applyHeights() {
        for (id, card) in cards {
            card.setPreferredBodyHeight(settings.first { $0.id == id }?.height)
        }
        invalidateIntrinsicContentSize()
    }

    /// Builds the widget picker for this host's registry and current side.
    func makeWidgetPickerView() -> SidebarWidgetPickerView {
        SidebarWidgetPickerView(
            definitions: registry.definitions,
            activeIDs: Set(activeDefinitions.map(\.id)),
            styleSheet: styleSheet
        ) { [weak self] id in
            guard let self else { return }
            self.widgetPickerPopover?.close()
            self.widgetPickerPopover = nil
            self.addWidget(id: id)
        }
    }

    func presentWidgetPicker(from anchor: NSView) {
        guard anchor.window != nil else { return }
        let picker = makeWidgetPickerView()
        let controller = NSViewController()
        controller.view = picker
        let size = picker.preferredSize
        controller.preferredContentSize = size
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.contentSize = size
        widgetPickerPopover?.close()
        widgetPickerPopover = popover
        popover.show(
            relativeTo: anchor.bounds,
            of: anchor,
            preferredEdge: side == .left ? .maxX : .minX
        )
    }

    private func toggleCollapse(_ id: String) {
        let collapsed: Bool
        if collapsedWidgetIDs.contains(id) {
            collapsedWidgetIDs.remove(id)
            collapsed = false
        } else {
            collapsedWidgetIDs.insert(id)
            collapsed = true
        }
        cards[id]?.setSectionCollapsed(collapsed)
    }

    private func perform(_ action: SidebarWidgetCardAction, id: String, anchor: NSView) {
        switch action {
        case .addWidget:
            presentWidgetPicker(from: anchor)
        case .moveUp:
            moveWidget(id: id, by: -1)
        case .moveDown:
            moveWidget(id: id, by: 1)
        case .remove:
            removeWidget(id: id)
        }
    }

    private func rebuild() {
        let nextIDs = activeDefinitions.map(\.id)
        if activeDefinitions.isEmpty {
            clearRenderedViews()
            isHidden = true
            invalidateIntrinsicContentSize()
            return
        }
        if isSuppressedByCollapse {
            if renderedDefinitionIDs != nextIDs { clearRenderedViews() }
            isHidden = true
            invalidateIntrinsicContentSize()
            return
        }
        clearRenderedViews()
        isHidden = false
        spacing = isCollapsed ? 4 : 0
        alignment = isCollapsed ? .centerX : .leading
        for (index, definition) in activeDefinitions.enumerated() {
            let widget = definition.makeWidget()
            widget.applyStyleSheet(styleSheet)
            widget.setCollapsed(isCollapsed)
            widgets[definition.id] = widget
            if isCollapsed {
                let rail = SidebarWidgetRailItem(
                    definition: definition,
                    styleSheet: styleSheet
                )
                railItems[definition.id] = rail
                addArrangedSubview(rail)
            } else {
                let card = SidebarWidgetCardView(
                    definition: definition,
                    widget: widget,
                    styleSheet: styleSheet,
                    isCollapsed: collapsedWidgetIDs.contains(definition.id),
                    preferredHeight: settings.first { $0.id == definition.id }?.height,
                    canMoveUp: index > 0,
                    canMoveDown: index < activeDefinitions.count - 1,
                    onToggleCollapse: { [weak self] in self?.toggleCollapse(definition.id) },
                    onAction: { [weak self] action, anchor in
                        self?.perform(action, id: definition.id, anchor: anchor)
                    },
                    onHeightChange: { [weak self] height, finished in
                        self?.updateWidgetHeight(
                            id: definition.id, height: height, persist: finished
                        )
                    }
                )
                cards[definition.id] = card
                addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            }
        }
        renderedDefinitionIDs = nextIDs
        invalidateIntrinsicContentSize()
    }

    private func clearRenderedViews() {
        for view in arrangedSubviews {
            removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        widgets.removeAll()
        cards.removeAll()
        railItems.removeAll()
        renderedDefinitionIDs = []
    }

    private func applyStyle() {
        layer?.backgroundColor = styleSheet.surface.cgColor
        cards.values.forEach { $0.styleSheet = styleSheet }
        railItems.values.forEach { $0.styleSheet = styleSheet }
        widgets.values.forEach { $0.applyStyleSheet(styleSheet) }
        if renderedDefinitionIDs == activeDefinitions.map(\.id), !activeDefinitions.isEmpty {
            isHidden = isSuppressedByCollapse
        }
    }
}

enum SidebarWidgetCardAction {
    case addWidget
    case moveUp
    case moveDown
    case remove
}

/// VS Code-style section header: disclosure chevron, icon, title, and an
/// overflow menu for adding, reordering, or removing the widget.
@MainActor
final class SidebarWidgetSectionHeaderView: NSView {
    var styleSheet: StyleSheet {
        didSet {
            guard styleSheet != oldValue else { return }
            applyStyle()
        }
    }

    let disclosureButton = NSButton()
    let overflowButton = NSButton()
    let titleLabel = NSTextField(labelWithString: "")
    let iconView = NSImageView()
    private let definitionTitle: String
    private let overflowMenu = NSMenu()
    private let moveUpItem = NSMenuItem()
    private let moveDownItem = NSMenuItem()
    private let onToggleCollapse: () -> Void
    private let onAction: (SidebarWidgetCardAction, NSView) -> Void
    private var isCollapsed: Bool
    private var hovering = false
    private var trackingArea: NSTrackingArea?

    var titleForTesting: String { titleLabel.stringValue }
    var titleColorForTesting: NSColor? { titleLabel.textColor }
    var overflowMenuTitlesForTesting: [String] {
        overflowMenu.items.filter { !$0.isSeparatorItem }.map(\.title)
    }
    var overflowMenuEnabledStatesForTesting: [Bool] {
        overflowMenu.items.filter { !$0.isSeparatorItem }.map(\.isEnabled)
    }

    init(
        definition: SidebarWidgetDefinition,
        styleSheet: StyleSheet,
        isCollapsed: Bool,
        canMoveUp: Bool,
        canMoveDown: Bool,
        onToggleCollapse: @escaping () -> Void,
        onAction: @escaping (SidebarWidgetCardAction, NSView) -> Void
    ) {
        self.styleSheet = styleSheet
        self.definitionTitle = definition.title
        self.isCollapsed = isCollapsed
        self.onToggleCollapse = onToggleCollapse
        self.onAction = onAction
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 4

        disclosureButton.translatesAutoresizingMaskIntoConstraints = false
        disclosureButton.isBordered = false
        disclosureButton.bezelStyle = .accessoryBarAction
        disclosureButton.focusRingType = .default
        disclosureButton.title = ""
        disclosureButton.imagePosition = .imageOnly
        disclosureButton.imageScaling = .scaleProportionallyDown
        disclosureButton.image = chevronImage(collapsed: isCollapsed)
        disclosureButton.target = self
        disclosureButton.action = #selector(toggleCollapsed)
        updateDisclosureAccessibility()
        addSubview(disclosureButton)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSImage(
            systemSymbolName: definition.systemImage,
            accessibilityDescription: nil
        )
        iconView.imageScaling = .scaleProportionallyDown
        iconView.setAccessibilityElement(false)
        addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.stringValue = definition.title
        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(titleLabel)

        overflowButton.translatesAutoresizingMaskIntoConstraints = false
        overflowButton.isBordered = false
        overflowButton.bezelStyle = .accessoryBarAction
        overflowButton.focusRingType = .default
        overflowButton.title = ""
        overflowButton.imagePosition = .imageOnly
        overflowButton.imageScaling = .scaleProportionallyDown
        overflowButton.image = NSImage(
            systemSymbolName: "ellipsis",
            accessibilityDescription: nil
        )?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        overflowButton.toolTip = L10n.tr("Widget actions")
        overflowButton.setAccessibilityLabel(L10n.tr("Widget actions"))
        overflowButton.target = self
        overflowButton.action = #selector(showOverflowMenu)
        addSubview(overflowButton)

        let addItem = NSMenuItem(
            title: L10n.tr("Add Widget…"),
            action: #selector(menuAddWidget),
            keyEquivalent: ""
        )
        addItem.target = self
        overflowMenu.addItem(addItem)
        overflowMenu.addItem(.separator())
        moveUpItem.title = L10n.tr("Move %@ up", definition.title)
        moveUpItem.action = #selector(menuMoveUp)
        moveUpItem.target = self
        moveUpItem.isEnabled = canMoveUp
        overflowMenu.addItem(moveUpItem)
        moveDownItem.title = L10n.tr("Move %@ down", definition.title)
        moveDownItem.action = #selector(menuMoveDown)
        moveDownItem.target = self
        moveDownItem.isEnabled = canMoveDown
        overflowMenu.addItem(moveDownItem)
        overflowMenu.addItem(.separator())
        let removeItem = NSMenuItem(
            title: L10n.tr("Remove from Sidebar"),
            action: #selector(menuRemove),
            keyEquivalent: ""
        )
        removeItem.target = self
        overflowMenu.addItem(removeItem)

        NSLayoutConstraint.activate([
            disclosureButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            disclosureButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            disclosureButton.widthAnchor.constraint(equalToConstant: 18),
            disclosureButton.heightAnchor.constraint(equalToConstant: 20),

            iconView.leadingAnchor.constraint(equalTo: disclosureButton.trailingAnchor, constant: 2),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 5),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: overflowButton.leadingAnchor, constant: -4),

            overflowButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            overflowButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            overflowButton.widthAnchor.constraint(equalToConstant: 22),
            overflowButton.heightAnchor.constraint(equalToConstant: 20),
        ])
        setAccessibilityRole(.group)
        setAccessibilityLabel(definition.title)
        applyStyle()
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

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        updateHover()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        updateHover()
    }

    func setCollapsed(_ collapsed: Bool) {
        isCollapsed = collapsed
        disclosureButton.image = chevronImage(collapsed: collapsed)
        updateDisclosureAccessibility()
    }

    func performActionForTesting(_ action: SidebarWidgetCardAction) {
        switch action {
        case .addWidget: onAction(action, overflowButton)
        case .moveUp: onAction(action, overflowButton)
        case .moveDown: onAction(action, overflowButton)
        case .remove: onAction(action, overflowButton)
        }
    }

    private func chevronImage(collapsed: Bool) -> NSImage? {
        NSImage(
            systemSymbolName: collapsed ? "chevron.right" : "chevron.down",
            accessibilityDescription: nil
        )?.withSymbolConfiguration(.init(pointSize: 8, weight: .semibold))
    }

    private func updateDisclosureAccessibility() {
        let label = isCollapsed
            ? L10n.tr("Expand %@", definitionTitle)
            : L10n.tr("Collapse %@", definitionTitle)
        disclosureButton.toolTip = label
        disclosureButton.setAccessibilityLabel(label)
    }

    @objc private func toggleCollapsed() {
        onToggleCollapse()
    }

    @objc private func showOverflowMenu() {
        overflowMenu.popUp(
            positioning: nil,
            at: NSPoint(x: overflowButton.frame.minX, y: overflowButton.frame.minY - 2),
            in: self
        )
    }

    @objc private func menuAddWidget() {
        onAction(.addWidget, overflowButton)
    }

    @objc private func menuMoveUp() {
        onAction(.moveUp, overflowButton)
    }

    @objc private func menuMoveDown() {
        onAction(.moveDown, overflowButton)
    }

    @objc private func menuRemove() {
        onAction(.remove, overflowButton)
    }

    private func updateHover() {
        layer?.backgroundColor = hovering
            ? styleSheet.text.withAlphaComponent(0.06).cgColor
            : NSColor.clear.cgColor
        overflowButton.alphaValue = hovering ? 1 : 0.65
    }

    private func applyStyle() {
        titleLabel.textColor = styleSheet.textSecondary
        iconView.contentTintColor = styleSheet.textFaint
        disclosureButton.contentTintColor = styleSheet.textFaint
        overflowButton.contentTintColor = styleSheet.textSecondary
        updateHover()
    }
}

@MainActor
final class SidebarWidgetCardView: NSView {
    var styleSheet: StyleSheet {
        didSet {
            guard styleSheet != oldValue else { return }
            applyStyle()
        }
    }

    static let minimumBodyHeight: CGFloat = 64
    static let maximumBodyHeight: CGFloat = 420
    static func clampedBodyHeight(_ height: CGFloat) -> CGFloat {
        guard height.isFinite else { return minimumBodyHeight }
        return min(maximumBodyHeight, max(minimumBodyHeight, height))
    }

    let widget: SidebarWidget
    private let header: SidebarWidgetSectionHeaderView
    private let bodyContainer = NSView()
    private let resizeHandle = SidebarWidgetHeightHandle()
    private let separator = NSView()
    private var isSectionCollapsed: Bool
    private var bodyHeightConstraint: NSLayoutConstraint?
    private(set) var preferredBodyHeight: CGFloat?
    private let onHeightChange: (CGFloat, Bool) -> Void

    var titleForTesting: String { header.titleForTesting }
    var titleColorForTesting: NSColor? { header.titleColorForTesting }
    var isSectionCollapsedForTesting: Bool { isSectionCollapsed }
    var widgetViewIsHiddenForTesting: Bool { bodyContainer.isHidden }
    var headerIsVisibleForTesting: Bool { !header.isHidden }
    var overflowMenuTitlesForTesting: [String] { header.overflowMenuTitlesForTesting }
    var overflowMenuEnabledStatesForTesting: [Bool] { header.overflowMenuEnabledStatesForTesting }
    var bodyHeightForTesting: CGFloat { bodyContainer.frame.height }
    var resizeHandleIsHiddenForTesting: Bool { resizeHandle.isHidden }
    var resizeHandleWindowFrameForTesting: NSRect? {
        resizeHandle.window == nil ? nil : resizeHandle.convert(resizeHandle.bounds, to: nil)
    }
    var resizeHandleForTesting: SidebarWidgetHeightHandle { resizeHandle }

    init(
        definition: SidebarWidgetDefinition,
        widget: SidebarWidget,
        styleSheet: StyleSheet,
        isCollapsed: Bool,
        preferredHeight: CGFloat? = nil,
        canMoveUp: Bool,
        canMoveDown: Bool,
        onToggleCollapse: @escaping () -> Void,
        onAction: @escaping (SidebarWidgetCardAction, NSView) -> Void,
        onHeightChange: @escaping (CGFloat, Bool) -> Void = { _, _ in }
    ) {
        self.onHeightChange = onHeightChange
        self.styleSheet = styleSheet
        self.widget = widget
        self.isSectionCollapsed = isCollapsed
        self.header = SidebarWidgetSectionHeaderView(
            definition: definition,
            styleSheet: styleSheet,
            isCollapsed: isCollapsed,
            canMoveUp: canMoveUp,
            canMoveDown: canMoveDown,
            onToggleCollapse: onToggleCollapse,
            onAction: onAction
        )
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [header, bodyContainer, resizeHandle, separator])
        stack.orientation = .vertical
        // Vertical stacks need a valid alignment; width is pinned explicitly
        // below so header, body, handle and separator always span the card.
        stack.alignment = .leading
        stack.spacing = 0
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        bodyContainer.translatesAutoresizingMaskIntoConstraints = false
        let widgetView = widget.widgetView
        widgetView.translatesAutoresizingMaskIntoConstraints = false
        bodyContainer.addSubview(widgetView)
        bodyContainer.isHidden = isCollapsed

        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        resizeHandle.isHidden = isCollapsed
        resizeHandle.styleSheet = styleSheet
        resizeHandle.setAccessibilityLabel(L10n.tr("Resize widget height"))
        resizeHandle.setAccessibilityHelp(L10n.tr("Drag up or down to change this widget's height"))
        resizeHandle.currentHeight = { [weak self] in
            guard let self else { return Self.minimumBodyHeight }
            if let height = self.preferredBodyHeight { return height }
            return max(Self.minimumBodyHeight, self.bodyContainer.frame.height)
        }
        resizeHandle.onResize = { [weak self] height in
            self?.applyHeightDuringDrag(height)
        }
        resizeHandle.onResizeEnded = { [weak self] height in
            guard let self else { return }
            self.applyHeightDuringDrag(height)
            self.onHeightChange(Self.clampedBodyHeight(height), true)
        }

        separator.wantsLayer = true
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.heightAnchor.constraint(equalToConstant: 1).isActive = true

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bodyContainer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            resizeHandle.widthAnchor.constraint(equalTo: stack.widthAnchor),
            resizeHandle.heightAnchor.constraint(equalToConstant: 6),
            separator.widthAnchor.constraint(equalTo: stack.widthAnchor),
            header.heightAnchor.constraint(equalToConstant: 28),

            widgetView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor, constant: 10),
            widgetView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor, constant: -10),
            widgetView.topAnchor.constraint(equalTo: bodyContainer.topAnchor, constant: 2),
            widgetView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor, constant: -8),
        ])

        setPreferredBodyHeight(preferredHeight)
        setAccessibilityRole(.group)
        setAccessibilityLabel(definition.title)
        applyStyle()
    }

    required init?(coder: NSCoder) { nil }

    func setSectionCollapsed(_ collapsed: Bool) {
        isSectionCollapsed = collapsed
        bodyContainer.isHidden = collapsed
        resizeHandle.isHidden = collapsed
        header.setCollapsed(collapsed)
    }

    func setPreferredBodyHeight(_ height: CGFloat?) {
        let clamped = height.map(Self.clampedBodyHeight)
        guard preferredBodyHeight != clamped || (clamped != nil && bodyHeightConstraint == nil) else {
            return
        }
        preferredBodyHeight = clamped
        if let clamped {
            if let constraint = bodyHeightConstraint {
                if constraint.constant != clamped { constraint.constant = clamped }
                if !constraint.isActive { constraint.isActive = true }
            } else {
                let constraint = bodyContainer.heightAnchor.constraint(equalToConstant: clamped)
                constraint.isActive = true
                bodyHeightConstraint = constraint
            }
        } else {
            bodyHeightConstraint?.isActive = false
            bodyHeightConstraint = nil
        }
        needsLayout = true
        superview?.needsLayout = true
        invalidateIntrinsicContentSize()
    }

    private func applyHeightDuringDrag(_ height: CGFloat) {
        PerformanceTrace.span("ui.sidebar.widget", "drag-apply") {
            let clamped = Self.clampedBodyHeight(height)
            guard preferredBodyHeight != clamped
                || bodyHeightConstraint?.constant != clamped else { return }
            preferredBodyHeight = clamped
            if let constraint = bodyHeightConstraint {
                constraint.constant = clamped
            } else {
                let constraint = bodyContainer.heightAnchor.constraint(equalToConstant: clamped)
                constraint.isActive = true
                bodyHeightConstraint = constraint
            }
            needsLayout = true
            superview?.needsLayout = true
            superview?.superview?.needsLayout = true
            invalidateIntrinsicContentSize()
        }
    }

#if DEBUG
    func dragBodyHeightForTesting(by delta: CGFloat, finished: Bool = true) {
        resizeHandle.dragForTesting(by: delta, finished: finished)
    }
#endif

    func performOverflowActionForTesting(_ action: SidebarWidgetCardAction) {
        header.performActionForTesting(action)
    }

    private func applyStyle() {
        header.styleSheet = styleSheet
        resizeHandle.styleSheet = styleSheet
        separator.layer?.backgroundColor = styleSheet.rule.cgColor
        widget.applyStyleSheet(styleSheet)
    }
}

/// The bottom-edge grab strip for resizing a widget card vertically.
@MainActor
final class SidebarWidgetHeightHandle: NSView {
    var currentHeight: () -> CGFloat = { SidebarWidgetCardView.minimumBodyHeight }
    var onResize: ((CGFloat) -> Void)?
    var onResizeEnded: ((CGFloat) -> Void)?
    var styleSheet: StyleSheet? {
        didSet { applyStyle() }
    }

    private var startY: CGFloat = 0
    private var startHeight: CGFloat = SidebarWidgetCardView.minimumBodyHeight
    private var latestHeight: CGFloat = SidebarWidgetCardView.minimumBodyHeight
    private var isDragging = false
    private var trackingAreaRef: NSTrackingArea?
    private var escapeMonitor: Any?
    private var cursorResetCount = 0
    private(set) var cursorRectUsesResizeForTesting = false

    override var isFlipped: Bool { false }
    var isDraggingForTesting: Bool { isDragging }
    var cursorResetCountForTesting: Int { cursorResetCount }

    deinit {
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeUpDown)
        cursorRectUsesResizeForTesting = true
    }

    override func mouseDown(with event: NSEvent) {
        beginDrag(atWindowY: event.locationInWindow.y)
    }

    override func mouseDragged(with event: NSEvent) {
        updateDrag(toWindowY: event.locationInWindow.y)
    }

    override func mouseUp(with event: NSEvent) {
        PerformanceTrace.span("ui.sidebar.widget", "mouse-up") {
            finishDrag(atWindowY: event.locationInWindow.y)
        }
    }

    private func beginDrag(atWindowY y: CGFloat) {
        startY = y
        startHeight = currentHeight()
        latestHeight = startHeight
        isDragging = true
        installEscapeMonitor()
    }

    private func updateDrag(toWindowY y: CGFloat) {
        guard isDragging else { return }
        // Window coordinates grow upward; dragging the bottom edge down means
        // a smaller window y and therefore a taller widget body.
        let delta = startY - y
        let next = SidebarWidgetCardView.clampedBodyHeight(startHeight + delta)
        guard next != latestHeight else { return }
        latestHeight = next
        onResize?(latestHeight)
    }

    private func finishDrag(atWindowY y: CGFloat) {
        guard isDragging else { return }
        isDragging = false
        removeEscapeMonitor()
        let finalHeight: CGFloat
        if y != startY {
            let delta = startY - y
            finalHeight = SidebarWidgetCardView.clampedBodyHeight(startHeight + delta)
        } else {
            finalHeight = latestHeight
        }
        if finalHeight != latestHeight {
            latestHeight = finalHeight
            onResize?(finalHeight)
        }
        onResizeEnded?(finalHeight)
        resetCursorAfterDrag()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard !isDragging else { return }
        window?.invalidateCursorRects(for: self)
        NSCursor.arrow.set()
        cursorResetCount += 1
    }

    /// Escape or a cancelled gesture abandons the in-flight height without
    /// persisting it and restores the pointer immediately.
    func cancelDrag() {
        guard isDragging else { return }
        isDragging = false
        removeEscapeMonitor()
        latestHeight = startHeight
        onResize?(startHeight)
        resetCursorAfterDrag()
    }

    override func cancelOperation(_ sender: Any?) {
        cancelDrag()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.invalidateCursorRects(for: self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshTrackingArea(
            &trackingAreaRef,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]
        )
        window?.invalidateCursorRects(for: self)
    }

    private func installEscapeMonitor() {
        removeEscapeMonitor()
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isDragging, event.keyCode == 53 else { return event }
            self.cancelDrag()
            return nil
        }
    }

    private func removeEscapeMonitor() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
    }

    private func resetCursorAfterDrag() {
        window?.invalidateCursorRects(for: self)
        NSCursor.arrow.set()
        cursorResetCount += 1
    }

    private func applyStyle() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

#if DEBUG
    func dragForTesting(by delta: CGFloat, finished: Bool) {
        let next = SidebarWidgetCardView.clampedBodyHeight(currentHeight() + delta)
        let moved = next != latestHeight
        latestHeight = next
        if moved { onResize?(latestHeight) }
        if finished {
            onResizeEnded?(latestHeight)
            resetCursorAfterDrag()
        }
    }

    func beginDragForTesting(atWindowY y: CGFloat) { beginDrag(atWindowY: y) }
    func dragToWindowYForTesting(_ y: CGFloat) { updateDrag(toWindowY: y) }
    func finishDragForTesting(atWindowY y: CGFloat) {
        PerformanceTrace.span("ui.sidebar.widget", "mouse-up") {
            finishDrag(atWindowY: y)
        }
    }
    func cancelDragForTesting() { cancelDrag() }
#endif
}

@MainActor
private final class SidebarWidgetRailItem: NSView {
    var styleSheet: StyleSheet {
        didSet { imageView.contentTintColor = styleSheet.textSecondary }
    }

    private let imageView = NSImageView()

    init(definition: SidebarWidgetDefinition, styleSheet: StyleSheet) {
        self.styleSheet = styleSheet
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.image = NSImage(
            systemSymbolName: definition.systemImage,
            accessibilityDescription: nil
        )
        imageView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        imageView.imageScaling = .scaleProportionallyDown
        imageView.contentTintColor = styleSheet.textSecondary
        imageView.setAccessibilityElement(false)
        addSubview(imageView)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: VerticalTabsSidebarView.railWidth),
            heightAnchor.constraint(equalToConstant: 32),
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(lessThanOrEqualToConstant: 20),
            imageView.heightAnchor.constraint(lessThanOrEqualToConstant: 20),
        ])
        toolTip = definition.title
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(definition.title)
        setAccessibilityHelp(definition.title)
    }

    required init?(coder: NSCoder) { nil }
}

/// The first concrete widget: a compact summary of the active document's
/// title and reading length. It proves that a widget can be registered,
/// placed on either side, follow the theme, and render in the 46 pt rail.
@MainActor
final class DocumentStatsWidget: SidebarWidget {
    let widgetView: NSView
    private let stack = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")

    init() {
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.maximumNumberOfLines = 1
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(detailLabel)
        NSLayoutConstraint.activate([
            titleLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            detailLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
        ])
        widgetView = stack
        widgetView.translatesAutoresizingMaskIntoConstraints = false
        widgetView.setAccessibilityElement(true)
        widgetView.setAccessibilityRole(.group)
        widgetView.setAccessibilityLabel(L10n.tr("Document statistics"))
        refresh()
    }

    var titleText: String { titleLabel.stringValue }
    var detailText: String { detailLabel.stringValue }

    func applyStyleSheet(_ styleSheet: StyleSheet) {
        titleLabel.textColor = styleSheet.text
        detailLabel.textColor = styleSheet.textSecondary
        stack.layer?.backgroundColor = styleSheet.surface.cgColor
    }

    func setCollapsed(_ collapsed: Bool) {
        widgetView.isHidden = collapsed
    }

    func refresh() {
        if let controller = OpenDocumentsModel.openDocuments().first(where: \.isActiveDocument) {
            let words = controller.markdownDocument.text
                .split(whereSeparator: { $0.isWhitespace })
                .count
            let minutes = max(1, (words + 199) / 200)
            titleLabel.stringValue = controller.displayTitle
            detailLabel.stringValue = L10n.tr("%lld words · %lld min read", words, minutes)
            widgetView.setAccessibilityValue(
                "\(controller.displayTitle), \(detailLabel.stringValue)"
            )
        } else {
            titleLabel.stringValue = L10n.tr("No open document")
            detailLabel.stringValue = L10n.tr("Open a document to see its reading statistics.")
            widgetView.setAccessibilityValue(detailLabel.stringValue)
        }
    }
}
