import AppKit
import Foundation
import MarkdownCore
import MarkdownRender
import Testing

@testable import DownrightApp

@MainActor
private final class StubSidebarWidget: SidebarWidget {
    private let label = NSTextField(labelWithString: "Stub widget content")
    var widgetView: NSView { label }
    private(set) var appliedThemes: [String] = []
    private(set) var collapsedStates: [Bool] = []
    private(set) var refreshCount = 0

    func applyStyleSheet(_ styleSheet: StyleSheet) {
        appliedThemes.append(styleSheet.theme.name)
    }

    func setCollapsed(_ collapsed: Bool) {
        collapsedStates.append(collapsed)
        widgetView.isHidden = collapsed
    }

    func refresh() {
        refreshCount += 1
    }
}

@Suite("Sidebar widgets", .serialized)
@MainActor
struct SidebarWidgetTests {
    init() {
        _ = NSApplication.shared
    }

    private func stubDefinition(
        _ id: String,
        title: String? = nil,
        image: String = "star"
    ) -> SidebarWidgetDefinition {
        SidebarWidgetDefinition(
            id: id,
            title: title ?? "Widget \(id)",
            systemImage: image,
            makeWidget: { StubSidebarWidget() }
        )
    }

    private func styles() -> (light: StyleSheet, dark: StyleSheet) {
        let themes = ThemeStore.shared.themes
        let lightTheme = themes.first { $0.name == "Paper Light" } ?? ThemeStore.shared.current
        let darkTheme = themes.first { $0.name == "Warm Dark" } ?? lightTheme
        let light = AppTheme.styleSheet(
            theme: lightTheme,
            appearance: NSAppearance(named: .aqua) ?? NSApp.effectiveAppearance
        )
        let dark = AppTheme.styleSheet(
            theme: darkTheme,
            appearance: NSAppearance(named: .darkAqua) ?? NSApp.effectiveAppearance
        )
        return (light, dark)
    }

    // MARK: - Registry and model

    @Test func registryLoadsBuiltInWidgetAndAcceptsNewDefinitions() throws {
        let registry = SidebarWidgetRegistry()
        #expect(registry.definitions.map(\.id) == [
            SidebarWidgetSetting.documentStatsID,
            SidebarWidgetSetting.outlineID,
        ])
        let builtIn = try #require(registry.definition(for: SidebarWidgetSetting.documentStatsID))
        #expect(builtIn.title == L10n.tr("Document statistics"))
        #expect(builtIn.makeWidget() is DocumentStatsWidget)
        let outline = try #require(registry.definition(for: SidebarWidgetSetting.outlineID))
        #expect(outline.title == L10n.tr("Outline"))
        #expect(outline.makeWidget() is SidebarOutlineWidget)

        registry.register(stubDefinition("custom", title: "Custom widget", image: "sparkles"))
        #expect(registry.definitions.map(\.id) == [
            SidebarWidgetSetting.documentStatsID,
            SidebarWidgetSetting.outlineID,
            "custom",
        ])
        #expect(registry.definition(for: "custom")?.title == "Custom widget")

        // Registering the same stable id replaces it in place rather than
        // creating a duplicate.
        registry.register(stubDefinition("custom", title: "Updated custom"))
        #expect(registry.definitions.map(\.id) == [
            SidebarWidgetSetting.documentStatsID,
            SidebarWidgetSetting.outlineID,
            "custom",
        ])
        #expect(registry.definition(for: "custom")?.title == "Updated custom")
    }

    @Test func resolvedSettingsKeepSavedOrderIgnoreUnknownIDsAndAppendNewWidgets() {
        let registry = SidebarWidgetRegistry(definitions: [
            stubDefinition("a"),
            stubDefinition("b"),
            stubDefinition("c"),
        ])
        let saved = [
            SidebarWidgetSetting(id: "ghost", enabled: true, position: .right),
            SidebarWidgetSetting(id: "b", enabled: true, position: .right),
            SidebarWidgetSetting(id: "b", enabled: false, position: .left),
        ]
        let resolved = SidebarWidgetPreferences.resolved(saved, registry: registry)
        #expect(resolved.map(\.id) == ["b", "a", "c"])
        #expect(resolved[0] == SidebarWidgetSetting(id: "b", enabled: true, position: .right))
        #expect(resolved[1].enabled == false && resolved[1].position == .left)
        #expect(resolved[2].enabled == false && resolved[2].position == .left)

        let updated = SidebarWidgetPreferences.updating(
            resolved,
            id: "a",
            registry: registry
        ) {
            $0.enabled = true
            $0.position = .right
        }
        #expect(updated.first { $0.id == "a" } == SidebarWidgetSetting(
            id: "a", enabled: true, position: .right
        ))

        let moved = SidebarWidgetPreferences.moving(
            updated,
            id: "c",
            by: -1,
            registry: registry
        )
        #expect(moved.map(\.id) == ["b", "c", "a"])
        #expect(SidebarWidgetPreferences.moving(
            moved, id: "b", by: -1, registry: registry
        ).map(\.id) == ["b", "c", "a"], "moving past the top is a no-op")
        #expect(SidebarWidgetPreferences.moving(
            moved, id: "a", by: 1, registry: registry
        ).map(\.id) == ["b", "c", "a"], "moving past the bottom is a no-op")
    }

    @Test func widgetSettingsDecodeDefaultsAndPersistThroughPreferencesFile() throws {
        let defaults = try JSONDecoder().decode(
            Preferences.Values.self,
            from: Data("{}".utf8)
        )
        #expect(defaults.sidebarWidgets == SidebarWidgetSetting.defaults)
        #expect(defaults.sidebarWidgets.first?.enabled == false)

        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        let expected = [
            SidebarWidgetSetting(id: SidebarWidgetSetting.documentStatsID, enabled: true, position: .right),
        ]
        Preferences.shared.update { $0.sidebarWidgets = expected }

        let data = try Data(contentsOf: AppPaths.preferencesFile)
        let decoded = try JSONDecoder().decode(Preferences.Values.self, from: data)
        #expect(decoded.sidebarWidgets == expected)
    }

    // MARK: - Host

    @Test func hostPlacesOrdersReordersAndThemesWidgets() throws {
        let styles = styles()
        let registry = SidebarWidgetRegistry(definitions: [
            stubDefinition("a", title: "Alpha widget"),
            stubDefinition("b", title: "Beta widget"),
            stubDefinition("c", title: "Charlie widget"),
        ])
        let host = SidebarWidgetHostView(styleSheet: styles.light)
        host.configure(
            settings: [
                SidebarWidgetSetting(id: "a", enabled: true, position: .left),
                SidebarWidgetSetting(id: "b", enabled: true, position: .right),
                SidebarWidgetSetting(id: "c", enabled: true, position: .left),
            ],
            side: .left,
            registry: registry
        )
        #expect(!host.isHidden)
        #expect(host.widgetIDsForTesting == ["a", "c"])
        #expect(host.cardCountForTesting == 2)
        #expect(host.cardTitlesForTesting == ["Alpha widget", "Charlie widget"])
        #expect(host.activeWidgetsForTesting["a"] is StubSidebarWidget)
        let firstWidget = try #require(host.activeWidgetsForTesting["a"] as? StubSidebarWidget)
        #expect(firstWidget.appliedThemes.last == styles.light.theme.name)
        #expect(firstWidget.collapsedStates.last == false)

        host.configure(
            settings: [
                SidebarWidgetSetting(id: "a", enabled: true, position: .left),
                SidebarWidgetSetting(id: "b", enabled: true, position: .right),
                SidebarWidgetSetting(id: "c", enabled: true, position: .left),
            ],
            side: .right,
            registry: registry
        )
        #expect(host.widgetIDsForTesting == ["b"])
        #expect(host.cardTitlesForTesting == ["Beta widget"])

        host.configure(
            settings: [
                SidebarWidgetSetting(id: "c", enabled: true, position: .left),
                SidebarWidgetSetting(id: "a", enabled: true, position: .left),
                SidebarWidgetSetting(id: "b", enabled: false, position: .left),
            ],
            side: .left,
            registry: registry
        )
        #expect(host.widgetIDsForTesting == ["c", "a"])
        #expect(host.cardTitlesForTesting == ["Charlie widget", "Alpha widget"])

        host.styleSheet = styles.dark
        #expect(host.styleSheet.theme.name == styles.dark.theme.name)
        #expect(host.cardTitleColorForTesting("c")?.isEqual(styles.dark.textSecondary) == true)
        #expect(
            (host.activeWidgetsForTesting["c"] as? StubSidebarWidget)?.appliedThemes.last
                == styles.dark.theme.name
        )

        host.isCollapsed = true
        #expect(host.cardCountForTesting == 0)
        #expect(host.railItemCountForTesting == 2)
        #expect(host.railLabelsForTesting == ["Charlie widget", "Alpha widget"])
        #expect(
            (host.activeWidgetsForTesting["c"] as? StubSidebarWidget)?.collapsedStates.last == true
        )
        #expect(host.activeWidgetsForTesting["c"]?.widgetView.isHidden == true)

        host.isCollapsed = false
        #expect(host.cardCountForTesting == 2)
        #expect(host.railItemCountForTesting == 0)
        #expect(host.activeWidgetsForTesting["c"]?.widgetView.isHidden == false)

        host.configure(
            settings: [
                SidebarWidgetSetting(id: "a", enabled: false, position: .left),
                SidebarWidgetSetting(id: "b", enabled: true, position: .right),
            ],
            side: .left,
            registry: registry
        )
        #expect(host.isHidden)
        #expect(host.widgetIDsForTesting.isEmpty)
        #expect(host.cardCountForTesting == 0)
    }

    // MARK: - Sidebar integration

    @Test func widgetsAppearInTheOpenDocumentsSidebarAndFollowPlacementAndRail() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 220
            $0.secondSidebarEnabled = false
            $0.openDocumentsSidebarPosition = .left
            $0.secondarySidebarCollapsed = false
            $0.secondarySidebarWidth = 200
            $0.sidebarWidgets = [
                SidebarWidgetSetting(
                    id: SidebarWidgetSetting.documentStatsID,
                    enabled: true,
                    position: .left
                ),
            ]
        }

        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 1200, height: 700))
        controller.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: window))
        window.layoutIfNeeded()

        let sidebar = try #require(controller.verticalTabsSidebar)
        let secondary = try #require(controller.secondarySidebar)
        #expect(sidebar.widgetHost.hasActiveWidgets)
        #expect(sidebar.widgetHost.cardCountForTesting == 1)
        #expect(sidebar.widgetHost.cardTitlesForTesting == [L10n.tr("Document statistics")])
        let card = try #require(
            sidebar.widgetHost.cardForTesting(SidebarWidgetSetting.documentStatsID)
        )
        sidebar.layoutSubtreeIfNeeded()
        #expect(card.frame.height > 20)
        let cardFrame = card.convert(card.bounds, to: sidebar)
        #expect(cardFrame.minX >= -1 && cardFrame.maxX <= sidebar.bounds.width + 1)

        // The selectable icon-rail strategy keeps the collapsed 46 pt rail
        // with a compact icon and its title.
        controller.sidebarCollapseStrategy = SidebarCollapseStrategies.iconRail
        Preferences.shared.update { $0.verticalTabsCollapsed = true }
        controller.applyVerticalTabsPreference()
        window.layoutIfNeeded()
        #expect(abs(sidebar.frame.width - VerticalTabsSidebarView.railWidth) < 1)
        #expect(sidebar.widgetHost.cardCountForTesting == 0)
        #expect(sidebar.widgetHost.railItemCountForTesting == 1)
        #expect(sidebar.widgetHost.railLabelsForTesting == [L10n.tr("Document statistics")])
        let railItem = try #require(sidebar.widgetHost.arrangedSubviews.first)
        sidebar.widgetHost.layoutSubtreeIfNeeded()
        #expect(abs(railItem.frame.width - VerticalTabsSidebarView.railWidth) < 1)
        #expect(railItem.frame.height > 0)

        // Moving the widget to the right shows it in the second sidebar, and
        // swapping the open-documents sidebar moves the widget back with the
        // physical right side.
        Preferences.shared.update {
            $0.verticalTabsCollapsed = false
            $0.secondSidebarEnabled = true
            $0.openDocumentsSidebarPosition = .left
            $0.sidebarWidgets = [
                SidebarWidgetSetting(
                    id: SidebarWidgetSetting.documentStatsID,
                    enabled: true,
                    position: .right
                ),
            ]
        }
        controller.applyVerticalTabsPreference()
        window.layoutIfNeeded()
        #expect(!sidebar.widgetHost.hasActiveWidgets)
        #expect(secondary.widgetHost.hasActiveWidgets)
        #expect(secondary.widgetHost.cardCountForTesting == 1)
        #expect(secondary.position == .right)

        Preferences.shared.update { $0.openDocumentsSidebarPosition = .right }
        controller.applyVerticalTabsPreference()
        window.layoutIfNeeded()
        #expect(sidebar.position == .right)
        #expect(secondary.position == .left)
        #expect(sidebar.widgetHost.hasActiveWidgets)
        #expect(!secondary.widgetHost.hasActiveWidgets)
        #expect(controller.documentArea.frame.height > 500)
    }

    @Test func documentStatsWidgetShowsActiveDocumentAndRefreshesWhenItCloses() throws {
        let previousProvider = OpenDocumentsModel.openDocuments
        defer {
            OpenDocumentsModel.openDocuments = previousProvider
            OpenDocumentsModel.shared.refresh()
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-stats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("notes.md")
        try "one two three four five\n".write(to: file, atomically: true, encoding: .utf8)

        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(file, mode: .read)
        OpenDocumentsModel.openDocuments = { [controller] }
        OpenDocumentsModel.shared.refresh()

        let host = SidebarWidgetHostView(styleSheet: styles().light)
        host.configure(
            settings: [
                SidebarWidgetSetting(
                    id: SidebarWidgetSetting.documentStatsID,
                    enabled: true,
                    position: .left
                ),
            ],
            side: .left,
            registry: SidebarWidgetRegistry()
        )
        let widget = try #require(
            host.activeWidgetsForTesting[SidebarWidgetSetting.documentStatsID] as? DocumentStatsWidget
        )
        let words = controller.markdownDocument.text
            .split(whereSeparator: { $0.isWhitespace })
            .count
        let minutes = max(1, (words + 199) / 200)
        #expect(widget.titleText == controller.displayTitle)
        #expect(widget.detailText == L10n.tr("%lld words · %lld min read", words, minutes))
        #expect(widget.widgetView.accessibilityLabel() == L10n.tr("Document statistics"))

        OpenDocumentsModel.openDocuments = { [] }
        OpenDocumentsModel.shared.refresh()
        #expect(widget.titleText == L10n.tr("No open document"))
        #expect(widget.detailText == L10n.tr("Open a document to see its reading statistics."))
    }

    @Test func settingsExposeWidgetEnablementPlacementAndOrder() {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update { $0.sidebarWidgets = SidebarWidgetSetting.defaults }
        let title = L10n.tr("Document statistics")
        let rows = PreferencesForms.sidebarWidgetRows()
        #expect(rows.contains {
            if case .section(let name) = $0 { return name == L10n.tr("Sidebar widgets") }
            return false
        })
        #expect(rows.contains {
            if case .button(let name, _) = $0 { return name == L10n.tr("Move %@ up", title) }
            return false
        })
        #expect(rows.contains {
            if case .button(let name, _) = $0 { return name == L10n.tr("Move %@ down", title) }
            return false
        })
        #expect(rows.contains {
            if case .toggle(let name, _, _, _) = $0 { return name == L10n.tr("Outline") }
            return false
        })

        var foundToggle = false
        var foundChoice = false
        for row in rows {
            switch row {
            case .toggle(let name, let help, let get, let set) where name == title:
                foundToggle = true
                #expect(help == L10n.tr("Show this widget in its vertical sidebar."))
                #expect(!get())
                set(true)
                #expect(get())
                let saved = Preferences.shared.values.sidebarWidgets.first {
                    $0.id == SidebarWidgetSetting.documentStatsID
                }
                #expect(saved?.enabled == true)
            case .choice(let name, let help, let options, let get, let set)
                where name == L10n.tr("%@ side", title):
                foundChoice = true
                #expect(help == L10n.tr("Choose which vertical sidebar shows this widget."))
                #expect(options == [L10n.tr("On the left"), L10n.tr("On the right")])
                if case .index(let initial) = get() {
                    #expect(initial == 0)
                } else {
                    Issue.record("widget side choice did not start on the left")
                }
                set(1)
                if case .index(let updated) = get() {
                    #expect(updated == 1)
                } else {
                    Issue.record("widget side choice did not update to the right")
                }
                let saved = Preferences.shared.values.sidebarWidgets.first {
                    $0.id == SidebarWidgetSetting.documentStatsID
                }
                #expect(saved?.position == .right)
            default:
                break
            }
        }
        #expect(foundToggle && foundChoice)
    }

    @Test func widgetsRenderInARealDocumentWindowAndKeepTheEditorClickable() async throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 200
            $0.secondSidebarEnabled = false
            $0.sidebarWidgets = [
                SidebarWidgetSetting(
                    id: SidebarWidgetSetting.documentStatsID,
                    enabled: true,
                    position: .left
                ),
            ]
        }
        try await UIDriver.withDocument("# Title\n\nBody text for the widget sidebar.\n") { ui in
            ui.layout()
            let sidebar = try #require(ui.controller.verticalTabsSidebar)
            let documentArea = try #require(ui.controller.documentArea)
            #expect(sidebar.widgetHost.hasActiveWidgets)
            #expect(sidebar.widgetHost.cardCountForTesting == 1)
            #expect(documentArea.frame.height > 500)
            #expect(documentArea.frame.width > 400)
            try ui.click(onText: "Body text")
            let caret = ui.selectedSourceRange
            #expect(caret.length == 0 && caret.location >= 9 && caret.location < 30)
            try ui.type("X")
            #expect(ui.source.contains("X"))
        }
    }

    @Test func outlineBuilderNestsHeadingsAndHidesCollapsedDescendants() throws {
        let parsed = MarkdownParser.parse("""
        # Title

        ## Alpha

        ### Deep

        ## Beta
        """)
        let rows = SidebarOutlineBuilder.rows(headings: parsed.headings)
        #expect(rows.map(\.title) == ["Title", "Alpha", "Deep", "Beta"])
        #expect(rows.map(\.depth) == [0, 1, 2, 1])
        #expect(rows[0].hasChildren && rows[0].isCollapsed == false)
        #expect(rows[2].hasChildren == false)

        let collapsed = SidebarOutlineBuilder.rows(
            headings: parsed.headings,
            collapsedSlugs: ["alpha"]
        )
        #expect(collapsed.map(\.title) == ["Title", "Alpha", "Beta"])
        #expect(collapsed.map(\.depth) == [0, 1, 1])
        #expect(collapsed[1].isCollapsed)
    }

    @Test func outlineWidgetShowsActiveDocumentHeadingsAndNavigates() throws {
        let source = "# Title\n\n## Alpha\n\n### Deep\n\n## Beta\n\nBody.\n"
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-outline-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("outline.md")
        try source.write(to: file, atomically: true, encoding: .utf8)

        let previousProvider = OpenDocumentsModel.openDocuments
        defer {
            OpenDocumentsModel.openDocuments = previousProvider
            OpenDocumentsModel.shared.refresh()
        }
        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(file, mode: .read)
        OpenDocumentsModel.openDocuments = { [controller] }
        OpenDocumentsModel.shared.refresh()

        let host = SidebarWidgetHostView(styleSheet: styles().light)
        host.configure(
            settings: [
                SidebarWidgetSetting(
                    id: SidebarWidgetSetting.outlineID,
                    enabled: true,
                    position: .left
                ),
            ],
            side: .left,
            registry: SidebarWidgetRegistry()
        )
        let widget = try #require(
            host.activeWidgetsForTesting[SidebarWidgetSetting.outlineID] as? SidebarOutlineWidget
        )
        #expect(widget.rowTitlesForTesting == ["Title", "Alpha", "Deep", "Beta"])
        #expect(widget.rowDepthsForTesting == [0, 1, 2, 1])
        #expect(widget.tableRowCountForTesting == 4)
        #expect(widget.currentHeadingIndexForTesting == 0)

        var selected: [SidebarOutlineRow] = []
        widget.onSelectHeadingForTesting = { selected.append($0) }
        widget.selectRowForTesting(3)
        #expect(selected.map(\.title) == ["Beta"])

        widget.toggleHeadingForTesting("alpha")
        #expect(widget.rowTitlesForTesting == ["Title", "Alpha", "Beta"])
        widget.toggleHeadingForTesting("alpha")
        #expect(widget.rowTitlesForTesting == ["Title", "Alpha", "Deep", "Beta"])

        // Multiple widgets can share one host and retain their own cards.
        host.configure(
            settings: [
                SidebarWidgetSetting(id: SidebarWidgetSetting.documentStatsID, enabled: true, position: .left),
                SidebarWidgetSetting(id: SidebarWidgetSetting.outlineID, enabled: true, position: .left),
            ],
            side: .left,
            registry: SidebarWidgetRegistry()
        )
        #expect(host.widgetIDsForTesting == [
            SidebarWidgetSetting.documentStatsID,
            SidebarWidgetSetting.outlineID,
        ])
        #expect(host.cardCountForTesting == 2)
        #expect(host.cardTitlesForTesting == [L10n.tr("Document statistics"), L10n.tr("Outline")])
    }

    @Test func outlineWidgetShowsEmptyStatesWhenNoDocumentOrHeadings() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-outline-empty-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let previousProvider = OpenDocumentsModel.openDocuments
        defer {
            OpenDocumentsModel.openDocuments = previousProvider
            OpenDocumentsModel.shared.refresh()
        }
        OpenDocumentsModel.openDocuments = { [] }
        let emptyWidget = SidebarOutlineWidget()
        #expect(emptyWidget.rowCountForTesting == 0)
        #expect(emptyWidget.emptyMessageForTesting == L10n.tr("No open document"))

        let file = root.appendingPathComponent("plain.md")
        try "Just prose, no headings.\n".write(to: file, atomically: true, encoding: .utf8)
        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(file, mode: .read)
        OpenDocumentsModel.openDocuments = { [controller] }
        let plainWidget = SidebarOutlineWidget()
        #expect(plainWidget.rowCountForTesting == 0)
        #expect(plainWidget.emptyMessageForTesting == L10n.tr("No headings"))
    }

    // MARK: - Widget picker, empty state and section headers

    @Test func widgetPickerListsRegisteredWidgetsWithPreviewsAndSelects() throws {
        let registry = SidebarWidgetRegistry()
        let picker = SidebarWidgetPickerView(
            definitions: registry.definitions,
            activeIDs: [SidebarWidgetSetting.documentStatsID],
            styleSheet: styles().light,
            onSelect: { _ in }
        )
        #expect(picker.rowTitlesForTesting == [L10n.tr("Document statistics"), L10n.tr("Outline")])
        #expect(picker.addedFlagsForTesting == [true, false])
        let definitions = picker.rowDefinitionsForTesting
        #expect(definitions.allSatisfy { !$0.summary.isEmpty && !$0.previewLines.isEmpty })
        let preferred = picker.preferredSize
        #expect(preferred.width == 340 && preferred.height > 120)
        picker.layoutSubtreeIfNeeded()
        #expect(picker.rowHeightsForTesting.count == 2)
        #expect(picker.rowHeightsForTesting.allSatisfy { $0 > 40 })

        var selected: [String] = []
        let selecting = SidebarWidgetPickerView(
            definitions: registry.definitions,
            activeIDs: [],
            styleSheet: styles().dark,
            onSelect: { selected.append($0) }
        )
        selecting.selectRowForTesting(1)
        #expect(selected == [SidebarWidgetSetting.outlineID])
    }

    @Test func emptySidebarOffersAddWidgetPickerAndAddsToThatSide() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        Preferences.shared.update {
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.secondSidebarEnabled = true
            $0.openDocumentsSidebarPosition = .left
            $0.secondarySidebarCollapsed = false
            $0.sidebarWidgets = SidebarWidgetSetting.defaults
        }
        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 1200, height: 700))
        window.layoutIfNeeded()
        let sidebar = try #require(controller.verticalTabsSidebar)
        let secondary = try #require(controller.secondarySidebar)
        secondary.layoutSubtreeIfNeeded()

        #expect(sidebar.emptyStateIsVisibleForTesting, "the primary sidebar has no documents or widgets yet")
        #expect(secondary.emptyStateIsVisibleForTesting)
        let button = secondary.addWidgetButtonForTesting
        window.layoutIfNeeded()
        secondary.layoutSubtreeIfNeeded()
        let buttonFrame = button.convert(button.bounds, to: secondary)
        #expect(abs(buttonFrame.midX - secondary.bounds.midX) < 2, "the add button is horizontally centered")
        #expect(buttonFrame.midY > 0 && buttonFrame.midY < secondary.bounds.height)
        #expect(button.title == L10n.tr("Add Widget"))
        #expect(button.accessibilityLabel() == L10n.tr("Add Widget"))
        #expect(button.target != nil && button.action != nil)
        #expect(abs(secondary.preferredWidth - 220) < 1)

        // The picker uses the secondary sidebar's registry and adds Outline to
        // the right (secondary) side, then the empty state disappears.
        let picker = secondary.widgetHost.makeWidgetPickerView()
        picker.selectRowForTesting(1)
        #expect(secondary.widgetHost.hasActiveWidgets)
        #expect(secondary.widgetHost.cardTitlesForTesting == [L10n.tr("Outline")])
        #expect(!secondary.emptyStateIsVisibleForTesting)
        let saved = try #require(
            Preferences.shared.values.sidebarWidgets.first { $0.id == SidebarWidgetSetting.outlineID }
        )
        #expect(saved.enabled)
        #expect(saved.position == .right)

        // A collapsed secondary sidebar and a populated primary sidebar hide
        // their empty states; collapsing a widget keeps its section header.
        Preferences.shared.update { $0.secondarySidebarCollapsed = true }
        controller.applyVerticalTabsPreference()
        window.layoutIfNeeded()
        #expect(!secondary.emptyStateIsVisibleForTesting)

        let tokens = [NSObject()]
        sidebar.update(items: [
            OpenDocumentsModel.Item(
                id: ObjectIdentifier(tokens[0]), title: "Doc.md", subtitle: "project",
                url: URL(fileURLWithPath: "/tmp/doc.md"), isActive: true
            ),
        ])
        #expect(!sidebar.emptyStateIsVisibleForTesting)
    }

    @Test func sectionHeadersCollapseBodiesAndExposeWidgetActions() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        let registry = SidebarWidgetRegistry(definitions: [
            stubDefinition("a", title: "Alpha widget"),
            stubDefinition("b", title: "Beta widget"),
        ])
        let settings = [
            SidebarWidgetSetting(id: "a", enabled: true, position: .left),
            SidebarWidgetSetting(id: "b", enabled: true, position: .left),
        ]
        Preferences.shared.update { $0.sidebarWidgets = settings }
        let host = SidebarWidgetHostView(styleSheet: styles().light)
        host.configure(settings: settings, side: .left, registry: registry)
        host.frame = NSRect(x: 0, y: 0, width: 240, height: host.fittingSize.height)
        host.layoutSubtreeIfNeeded()

        #expect(host.cardOverflowMenuTitlesForTesting("a") == [
            L10n.tr("Add Widget…"),
            L10n.tr("Move %@ up", "Alpha widget"),
            L10n.tr("Move %@ down", "Alpha widget"),
            L10n.tr("Remove from Sidebar"),
        ])
        #expect(host.cardOverflowMenuEnabledStatesForTesting("a") == [true, false, true, true])
        #expect(host.cardHeaderIsVisibleForTesting("a") == true)
        #expect(host.cardWidgetViewIsHiddenForTesting("a") == false)

        let card = try #require(host.cardForTesting("a"))
        host.layoutSubtreeIfNeeded()
        let expandedHeight = card.frame.height
        host.toggleCardSectionForTesting("a")
        host.frame.size.height = host.fittingSize.height
        host.layoutSubtreeIfNeeded()
        #expect(host.cardIsCollapsedForTesting("a") == true)
        #expect(host.cardHeaderIsVisibleForTesting("a") == true)
        #expect(host.cardWidgetViewIsHiddenForTesting("a") == true)
        #expect(card.frame.height < expandedHeight, "collapsing hides the body but keeps the section header")
        host.toggleCardSectionForTesting("a")
        host.frame.size.height = host.fittingSize.height
        host.layoutSubtreeIfNeeded()
        #expect(host.cardIsCollapsedForTesting("a") == false)
        #expect(host.cardWidgetViewIsHiddenForTesting("a") == false)
        #expect(abs(card.frame.height - expandedHeight) < 1)

        host.performCardActionForTesting("a", .moveDown)
        #expect(host.widgetIDsForTesting == ["b", "a"])
        host.performCardActionForTesting("a", .remove)
        #expect(host.widgetIDsForTesting == ["b"])
        let saved = try #require(
            Preferences.shared.values.sidebarWidgets.first { $0.id == "a" }
        )
        #expect(!saved.enabled)
        #expect(host.widgetIDsForTesting == ["b"])
    }
}
