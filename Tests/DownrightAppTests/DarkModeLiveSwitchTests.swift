import AppKit
import Foundation
import MarkdownRender
import NativeUITestSupport
import Testing

@testable import DownrightApp

@Suite("Dark mode live switch", .serialized)
@MainActor
struct DarkModeLiveSwitchTests {
    private func sheet(_ themeName: String, _ appearance: NSAppearance.Name) throws -> StyleSheet {
        let theme = try #require(ThemeStore.shared.themes.first { $0.name == themeName })
        let resolved = try #require(NSAppearance(named: appearance))
        return StyleSheet(theme: theme, appearance: resolved, reduceMotionOverride: true)
    }

    private func contrast(_ color: NSColor, over background: NSColor) -> CGFloat {
        ToolbarPresentationPalette.contrast(color, over: background)
    }

    private func taskTextColor(in panel: TaskPanelView) -> NSColor? {
        for row in 0..<panel.rowCountForTesting {
            if let color = panel.taskTextColorForTesting(row: row) { return color }
        }
        return nil
    }

    @Test func presentationControlUpdatesSegmentTitleColoursOnLiveThemeSwitch() throws {
        let light = try sheet("Paper Light", .aqua)
        let dark = try sheet("Warm Dark", .darkAqua)
        let control = ToolbarPresentationControl(onChange: { _ in }, performHapticFeedback: {})
        control.styleSheet = light
        let lightColor = try #require(control.modeTitleColorForTesting(segment: 0))

        control.styleSheet = dark
        let darkColor = try #require(control.modeTitleColorForTesting(segment: 0))
        #expect(darkColor != lightColor)
        #expect(control.segmentTitles == ["Document", "Source"])
        let pill = ChromeGlass.opaqueFallbackColor(dark, tint: .control)
        #expect(contrast(darkColor, over: pill) >= 4.5)
        let unselected = try #require(control.modeTitleColorForTesting(segment: 1))
        #expect(unselected != darkColor)
        #expect(contrast(unselected, over: pill) >= 3.0)
    }

    @Test func inspectorSegmentLabelsMeetContrastFloorsAndSwapOnLiveSwitch() throws {
        let light = try sheet("Paper Light", .aqua)
        let dark = try sheet("Warm Dark", .darkAqua)
        for sheet in [light, dark] {
            let wash = FloatingPanelSurface.panelWashColor(sheet)
            for selected in [true, false] {
                for hovered in [true, false] {
                    for disabled in [true, false] {
                        let color = PanelSegmentedControl.labelColor(
                            styleSheet: sheet,
                            selected: selected,
                            hovered: hovered,
                            disabled: disabled
                        )
                        let floor: CGFloat = disabled ? 3.0 : 4.5
                        #expect(
                            contrast(color, over: wash) >= floor,
                            "\(sheet.theme.name) selected=\(selected) hovered=\(hovered) disabled=\(disabled): \(contrast(color, over: wash))"
                        )
                    }
                }
            }
        }
        let control = PanelSegmentedControl(items: ["Tasks", "History", "Profiles", "Document"], styleSheet: light)
        let lightColors = control.segmentTextColorsForTesting
        control.styleSheet = dark
        let darkColors = control.segmentTextColorsForTesting
        #expect(darkColors.count == 4)
        #expect(darkColors != lightColors)
        let expected = PanelSegmentedControl.labelColor(
            styleSheet: dark, selected: true, hovered: false, disabled: false
        ).cgColor
        #expect(CFEqual(darkColors[0], expected))
    }

    @Test func liveSwitchUpdatesExistingSidebarInspectorAndDocumentSurfaces() throws {
        let previousPreferences = Preferences.shared.values
        let previousTheme = ThemeStore.shared.current.name
        let previousProvider = OpenDocumentsModel.openDocuments
        defer {
            OpenDocumentsModel.openDocuments = previousProvider
            OpenDocumentsModel.shared.refresh()
            Preferences.shared.update { $0 = previousPreferences }
            ThemeStore.shared.select(named: previousTheme)
        }
        Preferences.shared.update {
            $0.themeName = "Paper Light"
            $0.darkThemeName = "Warm Dark"
            $0.appearanceMode = .light
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 230
            $0.secondSidebarEnabled = false
            $0.groupVerticalTabsByProject = false
            $0.sidebarWidgets = [
                SidebarWidgetSetting(
                    id: SidebarWidgetSetting.outlineID, enabled: true, position: .left
                ),
            ]
        }
        let app = AppDelegate()
        app.applySelectedTheme()

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dark-mode-live-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("doc.md")
        try "# Title\n\n## Section One\n\n- [ ] Task one\n- [ ] Task two\n\nBody prose.\n".write(
            to: file, atomically: true, encoding: .utf8
        )
        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(file, mode: .read)
        OpenDocumentsModel.openDocuments = { [controller] }
        OpenDocumentsModel.shared.refresh()
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 1100, height: 760))
        window.layoutIfNeeded()

        controller.toggleTaskPanel()
        window.layoutIfNeeded()
        let taskPanel = try #require(controller.taskPanel)
        let surface = try #require(controller.floatingSurface)
        let host = try #require(controller.inspectorHost)
        let sidebar = try #require(controller.verticalTabsSidebar)
        let whiteboard = try sheet("Paper Light", .aqua)
        #expect(controller.activeStyleSheet.theme.name == "Paper Light")
        #expect(taskPanel.styleSheet == controller.activeStyleSheet)
        let lightTaskColor = try #require(taskTextColor(in: taskPanel))
        #expect(contrast(lightTaskColor, over: FloatingPanelSurface.panelWashColor(whiteboard)) >= 4.5)

        controller.showHistoryInspector()
        window.layoutIfNeeded()
        let history = try #require(controller.historyInspector)
        let profiles = controller.ensureReaderProfilePicker()
        controller.showInInspector(profiles, section: .readerProfiles)
        let lens = controller.ensureDocumentLensPanel()
        controller.showInInspector(lens, section: .context)
        controller.showInInspector(taskPanel, section: .tasks)
        window.layoutIfNeeded()

        let beforeDocumentFrame = controller.documentArea.frame
        let beforeSidebarFrame = sidebar.frame
        let beforeSurfaceFrame = surface.frame
        let beforeTaskFrame = taskPanel.convert(taskPanel.bounds, to: nil)

        let darkItem = try #require(controller.makeAppearanceMenu().items.first {
            $0.representedObject as? String == AppearanceMode.dark.rawValue
        })
        controller.selectAppearanceMode(darkItem)
        app.applySelectedTheme()
        window.layoutIfNeeded()
        let dark = controller.activeStyleSheet
        let darkSheet = try sheet("Warm Dark", .darkAqua)
        #expect(dark.appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        #expect(dark.theme.name == "Warm Dark")

        // Toolbar segment labels now carry the dark theme tokens.
        let control = try #require(controller.toolbarPresentationControl)
        for segment in 0...1 {
            let color = try #require(control.modeTitleColorForTesting(segment: segment))
            #expect(contrast(color, over: ChromeGlass.opaqueFallbackColor(dark, tint: .control)) >= (segment == 0 ? 4.5 : 3.0))
        }
        let staleLightColor = ToolbarPresentationPalette.titleColor(
            sheet: whiteboard, windowActive: false, selected: true,
            increaseContrast: whiteboard.increaseContrast
        )
        #expect(control.modeTitleColorForTesting(segment: 0) != staleLightColor)

        // Every installed inspector panel follows the host's new sheet.
        #expect(host.styleSheet == dark)
        #expect(host.installedStyleSheetForTesting(.tasks) == dark)
        #expect(host.installedStyleSheetForTesting(.history) == dark)
        #expect(host.installedStyleSheetForTesting(.readerProfiles) == dark)
        #expect(host.installedStyleSheetForTesting(.context) == dark)
        #expect(taskPanel.styleSheet == dark)
        #expect(history.styleSheet == dark)
        #expect(profiles.styleSheet == dark)
        #expect(lens.styleSheet == dark)
        #expect(host.titleColorForTesting == dark.textSecondary)
        for raw in host.sectionControlForTesting.segmentTextColorsForTesting {
            if let color = NSColor(cgColor: raw) {
                #expect(contrast(color, over: FloatingPanelSurface.panelWashColor(dark)) >= 3.0)
            }
        }
        #expect(contrast(dark.railTick, over: dark.background) >= 3.0)
        #expect(contrast(dark.textSecondary, over: dark.surface) >= 3.0)
        let darkTaskColor = try #require(taskTextColor(in: taskPanel))
        #expect(darkTaskColor == dark.text)
        #expect(contrast(darkTaskColor, over: FloatingPanelSurface.panelWashColor(dark)) >= 4.5)

        // The floating panel's window appearance and near-opaque wash update live.
        #expect(surface.styleSheet == dark)
        #expect(surface.childWindowAppearanceForTesting?.name != NSAppearance.Name.aqua)
        #expect(surface.dimmingAlphaForTesting ?? 0 >= FloatingPanelSurface.panelWashAlpha(dark) - 0.001)
        #expect(FloatingPanelSurface.panelWashAlpha(dark) >= 0.985)
        let dimming = try #require(surface.dimmingColorForTesting)
        if let dimmingColor = NSColor(cgColor: dimming)?.usingColorSpace(.sRGB),
           let surfaceColor = dark.surface.usingColorSpace(.sRGB) {
            #expect(abs(dimmingColor.redComponent - surfaceColor.redComponent) < 0.01)
            #expect(abs(dimmingColor.greenComponent - surfaceColor.greenComponent) < 0.01)
            #expect(abs(dimmingColor.blueComponent - surfaceColor.blueComponent) < 0.01)
        } else {
            Issue.record("Could not resolve floating panel wash colour")
        }

        // Sidebar, widgets, document and gutter all switch together.
        #expect(sidebar.styleSheet == dark)
        #expect(sidebar.widgetHost.styleSheet == dark)
        #expect(controller.primaryContainer.styleSheet == dark)
        #expect(controller.primaryContainer.textView.backgroundColor == dark.background)
        #expect(controller.densityGutterView.styleSheet == dark)
        #expect(controller.breadcrumbView.styleSheet == dark)
        #expect(controller.toolbarGlassBand?.styleSheet == dark)
        if let gutterTicks = controller.densityGutterView.styleSheet.railTick.usingColorSpace(.sRGB),
           let darkRail = darkSheet.railTick.usingColorSpace(.sRGB) {
            #expect(abs(gutterTicks.redComponent - darkRail.redComponent) < 0.01)
        }

        // Geometry stays fixed across the appearance change.
        #expect(abs(controller.documentArea.frame.minX - beforeDocumentFrame.minX) < 1)
        #expect(abs(controller.documentArea.frame.width - beforeDocumentFrame.width) < 1)
        #expect(abs(sidebar.frame.width - beforeSidebarFrame.width) < 1)
        #expect(abs(surface.frame.width - beforeSurfaceFrame.width) < 1)
        #expect(abs(surface.frame.height - beforeSurfaceFrame.height) < 1)
        let afterTaskFrame = taskPanel.convert(taskPanel.bounds, to: nil)
        #expect(abs(afterTaskFrame.midY - beforeTaskFrame.midY) < 1)
        #expect(abs(afterTaskFrame.height - beforeTaskFrame.height) < 1)

        // Switching back restores the light tokens and leaves geometry alone.
        let lightItem = try #require(controller.makeAppearanceMenu().items.first {
            $0.representedObject as? String == AppearanceMode.light.rawValue
        })
        controller.selectAppearanceMode(lightItem)
        app.applySelectedTheme()
        window.layoutIfNeeded()
        #expect(controller.activeStyleSheet.appearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua)
        #expect(taskPanel.styleSheet == controller.activeStyleSheet)
        #expect(try taskTextColor(in: taskPanel) == controller.activeStyleSheet.text)
        #expect(host.installedStyleSheetForTesting(.tasks) == controller.activeStyleSheet)
        #expect(host.installedStyleSheetForTesting(.history) == controller.activeStyleSheet)
        #expect(host.installedStyleSheetForTesting(.readerProfiles) == controller.activeStyleSheet)
        #expect(host.installedStyleSheetForTesting(.context) == controller.activeStyleSheet)
        #expect(abs(controller.documentArea.frame.width - beforeDocumentFrame.width) < 1)
        #expect(abs(surface.frame.width - beforeSurfaceFrame.width) < 1)
    }

    @Test func emptyInspectorStateUpdatesItsLabelsOnLiveDarkSwitch() throws {
        let previousPreferences = Preferences.shared.values
        let previousTheme = ThemeStore.shared.current.name
        defer {
            Preferences.shared.update { $0 = previousPreferences }
            ThemeStore.shared.select(named: previousTheme)
        }
        Preferences.shared.update {
            $0.themeName = "Paper Light"
            $0.darkThemeName = "Warm Dark"
            $0.appearanceMode = .light
        }
        let app = AppDelegate()
        app.applySelectedTheme()
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dark-empty-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("empty.md")
        try "# No tasks\n\nBody.\n".write(to: file, atomically: true, encoding: .utf8)
        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(file, mode: .read)
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 900, height: 600))
        window.layoutIfNeeded()
        controller.toggleTaskPanel()
        window.layoutIfNeeded()
        let panel = try #require(controller.taskPanel)
        let light = controller.activeStyleSheet
        #expect(panel.emptyStateTitleColorForTesting == light.text)
        #expect(panel.emptyStateSubtitleColorForTesting == light.textSecondary)

        let darkItem = try #require(controller.makeAppearanceMenu().items.first {
            $0.representedObject as? String == AppearanceMode.dark.rawValue
        })
        controller.selectAppearanceMode(darkItem)
        app.applySelectedTheme()
        window.layoutIfNeeded()
        let dark = controller.activeStyleSheet
        #expect(panel.emptyStateTitleColorForTesting == dark.text)
        #expect(panel.emptyStateSubtitleColorForTesting == dark.textSecondary)
        #expect(contrast(try #require(panel.emptyStateTitleColorForTesting),
                         over: FloatingPanelSurface.panelWashColor(dark)) >= 4.5)
        #expect(contrast(try #require(panel.emptyStateSubtitleColorForTesting),
                         over: FloatingPanelSurface.panelWashColor(dark)) >= 4.5)
    }

    @Test func headerControlSwitchesToDarkInARealWindowAndKeepsContrastAndFrames() async throws {
        let previousPreferences = Preferences.shared.values
        let previousTheme = ThemeStore.shared.current.name
        let previousProvider = OpenDocumentsModel.openDocuments
        defer {
            OpenDocumentsModel.openDocuments = previousProvider
            OpenDocumentsModel.shared.refresh()
            Preferences.shared.update { $0 = previousPreferences }
            ThemeStore.shared.select(named: previousTheme)
        }
        Preferences.shared.update {
            $0.themeName = "Paper Light"
            $0.darkThemeName = "Warm Dark"
            $0.appearanceMode = .light
            $0.tabPlacement = .verticalLeading
            $0.verticalTabsCollapsed = false
            $0.verticalTabsSidebarWidth = 220
            $0.secondSidebarEnabled = false
            $0.sidebarWidgets = [
                SidebarWidgetSetting(
                    id: SidebarWidgetSetting.outlineID, enabled: true, position: .left
                ),
            ]
        }
        let app = AppDelegate()
        app.applySelectedTheme()
        try await UIDriver.withDocument(
            "# Title\n\n## Section\n\n- [ ] Task one\n\nReadable body prose.\n"
        ) { ui in
            OpenDocumentsModel.openDocuments = { [ui.controller] }
            OpenDocumentsModel.shared.refresh()
            ui.layout()
            ui.controller.toggleTaskPanel()
            ui.layout()
            let host = try #require(ui.controller.inspectorHost)
            let panel = try #require(ui.controller.taskPanel)
            let surface = try #require(ui.controller.floatingSurface)
            let beforeSnapshot = try ui.snapshot()
            let beforeDocFrame = ui.controller.documentArea.frame
            let beforeGutterFrame = ui.controller.densityGutterView.convert(
                ui.controller.densityGutterView.bounds, to: nil
            )
            let beforeTaskFrame = panel.convert(panel.bounds, to: nil)

            let button = try #require(ui.controller.toolbarAppearanceButton)
            var presented: NSMenu?
            ui.controller.appearanceMenuPresenter = { menu, _ in presented = menu }
            let rect = button.convert(button.bounds, to: nil)
            try ui.input.click(at: NSPoint(x: rect.midX, y: rect.midY))
            if presented == nil { button.performClick(nil) }
            let menu = try #require(presented)
            let darkItem = try #require(menu.items.first {
                $0.representedObject as? String == AppearanceMode.dark.rawValue
            })
            try ui.input.sendAction(
                try #require(darkItem.action), to: darkItem.target, from: darkItem
            )
            app.applySelectedTheme()
            ui.layout()
            let dark = ui.controller.activeStyleSheet
            #expect(dark.theme.name == "Warm Dark")
            #expect(dark.appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            #expect(button.symbolName == "moon")
            let afterSnapshot = try ui.snapshot()
            #expect(!afterSnapshot.isEmpty)
            #expect(afterSnapshot != beforeSnapshot)

            let control = try #require(ui.controller.toolbarPresentationControl)
            for segment in 0...1 {
                let color = try #require(control.modeTitleColorForTesting(segment: segment))
                #expect(contrast(color, over: ChromeGlass.opaqueFallbackColor(dark, tint: .control)) >= (segment == 0 ? 4.5 : 3.0))
            }
            let taskColor = try #require(self.taskTextColor(in: panel))
            #expect(taskColor == dark.text)
            #expect(contrast(taskColor, over: FloatingPanelSurface.panelWashColor(dark)) >= 4.5)
            #expect(host.styleSheet == dark)
            #expect(host.installedStyleSheetForTesting(.tasks) == dark)
            #expect(surface.childWindowAppearanceForTesting?.name != NSAppearance.Name.aqua)
            #expect(surface.dimmingAlphaForTesting ?? 0 >= 0.985)
            #expect(ui.controller.densityGutterView.styleSheet == dark)
            let proseRange = try ui.range(of: "Readable body prose.")
            let textColor = try #require(
                ui.textView.textStorage?.attribute(
                    .foregroundColor, at: proseRange.location, effectiveRange: nil
                ) as? NSColor
            )
            #expect(contrast(textColor, over: dark.background) >= 4.5)

            #expect(abs(ui.controller.documentArea.frame.minX - beforeDocFrame.minX) < 1)
            #expect(abs(ui.controller.documentArea.frame.width - beforeDocFrame.width) < 1)
            let afterGutterFrame = ui.controller.densityGutterView.convert(
                ui.controller.densityGutterView.bounds, to: nil
            )
            #expect(abs(afterGutterFrame.minX - beforeGutterFrame.minX) < 1)
            #expect(abs(afterGutterFrame.height - beforeGutterFrame.height) < 1)
            let afterTaskFrame = panel.convert(panel.bounds, to: nil)
            #expect(abs(afterTaskFrame.midY - beforeTaskFrame.midY) < 1)
            #expect(abs(afterTaskFrame.height - beforeTaskFrame.height) < 1)
            #expect(ui.window.isKeyWindow == false)
        }
    }
}
