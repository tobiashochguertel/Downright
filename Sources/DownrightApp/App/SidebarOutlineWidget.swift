import AppKit
import MarkdownCore
import MarkdownRender

/// One displayed row in the document Outline widget.
struct SidebarOutlineRow: Equatable {
    let headingIndex: Int
    let title: String
    let level: Int
    let depth: Int
    let slug: String
    let range: NSRange
    let hasChildren: Bool
    let isCollapsed: Bool
}

/// Pure hierarchy builder for the Outline widget. Root headings and sibling
/// order follow the parsed document; collapsing a heading hides its descendants
/// while keeping the heading row itself visible.
enum SidebarOutlineBuilder {
    static func rows(
        headings: [HeadingNode],
        collapsedSlugs: Set<String> = []
    ) -> [SidebarOutlineRow] {
        guard !headings.isEmpty else { return [] }
        var rows: [SidebarOutlineRow] = []
        var visited = Set<Int>()

        func append(_ index: Int, depth: Int) {
            guard headings.indices.contains(index), visited.insert(index).inserted else { return }
            let heading = headings[index]
            let children = heading.childIndices
                .filter { headings.indices.contains($0) }
                .sorted { headings[$0].range.location < headings[$1].range.location }
            let hasChildren = !children.isEmpty
            let collapsed = hasChildren && collapsedSlugs.contains(heading.slug)
            rows.append(SidebarOutlineRow(
                headingIndex: index,
                title: heading.title,
                level: heading.level,
                depth: depth,
                slug: heading.slug,
                range: heading.range,
                hasChildren: hasChildren,
                isCollapsed: collapsed
            ))
            guard !collapsed else {
                // Remember descendants as handled so the defensive fallback
                // below does not resurrect them as root rows.
                func markDescendants(_ index: Int) {
                    for child in headings[index].childIndices where headings.indices.contains(child) {
                        if visited.insert(child).inserted {
                            markDescendants(child)
                        }
                    }
                }
                markDescendants(index)
                return
            }
            for child in children {
                append(child, depth: depth + 1)
            }
        }

        for index in headings.indices where headings[index].parentIndex == nil {
            append(index, depth: 0)
        }
        // Defensive fallback for malformed parent links: never hide a heading.
        for index in headings.indices where !visited.contains(index) {
            append(index, depth: 0)
        }
        return rows
    }
}

extension Notification.Name {
    static let sidebarOutlineActiveHeadingDidChange = Notification.Name(
        "com.ezzy.downright.sidebarOutlineActiveHeadingDidChange"
    )
}

/// Built-in Outline widget: a collapsible heading tree for the active document.
/// Selecting a row jumps to that heading; the current visible heading is
/// highlighted and follows scrolling.
@MainActor
final class SidebarOutlineWidget: NSObject, SidebarWidget {
    let widgetView: NSView
    private let container = NSView()
    private let table = PanelList.makeTableView(identifier: "sidebarOutline")
    private lazy var scroll = PanelList.makeScrollView(documentView: table)
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private var heightConstraint: NSLayoutConstraint!
    private var styleSheet: StyleSheet = .current
    private var rows: [SidebarOutlineRow] = []
    private var collapsedSlugs: Set<String> = []
    private var currentHeadingIndex: Int?
    private var activeDocumentKey: String?
    private var headingsSignature: [String] = []
    private var observer: NSObjectProtocol?

    /// Test seam: intercept heading navigation instead of scrolling a window.
    var onSelectHeadingForTesting: ((SidebarOutlineRow) -> Void)?

    override init() {
        container.translatesAutoresizingMaskIntoConstraints = false
        widgetView = container
        super.init()
        container.setAccessibilityElement(true)
        container.setAccessibilityRole(.group)
        container.setAccessibilityLabel(L10n.tr("Outline"))

        table.dataSource = self
        table.delegate = self
        table.rowHeight = 24
        table.selectionHighlightStyle = .none
        table.target = self
        table.action = #selector(rowClicked(_:))
        table.onActivate = { [weak self] in
            guard let self else { return }
            let row = self.table.clickedRow >= 0 ? self.table.clickedRow : self.table.selectedRow
            self.activate(row: row)
        }
        table.setAccessibilityLabel(L10n.tr("Document outline"))
        scroll.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(scroll)

        emptyLabel.font = .systemFont(ofSize: 11)
        emptyLabel.alignment = .left
        emptyLabel.maximumNumberOfLines = 3
        emptyLabel.lineBreakMode = .byWordWrapping
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(emptyLabel)

        heightConstraint = container.heightAnchor.constraint(equalToConstant: 56)
        // The card's explicit height (and future reader resize) must be able
        // to win over the content-driven height; keep this as the preferred
        // fitting height instead of a required constraint.
        heightConstraint.priority = NSLayoutConstraint.Priority(500)
        NSLayoutConstraint.activate([
            heightConstraint,
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 2),
            emptyLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -2),
            emptyLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
        ])

        observer = NotificationCenter.default.addObserver(
            forName: .sidebarOutlineActiveHeadingDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateCurrentHeading() }
        }
        refresh()
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func applyStyleSheet(_ styleSheet: StyleSheet) {
        self.styleSheet = styleSheet
        emptyLabel.textColor = styleSheet.textSecondary
        table.reloadData()
    }

    func setCollapsed(_ collapsed: Bool) {
        widgetView.isHidden = collapsed
    }

    func refresh() {
        let controller = activeController()
        let key = controller?.documentURL?.path ?? controller?.displayTitle ?? ""
        if key != activeDocumentKey {
            activeDocumentKey = key
            collapsedSlugs.removeAll()
        }
        let headings = controller?.markdownDocument.parsed.headings ?? []
        let signature = headings.map { "\($0.level)|\($0.range.location)|\($0.title)|\($0.slug)" }
        if signature != headingsSignature {
            headingsSignature = signature
            rebuildRows(headings: headings)
        }
        updateCurrentHeading(controller: controller)
        updatePresentation(headings: headings, hasController: controller != nil)
    }

    private func activeController() -> DocumentWindowController? {
        OpenDocumentsModel.openDocuments().first(where: \.isActiveDocument)
    }

    private func rebuildRows(headings: [HeadingNode]) {
        rows = SidebarOutlineBuilder.rows(headings: headings, collapsedSlugs: collapsedSlugs)
        table.reloadData()
    }

    private func updateCurrentHeading(controller: DocumentWindowController? = nil) {
        let controller = controller ?? activeController()
        let next: Int?
        if let controller, controller.hasLoadedInterface {
            next = controller.visibleHeadingIndex(at: controller.containerTextView.topVisibleOffset)
        } else {
            next = nil
        }
        let nextRowIndex = rows.firstIndex { $0.headingIndex == next }
        let currentRowIndex = rows.firstIndex { $0.headingIndex == currentHeadingIndex }
        guard next != currentHeadingIndex || nextRowIndex != currentRowIndex else { return }
        currentHeadingIndex = next
        table.reloadData()
    }

    private func updatePresentation(headings: [HeadingNode], hasController: Bool) {
        if !hasController {
            emptyLabel.stringValue = L10n.tr("No open document")
            scroll.isHidden = true
            emptyLabel.isHidden = false
            heightConstraint.constant = 56
        } else if headings.isEmpty || rows.isEmpty {
            emptyLabel.stringValue = L10n.tr("No headings")
            scroll.isHidden = true
            emptyLabel.isHidden = false
            heightConstraint.constant = 56
        } else {
            emptyLabel.isHidden = true
            scroll.isHidden = false
            heightConstraint.constant = min(max(CGFloat(rows.count) * 24 + 6, 56), 320)
        }
        widgetView.invalidateIntrinsicContentSize()
    }

    private func toggleCollapse(slug: String) {
        if collapsedSlugs.contains(slug) {
            collapsedSlugs.remove(slug)
        } else {
            collapsedSlugs.insert(slug)
        }
        let headings = activeController()?.markdownDocument.parsed.headings ?? []
        rebuildRows(headings: headings)
        updatePresentation(headings: headings, hasController: activeController() != nil)
    }

    @objc private func rowClicked(_ sender: Any?) {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        activate(row: row)
    }

    private func activate(row: Int) {
        guard rows.indices.contains(row) else { return }
        let outlineRow = rows[row]
        if let onSelectHeadingForTesting {
            onSelectHeadingForTesting(outlineRow)
            return
        }
        guard let controller = activeController(), controller.hasLoadedInterface else { return }
        controller.jump(to: outlineRow.range.location, label: outlineRow.title, animated: true)
    }

#if DEBUG
    var rowCountForTesting: Int { rows.count }
    var rowTitlesForTesting: [String] { rows.map(\.title) }
    var rowDepthsForTesting: [Int] { rows.map(\.depth) }
    var currentHeadingIndexForTesting: Int? { currentHeadingIndex }
    var emptyMessageForTesting: String? { emptyLabel.isHidden ? nil : emptyLabel.stringValue }
    var tableRowCountForTesting: Int { table.numberOfRows }
    func toggleHeadingForTesting(_ slug: String) { toggleCollapse(slug: slug) }
    func selectRowForTesting(_ row: Int) { activate(row: row) }
#endif
}

extension SidebarOutlineWidget: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { 24 }

    func tableView(
        _ tableView: NSTableView,
        viewFor tableColumn: NSTableColumn?,
        row: Int
    ) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("sidebarOutlineCell")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? SidebarOutlineCellView)
            ?? SidebarOutlineCellView()
        cell.identifier = identifier
        let item = rows[row]
        cell.configure(
            row: item,
            styleSheet: styleSheet,
            isActive: item.headingIndex == currentHeadingIndex,
            onToggle: { [weak self] in self?.toggleCollapse(slug: item.slug) }
        )
        return cell
    }
}

@MainActor
private final class SidebarOutlineCellView: NSTableCellView {
    private let chevronButton = NSButton()
    private let titleLabel = NSTextField(labelWithString: "")
    private var leadingConstraint: NSLayoutConstraint!
    private var onToggle: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 5

        chevronButton.translatesAutoresizingMaskIntoConstraints = false
        chevronButton.isBordered = false
        chevronButton.title = ""
        chevronButton.imagePosition = .imageOnly
        chevronButton.target = self
        chevronButton.action = #selector(toggle(_:))
        addSubview(chevronButton)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 11)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(titleLabel)

        leadingConstraint = chevronButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2)
        NSLayoutConstraint.activate([
            leadingConstraint,
            chevronButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronButton.widthAnchor.constraint(equalToConstant: 14),
            chevronButton.heightAnchor.constraint(equalToConstant: 20),
            titleLabel.leadingAnchor.constraint(equalTo: chevronButton.trailingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    @objc private func toggle(_ sender: Any?) {
        onToggle?()
    }

    func configure(
        row: SidebarOutlineRow,
        styleSheet: StyleSheet,
        isActive: Bool,
        onToggle: @escaping () -> Void
    ) {
        self.onToggle = onToggle
        leadingConstraint.constant = 2 + CGFloat(row.depth) * 12
        if row.hasChildren {
            chevronButton.isHidden = false
            chevronButton.image = NSImage(
                systemSymbolName: row.isCollapsed ? "chevron.right" : "chevron.down",
                accessibilityDescription: nil
            )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8, weight: .semibold))
            chevronButton.contentTintColor = isActive ? styleSheet.accent : styleSheet.textFaint
            let help = row.isCollapsed ? L10n.tr("Expand section") : L10n.tr("Collapse section")
            chevronButton.toolTip = help
            chevronButton.setAccessibilityLabel(help)
        } else {
            chevronButton.isHidden = true
            chevronButton.image = nil
            chevronButton.toolTip = nil
            chevronButton.setAccessibilityLabel(nil)
        }
        titleLabel.stringValue = row.title
        titleLabel.font = .systemFont(ofSize: 11, weight: isActive ? .semibold : .regular)
        titleLabel.textColor = isActive ? styleSheet.accent : styleSheet.textSecondary
        titleLabel.toolTip = row.title
        layer?.backgroundColor = isActive
            ? styleSheet.accent.withAlphaComponent(0.10).cgColor
            : NSColor.clear.cgColor
        setAccessibilityRole(.button)
        setAccessibilityLabel(row.title)
        setAccessibilityValue(row.isCollapsed ? L10n.tr("Collapsed") : L10n.tr("Expanded"))
    }
}
