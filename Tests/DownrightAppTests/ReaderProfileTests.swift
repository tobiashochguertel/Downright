import AppKit
import Foundation
import Testing
import MarkdownRender
@testable import DownrightApp

@Suite(.serialized)
@MainActor
struct ReaderProfileTests {
    @Test
    func builtInsCoverTheReaderJobs() {
        #expect(ReaderProfile.builtIns.map(\.name) == ["Documentation", "Long-form", "Academic", "Specification", "GitHub", "Presentation"])
        #expect(ReaderProfile.builtIns.allSatisfy { $0.isBuiltIn })
    }

    @Test
    func profileClampsReadingMeasure() {
        #expect(ReaderProfile(id: "x", name: "x", measureCharacters: 10).measureCharacters == 60)
        #expect(ReaderProfile(id: "x", name: "x", measureCharacters: 100).measureCharacters == 100)
        #expect(ReaderProfile(id: "x", name: "x", measureCharacters: 120).measureCharacters == 120)
    }

    @Test
    func customProfilesRoundTripThroughInjectedStore() {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("reader-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = JSONReaderProfileStore(url: url)
        let profile = ReaderProfile.custom(name: "My setup")
        store.saveCustomProfiles([profile, ReaderProfile.builtIns[0]])
        #expect(store.loadCustomProfiles() == [profile])
    }

    @Test
    func pickerListsBuiltInsAndSendsLivePreview() {
        let store = InMemoryReaderProfileStore()
        let picker = ReaderProfilePickerView(store: store, styleSheet: .current)
        let delegate = ReaderProfileDelegateSpy()
        picker.delegate = delegate

        picker.selectProfile(id: ReaderProfileID.presentation.rawValue)

        #expect(picker.profiles.count == 6)
        #expect(picker.selectedProfile.name == "Presentation")
        #expect(delegate.previewed.last?.id == ReaderProfileID.presentation.rawValue)
    }

    @Test func pickerSupportsTheFullReadingMeasure() throws {
        let store = InMemoryReaderProfileStore()
        let profile = ReaderProfile(id: "wide", name: "Wide", measureCharacters: 83)
        store.saveCustomProfiles([profile])
        let picker = ReaderProfilePickerView(store: store)
        picker.selectProfile(id: profile.id)
        let popup = try #require(allSubviews(of: picker).compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityLabel() == "Measure width" })
        #expect(popup.titleOfSelectedItem == "83 characters")
        #expect(popup.itemTitles.contains("60 characters"))
        // The picker shows the same labels as Settings, including the "wide"
        // marker past 90 characters, so the title is asked for, not guessed.
        let wideTitle = TypographyConfig.measureTitle(110)
        #expect(popup.itemTitles.contains(wideTitle))
        popup.selectItem(withTitle: wideTitle)
        popup.sendAction(popup.action, to: popup.target)
        #expect(picker.selectedProfile.measureCharacters == 110)
        popup.selectItem(withTitle: "Full width")
        popup.sendAction(popup.action, to: popup.target)
        #expect(picker.selectedProfile.measureCharacters == TypographyConfig.fullWidthMeasure)
        picker.saveCustomProfileForTesting(name: "Widest")
        #expect(store.profiles.last?.measureCharacters == TypographyConfig.fullWidthMeasure)
    }

    @Test
    func savingCustomProfileUsesInjectedStore() {
        let store = InMemoryReaderProfileStore()
        let picker = ReaderProfilePickerView(store: store, styleSheet: .current)
        picker.saveCustomProfileForTesting(name: "Team")

        #expect(store.profiles.count == 1)
        #expect(store.profiles[0].name == "Team")
        #expect(!store.profiles[0].isBuiltIn)
    }

    // MARK: - The chosen profile is presentation, not a transient preview

    @Test
    func profileMeasureSurvivesAPreferenceChange() {
        let controller = DocumentWindowController()
        defer { controller.close() }

        let wide = ReaderProfile(id: "wide", name: "Wide", measureCharacters: 120)
        controller.applyReaderProfile(wide)
        #expect(controller.activeStyleSheet.theme.typography.measureCharacters == 120)

        NotificationCenter.default.post(name: Preferences.didChange, object: nil)

        #expect(controller.activeStyleSheet.theme.typography.measureCharacters == 120,
                "a preference notification rebuilds the sheet; it must not drop the profile")
        #expect(controller.readerProfile.measureCharacters == 120)
    }

    @Test
    func profileMeasureSurvivesAThemeSwitch() throws {
        let controller = DocumentWindowController()
        defer { controller.close() }
        let originalTheme = ThemeStore.shared.current.name
        defer { ThemeStore.shared.select(named: originalTheme) }

        let wide = ReaderProfile(id: "wide", name: "Wide", measureCharacters: 120)
        controller.applyReaderProfile(wide)
        #expect(controller.activeStyleSheet.theme.typography.measureCharacters == 120)

        let otherTheme = try #require(
            ThemeStore.shared.themes.map(\.name).first { $0 != originalTheme }
        )
        ThemeStore.shared.select(named: otherTheme)

        #expect(controller.activeStyleSheet.theme.typography.measureCharacters == 120,
                "switching the theme must keep the reader's measure")
        #expect(controller.primaryContainer.textView.styleSheet.theme.typography.measureCharacters == 120)
    }

    @Test
    func fullWidthSurvivesAPreferenceChange() {
        let controller = DocumentWindowController()
        defer { controller.close() }

        let full = ReaderProfile(
            id: "full", name: "Full",
            measureCharacters: TypographyConfig.fullWidthMeasure
        )
        controller.applyReaderProfile(full)

        NotificationCenter.default.post(name: Preferences.didChange, object: nil)

        #expect(controller.activeStyleSheet.theme.typography.measureCharacters
                == TypographyConfig.fullWidthMeasure)
    }

    @Test
    func openingThePickerDoesNotChangeThePresentation() {
        let controller = DocumentWindowController()
        defer { controller.close() }
        let before = controller.activeStyleSheet.theme.typography.measureCharacters

        controller.showReaderProfiles()

        #expect(controller.activeStyleSheet.theme.typography.measureCharacters == before,
                "opening Reader Profiles is a look, not a change")
    }

    @Test
    func primeSelectionDoesNotPreview() {
        let store = InMemoryReaderProfileStore()
        let picker = ReaderProfilePickerView(store: store, styleSheet: .current)
        let delegate = ReaderProfileDelegateSpy()
        picker.delegate = delegate

        picker.primeSelection(id: ReaderProfileID.presentation.rawValue)

        #expect(picker.selectedProfile.name == "Presentation")
        #expect(delegate.previewed.isEmpty)
    }

    // MARK: - Floating panel measurement

    @Test
    func pickerDeclaresItsHeightWithoutAWindow() {
        let picker = ReaderProfilePickerView(store: InMemoryReaderProfileStore(), styleSheet: .current)

        // Four setting rows plus the name, actions and dismiss rows. The exact
        // number depends on the host's control metrics; the point is that it is
        // a real height, not the zero `fittingSize` returned off-window.
        #expect(picker.fittedContentHeight > 300)
        #expect(picker.minimumFloatingContentHeight == picker.fittedContentHeight)
    }

    @Test
    func presentingThePickerAsksForItsDeclaredHeight() {
        let picker = ReaderProfilePickerView(store: InMemoryReaderProfileStore(), styleSheet: .current)
        let host = InspectorHostView()
        host.styleSheet = .current
        host.setContent(picker, section: .readerProfiles, title: "Reader Profiles")

        #expect(host.floatingFittingHeight >= picker.fittedContentHeight,
                "the inspector must ask for at least the form's own height")
        #expect(picker.fittedContentHeight >= picker.fittingSize.height - 0.5,
                "the declared height must never undercut the laid-out constraints")
    }

    // MARK: - Inspector presentation state

    @Test
    func tasksAloneStillShowsTheInspectorTabs() {
        let host = InspectorHostView()
        host.setContent(NSView(), section: .tasks)

        #expect(host.switcherIsVisibleForTesting,
                "a Tasks-only inspector keeps its tab strip; unvisited tabs are disabled")
        host.removeContent(section: .tasks)
        #expect(!host.switcherIsVisibleForTesting)
    }

    @Test
    func searchOnlyHostKeepsTheSlimHeader() {
        let host = InspectorHostView()
        host.setContent(NSView(), section: .search)

        #expect(!host.switcherIsVisibleForTesting)
    }

    @Test
    func readerProfilesReopensOnTheFirstClickAfterClose() {
        let controller = DocumentWindowController()
        defer { controller.close() }
        controller.showReaderProfiles()
        let surface = controller.floatingSurface
        #expect(surface != nil)
        controller.closeInspector()
        surface?.settleForTesting()
        #expect(controller.floatingSurface == nil)

        controller.showReaderProfiles()

        #expect(controller.floatingSurface != nil,
                "the first invocation after a close must open, not just clear stale state")
        #expect(controller.inspectorHost?.selectedSection == .readerProfiles)
    }

    @Test
    func readerProfilesSwitchesBackFromTasksInsteadOfClosing() {
        let controller = DocumentWindowController()
        defer { controller.close() }
        controller.toggleTaskPanel()
        #expect(controller.inspectorHost?.selectedSection == .tasks)

        controller.showReaderProfiles()

        #expect(controller.floatingSurface != nil)
        #expect(controller.inspectorHost?.selectedSection == .readerProfiles)
    }

    @Test
    func readerProfilesTogglesOffWhenAlreadyShowing() {
        let controller = DocumentWindowController()
        defer { controller.close() }
        controller.showReaderProfiles()
        let surface = controller.floatingSurface
        #expect(surface != nil)

        controller.showReaderProfiles()
        surface?.settleForTesting()

        #expect(controller.floatingSurface == nil)
    }
    @Test
    func readerProfilesHasItsOwnInspectorSection() {
        #expect(InspectorSection.readerProfiles.title == "Reader Profiles")
        #expect(InspectorSection.readerProfiles.tabTitle == "Profiles",
                "the tab strip stays short; the panel keeps the full name")
    }

    @Test
    func shortWindowScrollsThePickerInsteadOfCompressingIt() throws {
        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 1020, height: 360))
        window.layoutIfNeeded()

        controller.showReaderProfiles()
        let surface = try #require(controller.floatingSurface)
        surface.settleForTesting()
        let host = try #require(controller.inspectorHost)
        let picker = try #require(host.content(for: .readerProfiles) as? ReaderProfilePickerView)
        let facts = "surface=\(surface.bounds.height) form=\(picker.formHeightForTesting) visible=\(picker.visibleFormHeightForTesting) fit=\(picker.fittedContentHeight)"

        #expect(host.selectedSection == .readerProfiles)
        #expect(picker.fittedContentHeight > 300, "\(facts)")
        #expect(picker.formHeightForTesting >= picker.fittedContentHeight - 1,
                "the form must keep its full height; \(facts)")
        #expect(picker.formHeightForTesting > picker.visibleFormHeightForTesting,
                "a short window must scroll the form, not compress its rows; \(facts)")
    }

    @Test
    func everyInspectorTabIsAvailableBeforeItHasBeenVisited() throws {
        let controller = DocumentWindowController()
        defer { controller.close() }
        controller.toggleTaskPanel()
        let host = try #require(controller.inspectorHost)

        #expect(host.switcherEnabledStatesForTesting.allSatisfy { $0 },
                "opening Tasks must not leave History, Profiles or Document disabled")
    }

    @Test
    func choosingAnUnvisitedTabMaterializesItsPanel() throws {
        let controller = DocumentWindowController()
        defer { controller.close() }
        controller.toggleTaskPanel()
        let host = try #require(controller.inspectorHost)

        host.select(.readerProfiles)
        #expect(host.selectedSection == .readerProfiles)
        #expect(host.content(for: .readerProfiles) is ReaderProfilePickerView)

        host.select(.history)
        #expect(host.selectedSection == .history)
        #expect(host.content(for: .history) is HistoryInspectorView)

        host.select(.context)
        #expect(host.selectedSection == .context)
        #expect(host.content(for: .context) is DocumentLensView)
    }

    @Test
    func switchingTabsGivesTheSelectedSectionAUsableHeight() throws {
        let controller = DocumentWindowController()
        defer { controller.close() }
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 1020, height: 700))
        window.layoutIfNeeded()

        controller.toggleTaskPanel()
        let surface = try #require(controller.floatingSurface)
        surface.settleForTesting()
        let host = try #require(controller.inspectorHost)

        host.select(.context)
        surface.settleForTesting()
        let facts = "cap=\(controller.floatingHeightCapForTesting() ?? -1) min=\(host.floatingMinimumHeight) fit=\(host.floatingFittingHeight)"
        #expect(host.selectedSection == .context)
        #expect(host.floatingFittingHeight >= 400, "the Document outline needs room; \(facts)")
        #expect(host.floatingMinimumHeight >= 300, "the Document pane needs a usable minimum; \(facts)")
        #expect((controller.floatingHeightCapForTesting() ?? 0) >= 400,
                "the height cap must let the outline use the taller pane; \(facts)")

        host.select(.readerProfiles)
        #expect(host.floatingFittingHeight >= 300)
        #expect(host.floatingMinimumHeight >= 300)
    }

}

@MainActor
private final class ReaderProfileDelegateSpy: ReaderProfilePickerDelegate {
    var previewed: [ReaderProfile] = []
    func readerProfilePicker(_ picker: ReaderProfilePickerView, didPreview profile: ReaderProfile) {
        previewed.append(profile)
    }
    func readerProfilePicker(_ picker: ReaderProfilePickerView, didSelect profile: ReaderProfile) { }
}

private func allSubviews(of view: NSView) -> [NSView] {
    view.subviews + view.subviews.flatMap(allSubviews)
}
