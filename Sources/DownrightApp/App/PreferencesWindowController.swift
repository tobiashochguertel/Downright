import AppKit
import MarkdownCore
import MarkdownRender

/// The panes of the Settings window, in the order they appear.
///
/// A typed value rather than a title string: "Keyboard Shortcuts…" has to be
/// able to name the pane it opens, and the search field has to be able to jump
/// to one.
enum SettingsPane: String, CaseIterable {
    case general, appearance, typography, editor, history, updates, keys

    var title: String {
        switch self {
        case .general: return L10n.tr("General")
        case .appearance: return L10n.tr("Appearance")
        case .typography: return L10n.tr("Typography")
        case .editor: return L10n.tr("Editor")
        case .history: return L10n.tr("History")
        case .updates: return L10n.tr("Updates")
        case .keys: return L10n.tr("Keys")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "circle.lefthalf.filled"
        case .typography: return "textformat"
        case .editor: return "square.and.pencil"
        case .history: return "clock.arrow.circlepath"
        case .updates: return "arrow.down.circle"
        case .keys: return "keyboard"
        }
    }
}

/// A pane that participates in the settings search.
@MainActor
protocol PreferenceSearchable: AnyObject {
    /// Words the user typed; empty means "show everything".
    var searchQuery: String { get set }
    /// How many rows survive the current query.
    var searchMatchCount: Int { get }
}

/// Settings, including the keybinding editor.
///
/// The keys pane is generated from the `Command` table, so a command added
/// anywhere in the app is remappable here without touching this file.
@MainActor
final class PreferencesWindowController: NSWindowController, NSSearchFieldDelegate {
    private let tabs: NSTabViewController
    private var panes: [(pane: SettingsPane, controller: NSViewController)] = []
    private let searchField = NSSearchField()
    private var tabSelectionObserver: NSKeyValueObservation?

    convenience init() {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        let window = NSWindow(contentViewController: tabs)
        window.title = L10n.tr("Downright Settings")
        window.styleMask.insert(.resizable)
        // A first-run size only. `setFrameAutosaveName` restores a frame the
        // reader dragged before this point in a later launch, and this call
        // must not overwrite it.
        if !window.setFrameUsingName("DownrightSettingsWindow") {
            window.setContentSize(NSSize(width: 760, height: 620))
        }
        // Resizable, but not to the point of self-harm.  The forms lay out at a
        // fixed leading inset with wrapping help text under each control, so a
        // narrow window clips labels rather than reflowing them, and a short one
        // hides the keys pane's table behind its own footer.  This floor is the
        // narrowest width at which the longest setting label still fits on one
        // line, and the shortest height that leaves the keys table more rows
        // than chrome.
        window.contentMinSize = NSSize(width: 620, height: 420)
        window.setFrameAutosaveName("DownrightSettingsWindow")
        self.init(window: window, tabs: tabs)
    }

    private init(window: NSWindow, tabs: NSTabViewController) {
        self.tabs = tabs
        super.init(window: window)

        for pane in SettingsPane.allCases {
            let controller = PreferencesWindowController.controller(for: pane)
            if pane == .keys { _ = controller.view }
            controller.title = pane.title
            panes.append((pane, controller))
            let item = NSTabViewItem(viewController: controller)
            // `NSTabViewItem(viewController:)` copies the controller's `title`
            // once, when it is built, and never reads it again — a pane that
            // names itself later (the keys pane did, in `loadView()`, which does
            // not run until the tab is first selected) shows up in the toolbar
            // as "DownrightApp.KeybindingsPane".  `SettingsPane` already owns
            // the titles, so the label is taken from there rather than left to
            // the order in which two objects happen to be constructed.
            item.label = pane.title
            item.identifier = pane.rawValue
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
            tabs.addTabViewItem(item)
            // AppKit may re-read the controller title while adopting the item.
            item.label = pane.title
        }
        let saved = UserDefaults.standard.integer(forKey: "settings.selectedPane")
        tabs.selectedTabViewItemIndex = SettingsPane.allCases.indices.contains(saved) ? saved : 0
        tabSelectionObserver = tabs.observe(\.selectedTabViewItemIndex, options: [.new]) {
            [weak self] _, _ in
            MainActor.assumeIsolated { self?.selectedPaneDidChange() }
        }
        installSearchField(in: window)
        resizeWindow(for: SettingsPane.allCases[tabs.selectedTabViewItemIndex], animated: false)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    /// The controller behind a pane.  One place builds them, so a pane cannot
    /// be assembled one way here and another way in a test.
    static func controller(for pane: SettingsPane) -> NSViewController {
        pane == .keys
            ? KeybindingsPane()
            : PreferencesPane(pane: pane, rows: PreferencesForms.rows(for: pane))
    }

    /// The names the tab toolbar shows, for the regression test that keeps a
    /// pane from advertising its class name.
    var tabLabelsForTesting: [String] { tabs.tabViewItems.map(\.label) }
    var searchFieldForTesting: NSSearchField { searchField }
    var activeSearchQueryForTesting: String {
        (panes.first(where: { $0.pane == .keys })?.controller as? PreferenceSearchable)?.searchQuery ?? ""
    }

    var selectedPane: SettingsPane? {
        let index = tabs.selectedTabViewItemIndex
        return panes.indices.contains(index) ? panes[index].pane : nil
    }

    /// The selected pane's view, for the scroller regression tests.
    var selectedPaneViewForTesting: NSView? {
        let index = tabs.selectedTabViewItemIndex
        guard panes.indices.contains(index) else { return nil }
        return panes[index].controller.view
    }

    func select(_ pane: SettingsPane) {
        guard let index = panes.firstIndex(where: { $0.pane == pane }) else { return }
        tabs.selectedTabViewItemIndex = index
    }

    private func selectedPaneDidChange() {
        let index = tabs.selectedTabViewItemIndex
        guard SettingsPane.allCases.indices.contains(index) else { return }
        UserDefaults.standard.set(index, forKey: "settings.selectedPane")
        resizeWindow(for: SettingsPane.allCases[index], animated: true)
    }

    /// The shortest content height at which a pane is usable.
    ///
    /// A floor, not a size: the window used to be set to exactly these
    /// dimensions on every pane change, so a reader who had resized Settings to
    /// their liking lost that size the moment they switched pane — and got a
    /// fixed 760 points of width back even if they had made it wider.
    static func requiredContentHeight(for pane: SettingsPane) -> CGFloat {
        switch pane {
        case .appearance, .updates: return 460
        case .history: return 500
        case .general, .editor, .typography: return 620
        case .keys: return 680
        }
    }

    /// Grows the window only when the pane needs more room than the reader left
    /// it. Never shrinks, never touches the width, and keeps the top edge where
    /// it is, so the window grows downwards instead of jumping.
    private func resizeWindow(for pane: SettingsPane, animated: Bool) {
        guard let window else { return }
        let required = Self.requiredContentHeight(for: pane)
        let current = window.contentLayoutRect.height
        guard current + 1 < required else { return }

        var frame = window.frame
        let delta = required - current
        frame.size.height += delta
        frame.origin.y -= delta
        window.setFrame(frame, display: true, animate: animated)
    }

    // MARK: - Search

    /// Seven panes and about thirty controls is more than anyone should have to
    /// scan by eye.  The rows are already declarative data, so filtering them
    /// costs one pass — and because every pane filters at once, a query also
    /// tells the user which pane the setting lives in.
    private func installSearchField(in window: NSWindow) {
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = L10n.tr("Search settings")
        searchField.sendsSearchStringImmediately = false
        searchField.sendsWholeSearchString = false
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchChanged)

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(searchField)
        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 38),
            searchField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            searchField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24),
            searchField.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])

        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = container
        accessory.layoutAttribute = .bottom
        window.addTitlebarAccessoryViewController(accessory)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField, field === searchField else { return }
        if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
            return
        }
        applySearchQuery(field.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        return false
    }

    @objc private func searchChanged(_ sender: NSSearchField) {
        if let editor = sender.currentEditor() as? NSTextView, editor.hasMarkedText() {
            return
        }
        applySearchQuery(sender.stringValue)
    }

    private func applySearchQuery(_ rawQuery: String) {
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        for entry in panes {
            (entry.controller as? PreferenceSearchable)?.searchQuery = query
        }
        guard !query.isEmpty else { return }
        // Jump to the first pane that has something to show, so a query that
        // matches one setting lands the user on it rather than on an empty pane.
        if let hit = panes.firstIndex(where: {
            ($0.controller as? PreferenceSearchable).map { $0.searchMatchCount > 0 } ?? false
        }) {
            tabs.selectedTabViewItemIndex = hit
        }
    }
}

// MARK: - Form rows

/// A row in a settings pane.  Keeping the panes declarative means a new
/// preference is one line in `PreferencesForms`, not a layout exercise — and it
/// is what lets the search filter them.
enum PreferenceRow {
    case toggle(String, help: String?, get: () -> Bool, set: (Bool) -> Void)
    case stepper(String, help: String?, range: ClosedRange<Double>, step: Double, get: () -> Double, set: (Double) -> Void)
    case choice(String, help: String?, options: [String], get: () -> ChoiceSelection, set: (Int) -> Void)
    case text(String, help: String?, get: () -> String, set: (String) -> Void)
    case color(String, help: String?, get: () -> String, set: (String) -> Void)
    case button(String, () -> Void)
    case section(String)
    case note(String)
    case themePreview
    /// A live sample of the document typography, so a font, weight or size
    /// change can be judged where it is made instead of in a document.
    case typographyPreview

    /// What a popup should show.
    ///
    /// A stored value that is no longer in the list — a theme whose file was
    /// deleted, an editor that was uninstalled — must stay visible.  Falling
    /// back to the first item makes the popup disagree with the setting behind
    /// it, and the user has no way to tell.
    enum ChoiceSelection {
        case index(Int)
        case missing(String)
    }

    /// Header rows carry no control of their own and survive a search only when
    /// something under them does.
    var isSection: Bool {
        if case .section = self { return true }
        return false
    }

    /// Every word the user might type to find this row.
    var searchableText: String {
        switch self {
        case .toggle(let title, let help, _, _),
             .text(let title, let help, _, _),
             .color(let title, let help, _, _):
            return [title, help ?? ""].joined(separator: " ")
        case .stepper(let title, let help, _, _, _, _):
            return [title, help ?? ""].joined(separator: " ")
        case .choice(let title, let help, let options, _, _):
            return ([title, help ?? ""] + options).joined(separator: " ")
        case .button(let title, _):
            return title
        case .section(let title):
            return title
        case .note(let text):
            return text
        case .themePreview, .typographyPreview:
            return L10n.tr("theme preview colors typography sample")
        }
    }
}

/// The body font popup: Preset Default first, then installed families.
/// Pure, so the index mapping is testable without a window.
enum BodyFontChoices {
    static var presetDefaultTitle: String { L10n.tr("Preset Default") }

    /// Installed families in the order a reader scans a list: alphabetical,
    /// ignoring case and treating digits as numbers.
    static func families(installed: [String] = NSFontManager.shared.availableFontFamilies) -> [String] {
        installed.filter { !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func selection(for family: String?, families: [String]) -> PreferenceRow.ChoiceSelection {
        guard let family else { return .index(0) }
        return families.firstIndex(of: family).map { .index($0 + 1) } ?? .missing(family)
    }

    /// The stored value for a popup index: `.some(nil)` for Preset Default,
    /// nil for an index outside the list.
    static func family(at index: Int, families: [String]) -> String?? {
        if index == 0 { return .some(nil) }
        guard families.indices.contains(index - 1) else { return nil }
        return .some(families[index - 1])
    }
}

/// The monospace popup: SF Mono first, then installed families.  SF Mono is
/// the default code face but is often not installed as a named family — the
/// renderer reaches it as the system monospaced font — so it is always listed
/// rather than shown as "not available".
/// Weight titles for the typography popups. Static literals, because the
/// localization lint proves every user-visible key has a translation.
enum ProseWeightTitles {
    static func title(_ weight: TypographyConfig.ProseWeight) -> String {
        switch weight {
        case .light: return L10n.tr("Light")
        case .regular: return L10n.tr("Regular")
        case .medium: return L10n.tr("Medium")
        }
    }
}

enum HeadingWeightTitles {
    static func title(_ weight: TypographyConfig.HeadingWeight) -> String {
        switch weight {
        case .regular: return L10n.tr("Regular")
        case .semibold: return L10n.tr("Semibold")
        case .bold: return L10n.tr("Bold")
        }
    }
}

enum ProjectSortOrderTitles {
    static func title(_ order: ProjectSortOrder) -> String {
        switch order {
        case .openedFirst: return L10n.tr("First opened")
        case .alphabetical: return L10n.tr("Alphabetical")
        }
    }
}

enum SidebarActionPositionTitles {
    static func title(_ position: SidebarActionPosition) -> String {
        switch position {
        case .top: return L10n.tr("Top")
        case .bottom: return L10n.tr("Bottom")
        }
    }
}

enum MonoFontChoices {
    static let systemMonospace = "SF Mono"

    static func families(installed: [String] = NSFontManager.shared.availableFontFamilies) -> [String] {
        [systemMonospace] + BodyFontChoices.families(installed: installed).filter { $0 != systemMonospace }
    }
}

/// Pure filtering, so the search behaviour is testable without a window.
enum PreferenceRowFilter {
    /// Keeps rows matching every word of the query, then drops section headers
    /// that ended up with nothing beneath them.  A query that matches a section
    /// title keeps that whole section.
    static func apply(_ rows: [PreferenceRow], query: String) -> [PreferenceRow] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return rows }

        func matches(_ row: PreferenceRow) -> Bool {
            let text = row.searchableText.lowercased()
            return words.allSatisfy(text.contains)
        }

        var kept: [PreferenceRow] = []
        var sectionMatched = false
        for row in rows {
            if row.isSection {
                sectionMatched = matches(row)
                kept.append(row)
                continue
            }
            if sectionMatched || matches(row) { kept.append(row) }
        }
        // Trailing pass: a header with no rows under it is noise.
        var pruned: [PreferenceRow] = []
        for (index, row) in kept.enumerated() {
            if row.isSection {
                let hasContent = kept[(index + 1)...].prefix { !$0.isSection }.isEmpty == false
                guard hasContent else { continue }
            }
            pruned.append(row)
        }
        return pruned
    }
}

private final class FlippedStackView: NSStackView {
    override var isFlipped: Bool { true }
}

@MainActor
/// The document's own typography, rendered at the size and weight the reader
/// has chosen: a heading, a sentence with a link and inline code, and a line of
/// source. Without it, choosing a font means finding a document to look at.
final class TypographyPreviewView: NSView {
    private let heading = NSTextField(labelWithString: "")
    private let prose = NSTextField(labelWithString: "")
    private let code = NSTextField(labelWithString: "")
    private var observer: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        for label in [heading, prose, code] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            heading.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18),
            heading.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            prose.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            prose.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18),
            prose.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 10),
            code.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            code.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18),
            code.topAnchor.constraint(equalTo: prose.bottomAnchor, constant: 10),
        ])
        observer = NotificationCenter.default.addObserver(
            forName: Preferences.didChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.tr("Typography preview"))
        setAccessibilityElement(true)
    }

    required init?(coder: NSCoder) { nil }

    deinit { observer.map(NotificationCenter.default.removeObserver) }

    override var intrinsicContentSize: NSSize { NSSize(width: 520, height: 150) }

    /// Background painted behind the sample's inline-code words, for tests.
    var inlineCodeSampleBackgroundForTesting: NSColor? {
        let sample = prose.attributedStringValue
        let range = (sample.string as NSString).range(of: "inline code")
        guard range.location != NSNotFound else { return nil }
        return sample.attribute(.backgroundColor, at: range.location, effectiveRange: nil) as? NSColor
    }

    private func refresh() {
        let sheet = DocumentWindowController.baseStyleSheet(
            theme: ThemeStore.shared.current,
            appearance: effectiveAppearance
        )
        layer?.backgroundColor = sheet.background.cgColor
        layer?.borderColor = sheet.rule.cgColor

        heading.stringValue = L10n.tr("A heading in the chosen face")
        heading.font = sheet.headingFont(level: 2)
        heading.textColor = sheet.headingColor(level: 2)

        // One sentence with the two inline marks that change typography most:
        // a link and a code word.
        let sentence = NSMutableAttributedString(
            string: L10n.tr("Readable prose, a "),
            attributes: [.font: sheet.bodyFont(), .foregroundColor: sheet.text]
        )
        sentence.append(NSAttributedString(
            string: L10n.tr("link"),
            attributes: [.font: sheet.bodyFont(), .foregroundColor: sheet.link]
        ))
        sentence.append(NSAttributedString(
            string: L10n.tr(" and "),
            attributes: [.font: sheet.bodyFont(), .foregroundColor: sheet.text]
        ))
        var codeAttributes = sheet.inlineCodeFontAttributes(blockPointSize: sheet.bodyFont().pointSize)
        codeAttributes[.foregroundColor] = sheet.text
        if sheet.inlineCodeBackgroundEnabled {
            codeAttributes[.backgroundColor] = sheet.inlineCodeBackground
        }
        sentence.append(NSAttributedString(string: "inline code", attributes: codeAttributes))
        prose.attributedStringValue = sentence

        code.stringValue = L10n.tr("Sources/DownrightApp/App/DocumentWindowController.swift:1")
        code.font = sheet.monoFont()
        code.textColor = sheet.textSecondary
    }
}

private final class ThemePreviewView: NSView {
    private let heading = NSTextField(labelWithString: L10n.tr("A clear document"))
    private let body = NSTextField(labelWithString: L10n.tr("Readable prose, a link, and `inline code`."))
    private let accent = NSTextField(labelWithString: "downright.md")
    private var observer: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        for label in [heading, body, accent] {
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
        }
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            heading.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            body.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            body.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 10),
            accent.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            accent.topAnchor.constraint(equalTo: body.bottomAnchor, constant: 8),
        ])
        observer = NotificationCenter.default.addObserver(
            forName: Preferences.didChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.tr("Theme preview"))
        setAccessibilityElement(true)
    }

    required init?(coder: NSCoder) { nil }

    deinit { observer.map(NotificationCenter.default.removeObserver) }

    override var intrinsicContentSize: NSSize { NSSize(width: 520, height: 112) }

    private func refresh() {
        let name = Preferences.shared.values.themeName
        guard let theme = ThemeStore.shared.themes.first(where: { $0.name == name }) else { return }
        let appearance = NSAppearance(named: theme.appearance == .dark ? .darkAqua : .aqua)
            ?? NSApp.effectiveAppearance
        let sheet = AppTheme.styleSheet(theme: theme, appearance: appearance)
        layer?.backgroundColor = sheet.background.cgColor
        layer?.borderColor = sheet.rule.cgColor
        heading.font = sheet.headingFont(level: 2)
        heading.textColor = sheet.headingColor(level: 2)
        body.font = sheet.bodyFont()
        body.textColor = sheet.text
        accent.font = sheet.monoFont()
        accent.textColor = sheet.link
    }
}

@MainActor
final class PreferencesPane: NSViewController, PreferenceSearchable {
    private let pane: SettingsPane
    /// Rows are re-read, not snapshotted.  A theme imported since the window
    /// was built, a history folder that has grown, an updater that has checked
    /// since — all of it is stale the moment it is captured.
    private let makeRows: () -> [PreferenceRow]
    private let stack = FlippedStackView()
    private let emptyLabel = NSTextField(labelWithString: L10n.tr("No settings match your search."))

    var searchQuery: String = "" {
        didSet {
            guard searchQuery != oldValue else { return }
            guard isViewLoaded else { return }
            rebuild()
            // A filtered pane is a different list.  The clip view clamps itself
            // when the rows no longer fill the window, but a query that still
            // overflows keeps the offset the previous list had — and lands the
            // user below every match it just found for them.
            scrollToTop()
        }
    }

    var searchMatchCount: Int {
        PreferenceRowFilter.apply(makeRows(), query: searchQuery)
            .filter { !$0.isSection }
            .count
    }

    init(pane: SettingsPane, rows: @escaping () -> [PreferenceRow]) {
        self.pane = pane
        self.makeRows = rows
        super.init(nibName: nil, bundle: nil)
        self.title = pane.title
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override func loadView() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)

        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .tertiaryLabelColor

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        // Only while there is something to scroll. Without this the scroller
        // track is drawn whenever the pane is as tall as its content — which a
        // legacy scroller style, or a connected mouse, shows as a full-height
        // grey bar down the right edge.
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.documentView = stack
        stack.translatesAutoresizingMaskIntoConstraints = false
        // The document view is its own height, not the clip view's: forcing it
        // to `>= clip` made "the content fits" and "the content exactly fills
        // the window" the same scrollable state, which is what drew the bar.
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        view = scroll
        rebuild()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let item = tabBarItem {
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
        }
    }

    /// Every appearance rebuilds: the window is long-lived and the values
    /// behind these controls are not.
    override func viewWillAppear() {
        super.viewWillAppear()
        rebuild()
    }

    private func rebuild() {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let rows = PreferenceRowFilter.apply(makeRows(), query: searchQuery)
        guard !rows.isEmpty else {
            stack.addArrangedSubview(emptyLabel)
            return
        }
        for row in rows { stack.addArrangedSubview(control(for: row)) }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .vertical)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        stack.addArrangedSubview(spacer)
        spacer.heightAnchor.constraint(greaterThanOrEqualToConstant: 1).isActive = true
    }

    private func scrollToTop() {
        guard let scroll = view as? NSScrollView else { return }
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private var tabBarItem: NSTabViewItem? {
        (parent as? NSTabViewController)?.tabViewItems.first { $0.viewController === self }
    }

    private func control(for row: PreferenceRow) -> NSView {
        switch row {
        case .section(let title):
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 12, weight: .semibold)
            label.textColor = .secondaryLabelColor
            return label

        case .note(let text):
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = .systemFont(ofSize: 11)
            label.textColor = .tertiaryLabelColor
            label.preferredMaxLayoutWidth = 520
            return label

        case .typographyPreview:
            let preview = TypographyPreviewView()
            preview.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                preview.widthAnchor.constraint(equalToConstant: 520),
                preview.heightAnchor.constraint(equalToConstant: 150),
            ])
            return preview

        case .themePreview:
            let preview = ThemePreviewView()
            preview.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                preview.widthAnchor.constraint(equalToConstant: 520),
                preview.heightAnchor.constraint(equalToConstant: 112),
            ])
            return preview

        case .toggle(let title, let help, let get, let set):
            let button = NSButton(checkboxWithTitle: title, target: nil, action: nil)
            button.state = get() ? .on : .off
            let handler = ActionHandler { set(button.state == .on) }
            button.target = handler
            button.action = #selector(ActionHandler.run)
            objc_setAssociatedObject(button, &PreferencesPane.handlerKey, handler, .OBJC_ASSOCIATION_RETAIN)
            return labelled(button, help: help)

        case .stepper(let title, let help, let range, let step, let get, let set):
            // The formatter comes from the row's own step, so a fractional
            // setting can actually be typed: a bare NumberFormatter allows zero
            // fraction digits and quietly rejects "1.55" for line height.
            let formatter = PreferencesPane.numberFormatter(range: range, step: step)
            let field = NSTextField(string: formatter.string(from: NSNumber(value: get())) ?? "")
            field.formatter = formatter
            field.widthAnchor.constraint(equalToConstant: 70).isActive = true
            let stepper = NSStepper()
            stepper.minValue = range.lowerBound
            stepper.maxValue = range.upperBound
            stepper.increment = step
            stepper.doubleValue = get()
            let updateValue: (Double) -> Void = { value in
                let value = min(range.upperBound, max(range.lowerBound, value))
                stepper.doubleValue = value
                field.stringValue = formatter.string(from: NSNumber(value: value)) ?? ""
                set(value)
            }
            let stepperHandler = ActionHandler { updateValue(stepper.doubleValue) }
            let fieldHandler = ActionHandler {
                guard let value = Double(field.stringValue) else {
                    field.stringValue = formatter.string(from: NSNumber(value: stepper.doubleValue)) ?? ""
                    return
                }
                updateValue(value)
            }
            stepper.target = stepperHandler
            stepper.action = #selector(ActionHandler.run)
            field.target = fieldHandler
            field.action = #selector(ActionHandler.run)
            objc_setAssociatedObject(stepper, &PreferencesPane.handlerKey, stepperHandler, .OBJC_ASSOCIATION_RETAIN)
            objc_setAssociatedObject(field, &PreferencesPane.handlerKey, fieldHandler, .OBJC_ASSOCIATION_RETAIN)

            var controls: [NSView] = [field, stepper]
            if let unit = Self.unit(for: title) {
                controls.append(NSTextField(labelWithString: unit))
            }
            let row = formRow(title: title, controls: controls)
            return labelled(row, help: help)

        case .choice(let title, let help, let options, let get, let set):
            let popup = NSPopUpButton()
            popup.autoenablesItems = false
            popup.addItems(withTitles: options)
            switch get() {
            case .index(let index):
                popup.selectItem(at: min(max(0, index), max(0, options.count - 1)))
            case .missing(let name):
                // Show what is stored, disabled, instead of silently selecting
                // something else: the setting and the popup must agree.
                popup.addItem(withTitle: L10n.tr("%@ (not available)", name))
                popup.lastItem?.isEnabled = false
                popup.select(popup.lastItem)
            }
            // The row label sits beside the popup, not on it; without this
            // VoiceOver announces only the selected item.
            popup.setAccessibilityLabel(title)
            if let help { popup.setAccessibilityHelp(help) }
            let handler = ActionHandler { set(popup.indexOfSelectedItem) }
            popup.target = handler
            popup.action = #selector(ActionHandler.run)
            objc_setAssociatedObject(popup, &PreferencesPane.handlerKey, handler, .OBJC_ASSOCIATION_RETAIN)

            popup.widthAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true
            let row = formRow(title: title, controls: [popup])
            return labelled(row, help: help)

        case .text(let title, let help, let get, let set):
            let field = NSTextField(string: get())
            field.widthAnchor.constraint(equalToConstant: 280).isActive = true
            let handler = ActionHandler { set(field.stringValue) }
            field.target = handler
            field.action = #selector(ActionHandler.run)
            objc_setAssociatedObject(field, &PreferencesPane.handlerKey, handler, .OBJC_ASSOCIATION_RETAIN)

            let row = formRow(title: title, controls: [field])
            return labelled(row, help: help)

        case .color(let title, let help, let get, let set):
            let well = NSColorWell()
            well.color = NSColor(hexString: get()) ?? AppTheme.styleSheet().inlineCodeBackground
            well.isContinuous = true
            well.setAccessibilityLabel(title)
            if let help { well.setAccessibilityHelp(help) }
            let handler = ActionHandler { set(well.color.themeColorHex) }
            well.target = handler
            well.action = #selector(ActionHandler.run)
            objc_setAssociatedObject(well, &PreferencesPane.handlerKey, handler, .OBJC_ASSOCIATION_RETAIN)
            well.widthAnchor.constraint(equalToConstant: 44).isActive = true

            let row = formRow(title: title, controls: [well])
            return labelled(row, help: help)

        case .button(let title, let action):
            let button = NSButton(title: title, target: nil, action: nil)
            let handler = ActionHandler(action)
            button.target = handler
            button.action = #selector(ActionHandler.run)
            objc_setAssociatedObject(button, &PreferencesPane.handlerKey, handler, .OBJC_ASSOCIATION_RETAIN)
            return button
        }
    }

    private func formRow(title: String, controls: [NSView]) -> NSView {
        let label = NSTextField(wrappingLabelWithString: title)
        label.alignment = .right
        label.maximumNumberOfLines = 2
        label.preferredMaxLayoutWidth = 176
        label.widthAnchor.constraint(equalToConstant: 176).isActive = true
        let row = NSStackView(views: [label] + controls)
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = 8
        return row
    }

    private static func unit(for title: String) -> String? {
        switch title {
        case "Size", "Text size adjustment", L10n.tr("Size"), L10n.tr("Text size adjustment"):
            return L10n.tr("pt")
        case "Line height", "Math scale", L10n.tr("Line height"), L10n.tr("Math scale"):
            return "×"
        case "Measure (characters)", L10n.tr("Measure (characters)"):
            return L10n.tr("characters")
        case "Large-file threshold", "Maximum size", L10n.tr("Large-file threshold"), L10n.tr("Maximum size"):
            return L10n.tr("MB")
        case "Keep versions for", L10n.tr("Keep versions for"):
            return L10n.tr("days")
        default:
            return nil
        }
    }

    /// Decimal places implied by a step: 1 → none, 0.05 → two.
    static func numberFormatter(range: ClosedRange<Double>, step: Double) -> NumberFormatter {
        let digits = step > 0 ? max(0, Int(ceil(-log10(step)))) : 0
        let formatter = NumberFormatter()
        formatter.locale = L10n.locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.allowsFloats = digits > 0
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = digits
        formatter.minimum = NSNumber(value: range.lowerBound)
        formatter.maximum = NSNumber(value: range.upperBound)
        return formatter
    }

    private func labelled(_ control: NSView, help: String?) -> NSView {
        guard let help else { return control }
        let hint = NSTextField(wrappingLabelWithString: help)
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .tertiaryLabelColor
        hint.preferredMaxLayoutWidth = 520
        let stack = NSStackView(views: [control, hint])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        return stack
    }

    private static var handlerKey: UInt8 = 0
}

final class ActionHandler: NSObject {
    private let block: () -> Void
    init(_ block: @escaping () -> Void) { self.block = block }
    @objc func run() { block() }
}

// MARK: - Form definitions

enum PreferencesForms {
    /// One row-builder per pane, evaluated afresh every time a pane appears.
    @MainActor
    static func rows(for pane: SettingsPane) -> () -> [PreferenceRow] {
        switch pane {
        case .general: return general
        case .appearance: return appearance
        case .typography: return typography
        case .editor: return editor
        case .history: return history
        case .updates: return updates
        case .keys: return { [] }
        }
    }

    /// The shortcut a command answers to right now.  Settings copy must never
    /// hard-code a chord: every binding here is user-editable.
    @MainActor
    static func shortcut(for command: Command) -> String? {
        KeybindingStore.shared.primaryBinding(for: command)?.displayString
    }

    @MainActor
    static func general() -> [PreferenceRow] {
        // Offering an editor that isn't installed makes "Open in Editor" fail
        // with no explanation, so the list is what this Mac actually has.
        let editors = ExternalEditor.allCases.filter(\.isInstalled)
        return [
            .section(L10n.tr("Tabs")),
            .choice(L10n.tr("Document tabs"),
                    help: L10n.tr("Where open documents are listed. Window tabs keep the native bar above the editor; the vertical placements hide it and put the list beside the editor instead."),
                    options: TabPlacement.allCases.map(\.title),
                    get: {
                        .index(TabPlacement.allCases.firstIndex(of: Preferences.shared.values.tabPlacement) ?? 0)
                    },
                    set: { index in
                        guard TabPlacement.allCases.indices.contains(index) else { return }
                        Preferences.shared.update { $0.tabPlacement = TabPlacement.allCases[index] }
                    }),

            .section(L10n.tr("On open")),
            .toggle(L10n.tr("Restore windows from the last session"), help: nil,
                    get: { Preferences.shared.values.restoreSession },
                    set: { value in Preferences.shared.update { $0.restoreSession = value } }),

            .choice(L10n.tr("When the last document closes"), help: nil,
                    options: LastDocumentCloseBehavior.allCases.map(\.title),
                    get: {
                        .index(LastDocumentCloseBehavior.allCases.firstIndex(of: Preferences.shared.values.lastDocumentCloseBehavior) ?? 0)
                    },
                    set: { index in
                        guard LastDocumentCloseBehavior.allCases.indices.contains(index) else { return }
                        Preferences.shared.update { $0.lastDocumentCloseBehavior = LastDocumentCloseBehavior.allCases[index] }
                    }),

            .section(L10n.tr("Language")),
            .choice(L10n.tr("Interface language"),
                    help: L10n.tr("Follows macOS by default. Menus, Settings, and new windows update immediately; reopen open documents, and relaunch Downright for system panels and updater dialogs."),
                    options: AppLanguage.allCases.map(\.title),
                    get: {
                        .index(AppLanguage.allCases.firstIndex(of: Preferences.shared.values.language) ?? 0)
                    },
                    set: { index in
                        guard AppLanguage.allCases.indices.contains(index) else { return }
                        Preferences.shared.update { $0.language = AppLanguage.allCases[index] }
                        NSApp.mainMenu = MainMenu.build()
                    }),

            .section(L10n.tr("Working with agents")),
            .toggle(L10n.tr("Watch files for external changes"),
                    help: L10n.tr("Marks what changed in the document while you were reading it."),
                    get: { Preferences.shared.values.watchFiles },
                    set: { value in Preferences.shared.update { $0.watchFiles = value } }),
            .toggle(L10n.tr("Resolve file paths in documents"),
                    help: L10n.tr("Underlines paths that aren't there, so a file an agent claims to have written is easy to check."),
                    get: { Preferences.shared.values.resolvePathTokens },
                    set: { value in Preferences.shared.update { $0.resolvePathTokens = value } }),
            .choice(L10n.tr("Open code files in"),
                    help: L10n.tr("Only apps installed on this Mac are listed."),
                    options: editors.map(\.title),
                    get: {
                        let current = Preferences.shared.values.externalEditor
                        if let index = editors.firstIndex(of: current) { return .index(index) }
                        return .missing(current.title)
                    },
                    set: { index in
                        guard editors.indices.contains(index) else { return }
                        Preferences.shared.update { $0.externalEditor = editors[index] }
                    }),
            .text(L10n.tr("Extra sibling folders"),
                  help: L10n.tr("Folder names, separated by commas, scanned one level down from the document. Reopen a document for a change here to reach it."),
                  get: { Preferences.shared.values.siblingScanDirectories.joined(separator: ", ") },
                  set: { value in
                      Preferences.shared.update {
                          $0.siblingScanDirectories = value
                              .split(separator: ",")
                              .map { $0.trimmingCharacters(in: .whitespaces) }
                              .filter { !$0.isEmpty }
                      }
                  }),
        ] + dualSidebarRows() + sidebarWidgetRows() + projectGrouping() + systemIntegration() + diagnostics()
    }

    /// Widget enablement, side assignment and order for the vertical sidebar.
    /// Every registered widget always has its rows, so arranging a widget does
    /// not depend on toggling it first or reopening the pane.
    @MainActor
    static func sidebarWidgetRows() -> [PreferenceRow] {
        let registry = SidebarWidgetRegistry.shared
        let positions: [VerticalTabsPosition] = [.left, .right]
        let settings = SidebarWidgetPreferences.resolved(
            Preferences.shared.values.sidebarWidgets,
            registry: registry
        )
        var rows: [PreferenceRow] = [
            .section(L10n.tr("Sidebar widgets")),
            .note(L10n.tr("Widgets appear in the vertical sidebar on the side you choose. Widgets on the other side appear when the second sidebar is shown.")),
        ]
        for setting in settings {
            guard let definition = registry.definition(for: setting.id) else { continue }
            let id = setting.id
            let title = definition.title
            rows.append(
                .toggle(
                    title,
                    help: L10n.tr("Show this widget in its vertical sidebar."),
                    get: {
                        SidebarWidgetPreferences.resolved(
                            Preferences.shared.values.sidebarWidgets,
                            registry: registry
                        ).first { $0.id == id }?.enabled ?? false
                    },
                    set: { enabled in
                        Preferences.shared.update { values in
                            values.sidebarWidgets = SidebarWidgetPreferences.updating(
                                values.sidebarWidgets,
                                id: id,
                                registry: registry
                            ) { $0.enabled = enabled }
                        }
                    }
                )
            )
            rows.append(
                .choice(
                    L10n.tr("%@ side", title),
                    help: L10n.tr("Choose which vertical sidebar shows this widget."),
                    options: [L10n.tr("On the left"), L10n.tr("On the right")],
                    get: {
                        let current = SidebarWidgetPreferences.resolved(
                            Preferences.shared.values.sidebarWidgets,
                            registry: registry
                        ).first { $0.id == id }?.position ?? .left
                        return .index(positions.firstIndex(of: current) ?? 0)
                    },
                    set: { index in
                        guard positions.indices.contains(index) else { return }
                        Preferences.shared.update { values in
                            values.sidebarWidgets = SidebarWidgetPreferences.updating(
                                values.sidebarWidgets,
                                id: id,
                                registry: registry
                            ) { $0.position = positions[index] }
                        }
                    }
                )
            )
            rows.append(
                .button(L10n.tr("Move %@ up", title), {
                    Preferences.shared.update { values in
                        values.sidebarWidgets = SidebarWidgetPreferences.moving(
                            values.sidebarWidgets,
                            id: id,
                            by: -1,
                            registry: registry
                        )
                    }
                })
            )
            rows.append(
                .button(L10n.tr("Move %@ down", title), {
                    Preferences.shared.update { values in
                        values.sidebarWidgets = SidebarWidgetPreferences.moving(
                            values.sidebarWidgets,
                            id: id,
                            by: 1,
                            registry: registry
                        )
                    }
                })
            )
        }
        return rows
    }

    /// Opt-in dual-sidebar controls. Kept out of projectGrouping so the
    /// open-documents sidebar can swap sides independently of grouping.
    @MainActor
    static func dualSidebarRows() -> [PreferenceRow] {
        var rows: [PreferenceRow] = [
            .section(L10n.tr("Sidebars")),
            .toggle(L10n.tr("Show second sidebar"),
                    help: L10n.tr("Show a second vertical sidebar opposite the open-documents sidebar; the open-documents sidebar can then be moved between the left and right."),
                    get: { Preferences.shared.values.secondSidebarEnabled },
                    set: { value in
                        Preferences.shared.update { $0.secondSidebarEnabled = value }
                    }),
        ]
        guard Preferences.shared.values.secondSidebarEnabled else { return rows }
        let positions: [VerticalTabsPosition] = [.left, .right]
        rows.append(.choice(L10n.tr("Open documents sidebar"),
                            help: L10n.tr("Choose which of the two vertical sidebars lists the open documents."),
                            options: [L10n.tr("On the left"), L10n.tr("On the right")],
                            get: {
                                .index(positions.firstIndex(
                                    of: Preferences.shared.values.openDocumentsSidebarPosition
                                ) ?? 0)
                            },
                            set: { index in
                                guard positions.indices.contains(index) else { return }
                                Preferences.shared.update {
                                    $0.openDocumentsSidebarPosition = positions[index]
                                }
                            }))
        return rows
    }

    /// Opt-in project grouping for the vertical sidebar and the controls that
    /// only make sense while it is on. Horizontal tabs never see these.
    @MainActor
    static func projectGrouping() -> [PreferenceRow] {
        var rows: [PreferenceRow] = [
            .section(L10n.tr("Projects")),
            .toggle(L10n.tr("Group documents by project"),
                    help: L10n.tr("In the vertical tab sidebar, list open documents under their Git project. Horizontal tabs and the document order stay flat."),
                    get: { Preferences.shared.values.groupVerticalTabsByProject },
                    set: { value in Preferences.shared.update { $0.groupVerticalTabsByProject = value } }),
        ]
        guard Preferences.shared.values.groupVerticalTabsByProject else { return rows }
        rows += [
            .choice(L10n.tr("Project order"),
                    help: L10n.tr("First opened keeps projects in the order you opened their first document. Alphabetical sorts by project name; Non-project stays last."),
                    options: ProjectSortOrder.allCases.map(ProjectSortOrderTitles.title),
                    get: {
                        .index(ProjectSortOrder.allCases.firstIndex(
                            of: Preferences.shared.values.verticalSidebarProjectSort
                        ) ?? 0)
                    },
                    set: { index in
                        guard ProjectSortOrder.allCases.indices.contains(index) else { return }
                        Preferences.shared.update {
                            $0.verticalSidebarProjectSort = ProjectSortOrder.allCases[index]
                        }
                    }),
            .choice(L10n.tr("Document order"),
                    help: L10n.tr("Orders documents inside each project. Opening order uses the stable number shown on the row; the workspace order is the tab order."),
                    options: DocumentSortOrder.allCases.map(\.localizedTitle),
                    get: {
                        .index(DocumentSortOrder.allCases.firstIndex(
                            of: Preferences.shared.values.verticalSidebarDocumentSort
                        ) ?? 0)
                    },
                    set: { index in
                        guard DocumentSortOrder.allCases.indices.contains(index) else { return }
                        Preferences.shared.update {
                            $0.verticalSidebarDocumentSort = DocumentSortOrder.allCases[index]
                        }
                    }),
            .toggle(L10n.tr("Show nested project folders"),
                    help: L10n.tr("Show project folders as a collapsible tree inside each project section. Use the sidebar folder action to turn the folder tree on or off."),
                    get: { Preferences.shared.values.verticalSidebarNestedFolders },
                    set: { value in
                        Preferences.shared.update { $0.verticalSidebarNestedFolders = value }
                    }),
            .toggle(L10n.tr("Expand projects when a document opens"),
                    help: L10n.tr("When a document opens in a folded project, unfold that project section in the vertical sidebar."),
                    get: { Preferences.shared.values.verticalSidebarAutoExpandProjectOnOpen },
                    set: { value in
                        Preferences.shared.update { $0.verticalSidebarAutoExpandProjectOnOpen = value }
                    }),
            .toggle(L10n.tr("Show project activity badges"),
                    help: L10n.tr("Show a red count badge on sidebar projects for new documents and unread updates."),
                    get: { Preferences.shared.values.verticalSidebarProjectActivityBadges },
                    set: { value in
                        Preferences.shared.update { $0.verticalSidebarProjectActivityBadges = value }
                    }),
            .toggle(L10n.tr("Move viewed documents forward"),
                    help: L10n.tr("When you look at a document with an opening number above 1, decrease its number by one and re-index the others."),
                    get: { Preferences.shared.values.compactOpeningOrderAfterViewing },
                    set: { value in
                        Preferences.shared.update { $0.compactOpeningOrderAfterViewing = value }
                    }),
            .choice(L10n.tr("Refresh button position"),
                    help: L10n.tr("Where the Refresh control sits in the vertical sidebar."),
                    options: SidebarActionPosition.allCases.map(SidebarActionPositionTitles.title),
                    get: {
                        .index(SidebarActionPosition.allCases.firstIndex(
                            of: Preferences.shared.values.verticalSidebarRefreshButtonPosition
                        ) ?? 0)
                    },
                    set: { index in
                        guard SidebarActionPosition.allCases.indices.contains(index) else { return }
                        Preferences.shared.update {
                            $0.verticalSidebarRefreshButtonPosition = SidebarActionPosition.allCases[index]
                        }
                    }),
            .toggle(L10n.tr("Refresh projects when the window becomes active"),
                    help: L10n.tr("Re-scan Git roots when you return to this window."),
                    get: { Preferences.shared.values.verticalSidebarRefreshOnFocus },
                    set: { value in Preferences.shared.update { $0.verticalSidebarRefreshOnFocus = value } }),
            .toggle(L10n.tr("Refresh projects on a timer"),
                    help: L10n.tr("Re-scan Git roots periodically while the sidebar is grouped."),
                    get: { Preferences.shared.values.verticalSidebarRefreshAfterTimer },
                    set: { value in Preferences.shared.update { $0.verticalSidebarRefreshAfterTimer = value } }),
            .toggle(L10n.tr("Show refresh feedback"),
                    help: L10n.tr("Briefly acknowledge a manual Refresh in the sidebar."),
                    get: { Preferences.shared.values.verticalSidebarRefreshVisualFeedback },
                    set: { value in Preferences.shared.update { $0.verticalSidebarRefreshVisualFeedback = value } }),
            .toggle(L10n.tr("Play a sound when refreshing"),
                    help: L10n.tr("Use a short system sound for a manual Refresh."),
                    get: { Preferences.shared.values.verticalSidebarRefreshSound },
                    set: { value in Preferences.shared.update { $0.verticalSidebarRefreshSound = value } }),
        ]
        if Preferences.shared.values.verticalSidebarRefreshAfterTimer {
            rows.append(.stepper(L10n.tr("Refresh interval"),
                                 help: L10n.tr("Seconds between automatic project re-scans."),
                                 range: 5...600, step: 5,
                                 get: { Double(Preferences.shared.values.verticalSidebarRefreshIntervalSeconds) },
                                 set: { value in
                                     Preferences.shared.update {
                                         $0.verticalSidebarRefreshIntervalSeconds = Int(value)
                                     }
                                 }))
        }
        return rows
    }

    /// Logging is a diagnostic, not a preference to tune: one switch that
    /// writes the file, and one button that shows where it went. The level
    /// stays a defaults key so nobody has to explain `trace` in the UI.
    @MainActor
    static func diagnostics() -> [PreferenceRow] {
        [
            .section(L10n.tr("Diagnostics")),
            .toggle(L10n.tr("Write a diagnostic log"),
                    help: L10n.tr("Records how long opening a document, switching tabs, and restoring the last session take. Nothing is written while this is off."),
                    get: { DebugLogging.isEnabled },
                    set: { value in
                        DebugLogging.isEnabled = value
                        AppLog.write(.info, "app", "diagnostic file logging enabled=\(value)")
                    }),
            .button(L10n.tr("Reveal log in Finder")) {
                AppDebugLog.shared.revealInFinder()
            },
        ]
    }

    @MainActor
    static func systemIntegration() -> [PreferenceRow] {
        var rows: [PreferenceRow] = [.section(L10n.tr("System integration"))]

        if SystemIntegration.isDefaultMarkdownHandler {
            rows.append(.note(L10n.tr("Markdown files open in Downright.")))
        } else {
            rows.append(.note(defaultHandlerDescription()))
            rows.append(.button(L10n.tr("Open Markdown Files with Downright")) {
                Task { @MainActor in
                    let failure = await SystemIntegration.makeDefaultMarkdownHandler()
                    if SystemIntegration.isDefaultMarkdownHandler {
                        report(L10n.tr("Markdown files now open in Downright."), detail: nil)
                    } else {
                        report(
                            L10n.tr("Couldn’t change the default app."),
                            detail: failure?.localizedDescription
                                ?? L10n.tr("Finder’s Get Info → Open With → Change All can set it directly.")
                        )
                    }
                }
            })
        }

        if SystemIntegration.commandLineToolIsBundled {
            rows.append(.button(
                SystemIntegration.isCommandLineToolInstalled
                    ? L10n.tr("Reinstall the down Command Line Tool")
                    : L10n.tr("Install the down Command Line Tool")
            ) {
                do {
                    let result = try SystemIntegration.installCommandLineTool()
                    guard !result.linked.isEmpty else {
                        report(
                            L10n.tr("Nothing was installed."),
                            detail: L10n.tr(
                                "Something else already owns %@ in %@.",
                                result.skipped.joined(separator: L10n.tr(" and ")),
                                result.directory.path
                            )
                        )
                        return
                    }
                    report(
                        L10n.tr(
                            "Installed %@ in %@.",
                            result.linked.joined(separator: L10n.tr(" and ")),
                            result.directory.path
                        ),
                        detail: result.isOnPath
                            ? nil
                            : L10n.tr("That folder isn’t on your PATH — add it to your shell profile to use the command.")
                    )
                } catch {
                    report(L10n.tr("Couldn’t install the command line tool."), detail: error.localizedDescription)
                }
            })
        }

        if SystemIntegration.quickLookExtensionsAreBundled {
            rows.append(.button(L10n.tr("Re-register Quick Look Previews and Icons")) {
                SystemIntegration.registerWithSystem(resetThumbnailCache: true) { enabled in
                    report(
                        enabled
                            ? L10n.tr("Quick Look previews and Finder icons are on.")
                            : L10n.tr("Quick Look needs one switch from you."),
                        detail: enabled
                            ? L10n.tr("Press space on a Markdown file to try it.")
                            : L10n.tr("System Settings → General → Login Items & Extensions → Quick Look, then tick Downright.")
                    )
                }
            })
            rows.append(.button(L10n.tr("Open Quick Look Settings")) {
                SystemIntegration.openQuickLookSettings()
            })
        } else {
            // A SwiftPM dev build genuinely cannot carry an `.appex`; saying so
            // beats offering a button that can only ever fail.
            rows.append(.note(L10n.tr("Quick Look previews are available in the installed release of Downright.")))
        }

        rows.append(contentsOf: agentIntegration())

        return rows
    }

    @MainActor
    static func agentIntegration() -> [PreferenceRow] {
        // The hook invokes `down` by absolute path, so without the CLI there is
        // nothing to install and a button would only ever fail.
        guard AgentIntegration.executablePath != nil else {
            return [.note(L10n.tr("Install the down command line tool above to let coding agents open Markdown here."))]
        }

        guard AgentIntegration.isInstalled else {
            return [
                .note(L10n.tr("Let coding agents open Markdown in Downright as they write it.")),
                .button(L10n.tr("Open Agent Edits in Downright")) {
                    do {
                        try AgentIntegration.install()
                        report(
                            L10n.tr("Agent edits now open in Downright."),
                            detail: L10n.tr("Added to %@.", AgentIntegration.settingsURL.path)
                        )
                    } catch {
                        report(L10n.tr("Couldn’t update the agent settings."), detail: error.localizedDescription)
                    }
                },
            ]
        }

        return [
            .note(L10n.tr("Coding agents open Markdown in Downright as they write it.")),
            .button(L10n.tr("Stop Opening Agent Edits")) {
                do {
                    try AgentIntegration.uninstall()
                    report(L10n.tr("Agent edits no longer open in Downright."), detail: nil)
                } catch {
                    report(L10n.tr("Couldn’t update the agent settings."), detail: error.localizedDescription)
                }
            },
        ]
    }

    /// Names the app that currently owns Markdown, so the row explains what it
    /// would be changing rather than only what it would be setting.
    @MainActor
    private static func defaultHandlerDescription() -> String {
        guard let type = SystemIntegration.claimedTypes.first,
              let handler = NSWorkspace.shared.urlForApplication(toOpen: type)
        else { return L10n.tr("No app is set to open Markdown files.") }
        let name = FileManager.default.displayName(atPath: handler.path)
        return L10n.tr("Markdown files currently open in %@.", name)
    }

    @MainActor
    private static func report(_ message: String, detail: String?) {
        let alert = NSAlert()
        alert.messageText = message
        if let detail { alert.informativeText = detail }
        alert.alertStyle = .informational
        alert.runModal()
    }

    /// The colour shown by the inline-code colour well: the persisted
    /// override when valid, otherwise the active theme palette's resolved
    /// inline-code background.
    @MainActor
    static func inlineCodeBackgroundHex() -> String {
        if let stored = Preferences.shared.values.inlineCodeBackgroundColor,
           NSColor(hexString: stored) != nil {
            return stored
        }
        let appearance = NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
        let sheet = DocumentWindowController.baseStyleSheet(
            theme: ThemeStore.shared.current,
            appearance: appearance
        )
        return sheet.inlineCodeBackground.themeColorHex
    }

    @MainActor
    static func typography() -> [PreferenceRow] {
        // Point a custom page that has drifted far from every preset back at
        // the two comfortable ones.  This is a note, never a change: the
        // reader's tokens stay exactly as chosen until they pick a preset.
        let guidance: [PreferenceRow] = Preferences.shared.values.typography.readsHeavy
            ? [.note(L10n.tr("This page is wider, larger or looser than Book or Working. Choosing Book or Working below returns to a comfortable page; nothing changes until you do."))]
            : []
        return [.typographyPreview] + guidance + [
            .section(L10n.tr("Body")),
            .choice(L10n.tr("Preset"), help: L10n.tr("Reading is set in New York, Working in SF Pro Text. A font family chosen below replaces the preset’s face."),
                    options: TypographyConfig.BodyPreset.allCases.map(L10n.bodyPresetTitle),
                    get: {
                        let presets = TypographyConfig.BodyPreset.allCases
                        let current = Preferences.shared.values.typography.preset
                        return .index(presets.firstIndex(of: current) ?? 0)
                    },
                    set: { index in
                        guard TypographyConfig.BodyPreset.allCases.indices.contains(index) else { return }
                        Preferences.shared.update {
                            $0.typography.preset = TypographyConfig.BodyPreset.allCases[index]
                        }
                    }),
            .choice(L10n.tr("Font family"),
                    help: L10n.tr("Sets body text and headings. Preset Default uses the preset’s face; code keeps the monospace family below."),
                    options: [BodyFontChoices.presetDefaultTitle] + BodyFontChoices.families(),
                    get: {
                        BodyFontChoices.selection(
                            for: Preferences.shared.values.typography.customBodyFamily,
                            families: BodyFontChoices.families()
                        )
                    },
                    set: { index in
                        let families = BodyFontChoices.families()
                        guard let family = BodyFontChoices.family(at: index, families: families) else { return }
                        Preferences.shared.update { $0.typography.bodyFamily = family }
                    }),
            .choice(L10n.tr("Weight"),
                    help: L10n.tr("How heavy prose is set. A family whose regular face reads heavy on a dark ground can be calmed down here."),
                    options: TypographyConfig.ProseWeight.allCases.map(ProseWeightTitles.title),
                    get: {
                        let current = Preferences.shared.values.typography.bodyWeight
                        return .index(TypographyConfig.ProseWeight.allCases.firstIndex(of: current) ?? 1)
                    },
                    set: { index in
                        guard TypographyConfig.ProseWeight.allCases.indices.contains(index) else { return }
                        Preferences.shared.update {
                            $0.typography.bodyWeight = TypographyConfig.ProseWeight.allCases[index]
                        }
                    }),
            .stepper(L10n.tr("Size"), help: nil, range: 11...24, step: 1,
                     get: { Double(Preferences.shared.values.typography.bodySize) },
                     set: { value in Preferences.shared.update { $0.typography.bodySize = CGFloat(value) } }),
            .stepper(L10n.tr("Text size adjustment"), help: L10n.tr("A quick app-wide nudge, also on the View menu."),
                     range: -4...10, step: 1,
                     get: { Double(Preferences.shared.values.textSizeAdjustment) },
                     set: { value in Preferences.shared.update { $0.textSizeAdjustment = CGFloat(value) } }),
            .choice(L10n.tr("Reading preset"),
                    help: L10n.tr("One choice sets size, measure, leading and weights. Every token stays adjustable afterwards."),
                    options: [
                        L10n.tr("Book"), L10n.tr("Working"), L10n.tr("Dense"),
                    ],
                    get: {
                        switch Preferences.shared.values.typography.pagePreset {
                        case .book: return .index(0)
                        case .working: return .index(1)
                        case .dense: return .index(2)
                        case nil: return .missing(L10n.tr("Custom"))
                        }
                    },
                    set: { index in
                        let presets: [TypographyConfig.PagePreset] = [.book, .working, .dense]
                        guard presets.indices.contains(index) else { return }
                        Preferences.shared.update { $0.typography.apply(presets[index]) }
                    }),
            .choice(L10n.tr("Type scale"), help: L10n.tr("One ratio sets every heading size."),
                    options: ["1.200", "1.250", "1.333"],
                    get: {
                        let ratio = Preferences.shared.values.typography.scaleRatio
                        return .index(ratio < 1.22 ? 0 : (ratio < 1.29 ? 1 : 2))
                    },
                    set: { index in
                        let ratios: [CGFloat] = [1.2, 1.25, 1.333]
                        guard ratios.indices.contains(index) else { return }
                        Preferences.shared.update {
                            $0.typography.scaleRatio = ratios[index]
                        }
                    }),
            .choice(L10n.tr("Heading weight"),
                    help: L10n.tr("Preset keeps the designed hierarchy: bold to H3, semibold H4–H5. A fixed weight applies to levels 1–5; H6 stays an italic note."),
                    options: [BodyFontChoices.presetDefaultTitle] + TypographyConfig.HeadingWeight.allCases.map(HeadingWeightTitles.title),
                    get: {
                        guard let current = Preferences.shared.values.typography.headingWeight else { return .index(0) }
                        let weights = TypographyConfig.HeadingWeight.allCases
                        return weights.firstIndex(of: current).map { .index($0 + 1) } ?? .index(0)
                    },
                    set: { index in
                        let weights = TypographyConfig.HeadingWeight.allCases
                        Preferences.shared.update {
                            $0.typography.headingWeight = index == 0
                                ? nil
                                : (weights.indices.contains(index - 1) ? weights[index - 1] : nil)
                        }
                    }),
            .stepper(L10n.tr("Line height"), help: nil, range: 1.2...2.0, step: 0.05,
                     get: { Double(Preferences.shared.values.typography.lineHeightMultiple) },
                     set: { value in Preferences.shared.update { $0.typography.lineHeightMultiple = CGFloat(value) } }),
            .choice(L10n.tr("Line width"),
                    help: L10n.tr("Choose a character measure, or Full width to use the available window. The default remains 70 characters; past about 90 the eye stops returning to the next line."),
                    options: TypographyConfig.measureChoices.map(L10n.measureTitle),
                    get: {
                        let value = TypographyConfig.clampedMeasureCharacters(Preferences.shared.values.typography.measureCharacters)
                        return .index(TypographyConfig.measureChoices.firstIndex(of: value) ?? 10)
                    },
                    set: { index in
                        guard TypographyConfig.measureChoices.indices.contains(index) else { return }
                        Preferences.shared.update { $0.typography.measureCharacters = TypographyConfig.measureChoices[index] }
                    }),

            .section(L10n.tr("Code")),
            .choice(L10n.tr("Monospace family"), help: nil,
                    options: MonoFontChoices.families(),
                    get: {
                        let fonts = MonoFontChoices.families()
                        let current = Preferences.shared.values.typography.monoFamily
                        return fonts.firstIndex(of: current).map { .index($0) } ?? .missing(current)
                    },
                    set: { index in
                        let fonts = MonoFontChoices.families()
                        guard fonts.indices.contains(index) else { return }
                        Preferences.shared.update { $0.typography.monoFamily = fonts[index] }
                    }),
            .choice(L10n.tr("Inline code family"),
                    help: L10n.tr("Set code words in a different monospace family from code blocks. Preset uses the family above."),
                    options: [BodyFontChoices.presetDefaultTitle] + MonoFontChoices.families(),
                    get: {
                        guard let family = Preferences.shared.values.typography.inlineCodeFamily else { return .index(0) }
                        let fonts = MonoFontChoices.families()
                        return fonts.firstIndex(of: family).map { .index($0 + 1) } ?? .missing(family)
                    },
                    set: { index in
                        let fonts = MonoFontChoices.families()
                        Preferences.shared.update {
                            $0.typography.inlineCodeFamily = index == 0
                                ? nil
                                : (fonts.indices.contains(index - 1) ? fonts[index - 1] : nil)
                        }
                    }),
            .stepper(L10n.tr("Inline code spacing"),
                     help: L10n.tr("Air on each side of a code word. The pill is measured from the glyphs, so this is the whole gap to the words beside it."),
                     range: 0...12, step: 1,
                     get: { Double(Preferences.shared.values.typography.inlineCodePadding) },
                     set: { value in Preferences.shared.update { $0.typography.inlineCodePadding = CGFloat(value) } }),
            .toggle(L10n.tr("Show inline code background"),
                    help: L10n.tr("Draw the tinted background behind inline code words. Turn off to keep code words in their monospace face without a background."),
                    get: { Preferences.shared.values.inlineCodeBackgroundEnabled },
                    set: { value in Preferences.shared.update { $0.inlineCodeBackgroundEnabled = value } }),
            .color(L10n.tr("Inline code background color"),
                   help: L10n.tr("The colour behind inline code words. Defaults to the active theme's palette colour."),
                   get: { PreferencesForms.inlineCodeBackgroundHex() },
                   set: { value in Preferences.shared.update { $0.inlineCodeBackgroundColor = value } }),
            .toggle(L10n.tr("Ligatures"), help: nil,
                    get: { Preferences.shared.values.typography.monoLigatures },
                    set: { value in Preferences.shared.update { $0.typography.monoLigatures = value } }),

            .section(L10n.tr("Detail")),
            .toggle(L10n.tr("Hanging punctuation and optical margins"),
                    help: L10n.tr("Makes text look set rather than merely laid out."),
                    get: { Preferences.shared.values.typography.opticalMargins },
                    set: { value in Preferences.shared.update { $0.typography.opticalMargins = value } }),
            .stepper(L10n.tr("Math scale"), help: L10n.tr("Sizes formulas to sit evenly against the body text."),
                     range: 0.8...1.3, step: 0.05,
                     get: { Double(Preferences.shared.values.typography.mathScale) },
                     set: { value in Preferences.shared.update { $0.typography.mathScale = CGFloat(value) } }),
        ]
    }

    @MainActor
    static func appearance() -> [PreferenceRow] {
        // Both lists are read here, on every rebuild, and again inside the
        // setters — an imported or reloaded theme must not leave the popup
        // indices pointing at names that have moved.
        let light = ThemeStore.shared.themes.filter { $0.appearance != .dark }.map(\.name)
        let dark = ThemeStore.shared.themes.filter { $0.appearance != .light }.map(\.name)
        return [
            .choice(L10n.tr("Quick Look appearance"),
                    help: L10n.tr("Preview files in System appearance by default, or keep a fixed Light or Dark surface."),
                    options: PreviewAppearance.allCases.map(L10n.previewAppearanceTitle),
                    get: {
                        .index(PreviewAppearance.allCases.firstIndex(of: Preferences.shared.values.previewAppearance) ?? 0)
                    },
                    set: { index in
                        guard PreviewAppearance.allCases.indices.contains(index) else { return }
                        Preferences.shared.update {
                            $0.previewAppearance = PreviewAppearance.allCases[index]
                        }
                    }),
            .section(L10n.tr("Themes")),
            .choice(L10n.tr("Light theme"), help: L10n.tr("Used when macOS is in Light appearance."),
                    options: light.map(L10n.themeDisplayName),
                    get: {
                        let name = Preferences.shared.values.themeName
                        return light.firstIndex(of: name).map { .index($0) } ?? .missing(name)
                    },
                    set: { index in
                        guard light.indices.contains(index) else { return }
                        Preferences.shared.update { $0.themeName = light[index] }
                    }),
            .choice(L10n.tr("Dark theme"), help: L10n.tr("Used when macOS is in Dark appearance."),
                    options: dark.map(L10n.themeDisplayName),
                    get: {
                        let name = Preferences.shared.values.darkThemeName
                        return dark.firstIndex(of: name).map { .index($0) } ?? .missing(name)
                    },
                    set: { index in
                        guard dark.indices.contains(index) else { return }
                        Preferences.shared.update { $0.darkThemeName = dark[index] }
                    }),
            .toggle(L10n.tr("Follow system appearance"),
                    help: L10n.tr("Switch between the light and dark themes as macOS does. Turn this off to keep the light theme in both."),
                    get: { Preferences.shared.values.followsSystemAppearance },
                    set: { value in Preferences.shared.update { $0.followsSystemAppearance = value } }),
            .themePreview,
            .note(L10n.tr("Themes live in ~/.config/downright/themes (or XDG_CONFIG_HOME/downright/themes), with Application Support still supported. Import Theme and Reload Themes are on the View menu.")),
        ]
    }

    @MainActor
    static func editor() -> [PreferenceRow] {
        [
            .section(L10n.tr("Saving")),
            .toggle(L10n.tr("Autosave while editing"),
                    help: L10n.tr("Writes changes to disk as you type. Turn this off when an agent or external tool is also writing the same file — the default is off for that reason."),
                    get: { Preferences.shared.values.autosaveEnabled },
                    set: { value in Preferences.shared.update { $0.autosaveEnabled = value } }),
            .section(L10n.tr("Typing")),
            .toggle(L10n.tr("Typewriter scrolling"), help: nil,
                    get: { Preferences.shared.values.typewriterScrolling },
                    set: { value in Preferences.shared.update { $0.typewriterScrolling = value } }),
            .toggle(L10n.tr("Use typographic substitutions"),
                    help: L10n.tr("Convert straight quotes and dashes while typing. Off keeps Markdown source exact."),
                    get: { Preferences.shared.values.typographicSubstitution },
                    set: { value in Preferences.shared.update { $0.typographicSubstitution = value } }),
            .section(L10n.tr("Display")),
            .toggle(L10n.tr("Show spaces and tabs"), help: L10n.tr("Draw whitespace markers in the visible part of the document."),
                    get: { Preferences.shared.values.showInvisibles },
                    set: { value in Preferences.shared.update { $0.showInvisibles = value } }),
            .toggle(L10n.tr("Borders around inline code"),
                    help: L10n.tr("Draw a hairline edge around code words in a paragraph. Off keeps only the tint, which reads quieter between the words either side."),
                    get: { Preferences.shared.values.inlineCodeBorders },
                    set: { value in Preferences.shared.update { $0.inlineCodeBorders = value } }),
            .toggle(L10n.tr("Reflow wrapped paragraphs"),
                    help: L10n.tr("Join source-wrapped prose visually without changing a byte of the file."),
                    get: { Preferences.shared.values.reflowHardWrappedParagraphs },
                    set: { value in Preferences.shared.update { $0.reflowHardWrappedParagraphs = value } }),
            .toggle(L10n.tr("Keep single newlines as line breaks"),
                    help: L10n.tr("Render each source line of a paragraph on its own line instead of joining them with spaces (CommonMark). Off follows CommonMark; the file is never changed."),
                    get: { Preferences.shared.values.preserveSoftLineBreaks },
                    set: { value in Preferences.shared.update { $0.preserveSoftLineBreaks = value } }),
            .toggle(L10n.tr("Keep tables rendered"),
                    help: L10n.tr("Clicking or selecting inside a table leaves it rendered. Typing in it still shows the source; Source and Edit Table… remain available."),
                    get: { Preferences.shared.values.keepTablesRendered },
                    set: { value in Preferences.shared.update { $0.keepTablesRendered = value } }),
            .toggle(L10n.tr("Keep diagrams rendered"),
                    help: L10n.tr("Clicking or selecting inside a Mermaid or PlantUML diagram leaves it rendered. Typing in it still shows the source; Source view remains available."),
                    get: { Preferences.shared.values.keepDiagramsRendered },
                    set: { value in Preferences.shared.update { $0.keepDiagramsRendered = value } }),
            .toggle(L10n.tr("Reveal syntax at every cursor"), help: L10n.tr("Show inline markers for extra insertion cursors too."),
                    get: { Preferences.shared.values.revealMarkersAtAllCursors },
                    set: { value in Preferences.shared.update { $0.revealMarkersAtAllCursors = value } }),
            .toggle(L10n.tr("Focus mode on open"), help: L10n.tr("Hide the surrounding chrome and panels for a single-column writing surface."),
                    get: { Preferences.shared.values.focusMode },
                    set: { value in Preferences.shared.update { $0.focusMode = value } }),
            .section(L10n.tr("Citations")),
            .toggle(L10n.tr("Render citations and bibliography"),
                    help: L10n.tr("Read bibliography and csl paths from YAML front matter, show [@key] as numbered citations, and draw a reference list at the end. Off leaves every document literal. Paths resolve only inside the document’s folder."),
                    get: { Preferences.shared.values.renderCitations },
                    set: { value in Preferences.shared.update { $0.renderCitations = value } }),
            .note(L10n.tr("Use front matter such as bibliography: references.bib and csl: ieee.csl. Bibliography files may be BibTeX (.bib), CSL JSON (.json), or CSL YAML (.yaml/.yml); numeric CSL styles are supported.")),
            .choice(L10n.tr("Default mode"), help: L10n.tr("How a document looks when you open it."),
                    options: RenderMode.userFacingModes.map(L10n.renderModeTitle),
                    get: {
                        let current = Preferences.shared.values.defaultMode
                        return .index(RenderMode.userFacingModes.firstIndex(of: current) ?? 0)
                    },
                    set: { index in
                        guard RenderMode.userFacingModes.indices.contains(index) else { return }
                        Preferences.shared.update { $0.defaultMode = RenderMode.userFacingModes[index] }
                    }),
            .section(L10n.tr("Performance")),
            .stepper(L10n.tr("Large-file threshold"),
                     help: L10n.tr("Megabytes. Above this, Downright estimates the layout from line counts instead of laying out the whole file before showing you anything."),
                     range: 1...1024, step: 1,
                     get: { Double(Preferences.shared.values.largeFileThresholdMegabytes) },
                     set: { value in Preferences.shared.update { $0.largeFileThresholdMegabytes = Int(value) } }),
        ]
    }

    @MainActor
    static func updates() -> [PreferenceRow] {
        let coordinator = UpdateCoordinator.shared
        guard coordinator.isUpdateConfigurationPresent else {
            return [
                .note(L10n.tr("This build carries no update configuration, so automatic updates are off. Install a release build to see update settings here.")),
            ]
        }
        return [
            .section(L10n.tr("Updates")),
            .note(L10n.tr("Downright checks a signed update feed over HTTPS. A downloaded update installs when you quit, so an editing session is never interrupted.")),
            .toggle(L10n.tr("Automatically check for updates"),
                    help: L10n.tr("Checks about every hour, and watches the release feed while the app is open. The menu command still works while this is off."),
                    get: { UpdateCoordinator.shared.automaticallyChecksForUpdates },
                    set: { value in UpdateCoordinator.shared.automaticallyChecksForUpdates = value }),
            .toggle(L10n.tr("Automatically download and install updates"),
                    help: L10n.tr("Downloads in the background and installs on the next normal quit. Turn it off to review each update first."),
                    get: { UpdateCoordinator.shared.automaticallyDownloadsUpdates },
                    set: { value in UpdateCoordinator.shared.automaticallyDownloadsUpdates = value }),
            .button(L10n.tr("Check Now")) { UpdateCoordinator.shared.checkForUpdates() },
            .section(L10n.tr("Status")),
            .note(UpdateCoordinator.shared.statusLine()),
        ]
    }

    @MainActor
    static func history() -> [PreferenceRow] {
        let timeline = shortcut(for: .versionTimeline).map { " (\($0))" } ?? ""
        let used = L10n.formatByteCount(Int64(SnapshotStore.shared.totalBytes()))
        return [
            .section(L10n.tr("Version history")),
            .note(L10n.tr(
                "Downright keeps a copy of the document every time something else writes to it, stored locally and deduplicated, so nothing is kept twice. That is where Version Timeline%@ gets the versions it shows you.",
                timeline
            )),
            .stepper(L10n.tr("Keep versions for"), help: L10n.tr("Days."), range: 1...365, step: 1,
                     get: { Double(Preferences.shared.values.historyMaximumDays) },
                     set: { value in Preferences.shared.update { $0.historyMaximumDays = Int(value) } }),
            .stepper(L10n.tr("Maximum size"), help: L10n.tr("Megabytes."), range: 50...5000, step: 50,
                     get: { Double(Preferences.shared.values.historyMaximumMegabytes) },
                     set: { value in Preferences.shared.update { $0.historyMaximumMegabytes = Int(value) } }),
            .note(L10n.tr("Currently using %@.", used)),
        ]
    }
}

// MARK: - Keybindings pane

@MainActor
final class KeybindingsPane: NSViewController, PreferenceSearchable {
    private let table = NSTableView()
    private let recordButton = NSButton(title: L10n.tr("Record Shortcut"), target: nil, action: nil)
    private let resetRowButton = NSButton(title: L10n.tr("Reset Shortcut"), target: nil, action: nil)
    private let allCommands: [Command] = KeybindingsPane.sortedCommands()
    private var commands: [Command] = []
    private var recordingRow: Int?
    private var keyMonitor: Any?
    private var resignKeyObserver: NSObjectProtocol?

    var searchQuery: String = "" {
        didSet {
            guard searchQuery != oldValue else { return }
            cancelRecording()
            applyFilter()
        }
    }

    var searchMatchCount: Int { KeybindingsPane.filtered(allCommands, query: searchQuery).count }

    /// The pane names itself here rather than in `loadView()`.  Its view is not
    /// loaded until the tab is first selected, and by then everything that reads
    /// a controller's title — the tab item's label above all — has already read
    /// it and settled on the class name.
    init() {
        super.init(nibName: nil, bundle: nil)
        title = SettingsPane.keys.title
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    /// Orders commands by menu bar section, then locale-aware display title
    /// (Pinyin order under `zh-Hans`).
    static func sortedCommands(_ commands: [Command] = Command.allCases) -> [Command] {
        let menuOrder = Dictionary(uniqueKeysWithValues: Command.Menu.allCases.enumerated().map { ($1, $0) })
        return commands.sorted { lhs, rhs in
            let leftMenu = menuOrder[lhs.menu] ?? .max
            let rightMenu = menuOrder[rhs.menu] ?? .max
            if leftMenu != rightMenu { return leftMenu < rightMenu }
            return L10n.compareForDisplay(lhs.title, rhs.title) == .orderedAscending
        }
    }

    /// Commands whose menu, localized or English name, or current shortcut
    /// matches every word typed.
    static func filtered(_ commands: [Command], query: String) -> [Command] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return commands }
        return commands.filter { command in
            let bindings = KeybindingStore.shared.bindings(for: command)
                .map(\.displayString).joined(separator: " ")
            let text = "\(command.menu.title) \(command.title) \(command.englishTitle) \(bindings)".lowercased()
            return words.allSatisfy(text.contains)
        }
    }

    override func loadView() {
        // A query typed before this pane was ever shown must survive the view
        // finally loading.
        commands = KeybindingsPane.filtered(allCommands, query: searchQuery)

        table.headerView = NSTableHeaderView()
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 22
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(beginRecordingSelectedRow)
        table.allowsEmptySelection = true
        // The table is the pane's main surface: let its columns share the
        // window instead of keeping the widths they were created with.
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.autoresizingMask = [.width]

        for (identifier, title, width) in [
            ("menu", L10n.tr("Menu"), 90.0), ("command", L10n.tr("Command"), 260.0), ("binding", L10n.tr("Shortcut"), 140.0),
        ] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
            column.title = title
            column.width = width
            column.resizingMask = .autoresizingMask
            table.addTableColumn(column)
        }

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        // Same rule as the form panes: a table that fits its window shows no bar.
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false

        let hint = NSTextField(labelWithString: L10n.tr("Select a command and press Record, or double-click its shortcut. ⌫ clears it, ⎋ stops recording."))
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .tertiaryLabelColor
        hint.lineBreakMode = .byWordWrapping
        hint.maximumNumberOfLines = 0

        recordButton.target = self
        recordButton.action = #selector(toggleRecording)
        resetRowButton.target = self
        resetRowButton.action = #selector(resetSelected)
        let resetAll = NSButton(title: L10n.tr("Reset All…"), target: self, action: #selector(resetAll))
        resetAll.hasDestructiveAction = true
        let footer = NSStackView(views: [NSView(), recordButton, resetRowButton, resetAll])
        footer.orientation = .horizontal
        footer.spacing = 8

        let stack = NSStackView(views: [scroll, hint, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let minimumTableHeight = scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 340)
        minimumTableHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            // Every row spans the stack's content width, so the table, the
            // hint and the footer all follow the Settings window.
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            hint.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            minimumTableHeight,
            scroll.heightAnchor.constraint(equalTo: stack.heightAnchor, constant: -86),
        ])

        // The tab controller sizes a pane by its own view; a bare stack keeps
        // its fitting size. A container pinned in both axes makes the pane
        // adopt the tab's size instead of a ~490 pt island.
        let container = NSView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        view = container
        refreshButtons()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let item = (parent as? NSTabViewController)?.tabViewItems.first(where: { $0.viewController === self }) {
            item.image = NSImage(systemSymbolName: SettingsPane.keys.symbol, accessibilityDescription: SettingsPane.keys.title)
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        table.reloadData()
        // A recorder that outlives the window would swallow the next keystroke
        // anywhere in the app, so it is torn down the moment focus leaves.
        if let window = view.window {
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancelRecording() }
            }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        cancelRecording()
        resignKeyObserver.map(NotificationCenter.default.removeObserver)
        resignKeyObserver = nil
    }

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        resignKeyObserver.map(NotificationCenter.default.removeObserver)
    }

    private func applyFilter() {
        commands = KeybindingsPane.filtered(allCommands, query: searchQuery)
        if isViewLoaded {
            table.reloadData()
            refreshButtons()
        }
    }

    // MARK: Recording

    @objc private func toggleRecording() {
        if recordingRow != nil {
            cancelRecording()
        } else {
            beginRecordingSelectedRow()
        }
    }

    @objc private func beginRecordingSelectedRow() {
        let clicked = table.clickedRow
        let row = clicked >= 0 ? clicked : table.selectedRow
        guard row >= 0, row < commands.count else { return }
        beginRecording(row: row)
    }

    private func beginRecording(row: Int) {
        // Always tear the previous monitor down first.  Two live monitors both
        // write into whichever row was recorded last, and the older one can
        // never be removed.
        cancelRecording()
        recordingRow = row
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integersIn: 0..<3))
        refreshButtons()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let row = self.recordingRow, row < self.commands.count else { return event }
            let command = self.commands[row]
            defer { self.endRecording() }

            if event.keyCode == 53 { return nil }                      // ⎋ cancels
            if event.keyCode == 51 {                                   // ⌫ clears
                KeybindingStore.shared.setBinding(nil, for: command)
                return nil
            }
            guard let key = KeyBinding.key(for: event) else { return nil }
            let binding = KeyBinding(key, event.modifierFlags.intersection(.deviceIndependentFlagsMask))

            let conflicts = KeybindingStore.shared.conflicts(for: binding, excluding: command)
            if !conflicts.isEmpty {
                // A local monitor is still on the event-dispatch stack here.
                // Tear it down before presenting so the modal loop cannot feed
                // a key back into the recorder.
                self.cancelRecording()
                DispatchQueue.main.async {
                    let alert = NSAlert()
                    alert.messageText = L10n.tr("%@ is already used", binding.displayString)
                    alert.informativeText = L10n.tr("Assigned to %@. Reassign it?", conflicts.map(\.title).joined(separator: ", "))
                    alert.addButton(withTitle: L10n.tr("Reassign"))
                    alert.addButton(withTitle: L10n.tr("Cancel"))
                    guard alert.runModal() == .alertFirstButtonReturn else { return }
                    for conflict in conflicts { KeybindingStore.shared.setBinding(nil, for: conflict) }
                    KeybindingStore.shared.setBinding(binding, for: command)
                    if let menu = NSApp.mainMenu { MainMenu.refreshKeyEquivalents(in: menu) }
                }
                return nil
            }
            KeybindingStore.shared.setBinding(binding, for: command)
            return nil
        }
    }

    /// Stops listening without changing anything.  Safe to call when nothing is
    /// being recorded, which is what makes it usable from every exit path.
    private func cancelRecording() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        guard recordingRow != nil else { return }
        recordingRow = nil
        if isViewLoaded {
            table.reloadData()
            refreshButtons()
        }
    }

    private func endRecording() {
        cancelRecording()
        if let menu = NSApp.mainMenu { MainMenu.refreshKeyEquivalents(in: menu) }
    }

    private func refreshButtons() {
        let hasSelection = table.selectedRow >= 0 && table.selectedRow < commands.count
        recordButton.title = recordingRow == nil ? L10n.tr("Record Shortcut") : L10n.tr("Cancel")
        recordButton.isEnabled = recordingRow != nil || hasSelection
        resetRowButton.isEnabled = hasSelection && recordingRow == nil
    }

    // MARK: Resetting

    @objc private func resetSelected() {
        let row = table.selectedRow
        guard row >= 0, row < commands.count else { return }
        // Restores the shipped chord for this command.  A command that ships
        // with several chords keeps only the first until `KeybindingStore`
        // learns how to drop a single override.
        KeybindingStore.shared.setBinding(
            KeybindingDefaults.table[commands[row]]?.first,
            for: commands[row]
        )
        table.reloadData()
        if let menu = NSApp.mainMenu { MainMenu.refreshKeyEquivalents(in: menu) }
    }

    @objc private func resetAll() {
        cancelRecording()
        let alert = NSAlert()
        alert.messageText = L10n.tr("Reset every keyboard shortcut?")
        alert.informativeText = L10n.tr("All of your custom shortcuts go back to the ones Downright ships with. This can't be undone.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.tr("Reset All"))
        alert.addButton(withTitle: L10n.tr("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        KeybindingStore.shared.resetToDefaults()
        table.reloadData()
        if let menu = NSApp.mainMenu { MainMenu.refreshKeyEquivalents(in: menu) }
    }

    @objc private func toggleVim(_ sender: NSButton) {
        Preferences.shared.update { $0.vimKeys = sender.state == .on }
        table.reloadData()
    }
}

extension KeybindingsPane: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { commands.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        // Moving to another command abandons the recording rather than pointing
        // it somewhere the user is no longer looking.
        cancelRecording()
        refreshButtons()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < commands.count else { return nil }
        let command = commands[row]
        let text: String
        switch tableColumn?.identifier.rawValue {
        case "menu": text = command.menu.title
        case "command": text = command.title
        default:
            if recordingRow == row {
                text = L10n.tr("Press a shortcut…")
            } else {
                text = KeybindingStore.shared.bindings(for: command)
                    .map(\.displayString).joined(separator: "  ")
            }
        }
        let field = NSTextField(labelWithString: text)
        field.font = tableColumn?.identifier.rawValue == "binding"
            ? .monospacedSystemFont(ofSize: 11, weight: .regular)
            : .systemFont(ofSize: 12)
        if recordingRow == row && tableColumn?.identifier.rawValue == "binding" {
            field.textColor = .controlAccentColor
        } else if KeybindingStore.shared.isOverridden(command) {
            field.textColor = .controlAccentColor
        }
        return field
    }
}
