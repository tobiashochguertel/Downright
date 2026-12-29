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
    let makeWidget: @MainActor () -> SidebarWidget

    init(
        id: String,
        title: String,
        systemImage: String,
        makeWidget: @escaping @MainActor () -> SidebarWidget
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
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
                makeWidget: { DocumentStatsWidget() }
            ),
            SidebarWidgetDefinition(
                id: SidebarWidgetSetting.outlineID,
                title: L10n.tr("Outline"),
                systemImage: "list.bullet.indent",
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
        didSet { applyStyle() }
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
            rebuild()
        }
    }

    private(set) var side: VerticalTabsPosition = .left
    private var registry: SidebarWidgetRegistry = .shared
    private var activeDefinitions: [SidebarWidgetDefinition] = []
    private var widgets: [String: SidebarWidget] = [:]
    private var cards: [String: SidebarWidgetCardView] = [:]
    private var railItems: [String: SidebarWidgetRailItem] = [:]
    private var observer: NSObjectProtocol?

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

    func configure(
        settings: [SidebarWidgetSetting],
        side: VerticalTabsPosition,
        registry: SidebarWidgetRegistry = .shared
    ) {
        let next = SidebarWidgetPreferences.resolved(settings, registry: registry)
            .filter { $0.enabled && $0.position == side }
            .compactMap { registry.definition(for: $0.id) }
        self.side = side
        let sameRegistry = self.registry === registry
        self.registry = registry
        let sameDefinitionIDs = next.map(\.id) == activeDefinitions.map(\.id)
        guard !(sameRegistry && sameDefinitionIDs) else {
            applyStyle()
            refreshWidgets()
            return
        }
        activeDefinitions = next
        rebuild()
    }

    func refreshWidgets() {
        widgets.values.forEach { $0.refresh() }
        invalidateIntrinsicContentSize()
    }

    private func rebuild() {
        for view in arrangedSubviews {
            removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        widgets.removeAll()
        cards.removeAll()
        railItems.removeAll()
        guard !activeDefinitions.isEmpty, !isSuppressedByCollapse else {
            isHidden = true
            invalidateIntrinsicContentSize()
            return
        }
        isHidden = false
        spacing = isCollapsed ? 4 : 0
        alignment = isCollapsed ? .centerX : .leading
        for definition in activeDefinitions {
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
                    styleSheet: styleSheet
                )
                cards[definition.id] = card
                addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            }
        }
        invalidateIntrinsicContentSize()
    }

    private func applyStyle() {
        layer?.backgroundColor = styleSheet.surface.cgColor
        cards.values.forEach { $0.styleSheet = styleSheet }
        railItems.values.forEach { $0.styleSheet = styleSheet }
        widgets.values.forEach { $0.applyStyleSheet(styleSheet) }
    }
}

@MainActor
private final class SidebarWidgetCardView: NSView {
    var styleSheet: StyleSheet {
        didSet { applyStyle() }
    }

    let widget: SidebarWidget
    var titleForTesting: String { titleLabel.stringValue }
    var titleColorForTesting: NSColor? { titleLabel.textColor }
    private let titleLabel = NSTextField(labelWithString: "")
    private let iconView = NSImageView()
    private let separator = NSView()

    init(definition: SidebarWidgetDefinition, widget: SidebarWidget, styleSheet: StyleSheet) {
        self.styleSheet = styleSheet
        self.widget = widget
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSImage(
            systemSymbolName: definition.systemImage,
            accessibilityDescription: nil
        )
        iconView.imageScaling = .scaleProportionallyDown
        iconView.setAccessibilityElement(false)
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13),
        ])

        titleLabel.stringValue = definition.title
        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let header = NSStackView(views: [iconView, titleLabel])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6

        let stack = NSStackView(views: [header, widget.widgetView, separator])
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        separator.wantsLayer = true
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.heightAnchor.constraint(equalToConstant: 1).isActive = true

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])

        setAccessibilityRole(.group)
        setAccessibilityLabel(definition.title)
        applyStyle()
    }

    required init?(coder: NSCoder) { nil }

    private func applyStyle() {
        titleLabel.textColor = styleSheet.textSecondary
        iconView.contentTintColor = styleSheet.textSecondary
        separator.layer?.backgroundColor = styleSheet.rule.cgColor
        widget.applyStyleSheet(styleSheet)
    }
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
        stack.alignment = .width
        stack.spacing = 2
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(detailLabel)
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
