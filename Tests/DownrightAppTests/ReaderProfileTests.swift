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
        let popup = try #require(picker.subviews.compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityLabel() == "Measure width" })
        #expect(popup.titleOfSelectedItem == "83 characters")
        #expect(popup.itemTitles.contains("60 characters"))
        #expect(popup.itemTitles.contains("110 characters"))
        popup.selectItem(withTitle: "110 characters")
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
        #expect(controller.inspectorHost?.selectedSection == .context)
    }

    @Test
    func readerProfilesSwitchesBackFromTasksInsteadOfClosing() {
        let controller = DocumentWindowController()
        defer { controller.close() }
        controller.toggleTaskPanel()
        #expect(controller.inspectorHost?.selectedSection == .tasks)

        controller.showReaderProfiles()

        #expect(controller.floatingSurface != nil)
        #expect(controller.inspectorHost?.selectedSection == .context)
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
}

@MainActor
private final class ReaderProfileDelegateSpy: ReaderProfilePickerDelegate {
    var previewed: [ReaderProfile] = []
    func readerProfilePicker(_ picker: ReaderProfilePickerView, didPreview profile: ReaderProfile) {
        previewed.append(profile)
    }
    func readerProfilePicker(_ picker: ReaderProfilePickerView, didSelect profile: ReaderProfile) { }
}
