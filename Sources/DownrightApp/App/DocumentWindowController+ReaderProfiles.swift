import AppKit
import MarkdownRender
import ObjectiveC

private final class ReaderProfileControllerState: NSObject {
    var profile = ReaderProfile.builtIns[0]
    /// True once the reader has chosen a profile in this window. Until then the
    /// app's Typography settings own the measure; after it, the profile is the
    /// presentation and every style-sheet rebuild must carry it.
    var isApplied = false
    /// The open picker, so the command can close the one it opened.  The
    /// picker's delegate reference back to the controller is weak.
    var picker: ReaderProfilePickerView?
    var store: ReaderProfileStore = JSONReaderProfileStore(
        url: AppPaths.supportDirectory.appendingPathComponent("reader-profiles.json")
    )
}

private var readerProfileStateKey: UInt8 = 0

@MainActor
extension DocumentWindowController: ReaderProfilePickerDelegate {
    private var readerProfileState: ReaderProfileControllerState {
        if let state = objc_getAssociatedObject(self, &readerProfileStateKey) as? ReaderProfileControllerState {
            return state
        }
        let state = ReaderProfileControllerState()
        objc_setAssociatedObject(self, &readerProfileStateKey, state, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return state
    }

    /// The active profile is presentation state. It is not written into the
    /// markdown document and does not select or modify a color theme.
    var readerProfile: ReaderProfile { readerProfileState.profile }

    /// The one place a style sheet is composed for this window.
    ///
    /// Theme, appearance and preference changes all rebuild the sheet from the
    /// theme; an active Reader Profile is an overlay on that base, not a
    /// transient preview. Without this the measure and type scale vanished on
    /// the next theme switch until the picker reapplied them.
    func makeStyleSheet(theme: Theme, appearance: NSAppearance) -> StyleSheet {
        let state = readerProfileState
        guard state.isApplied else {
            return Self.baseStyleSheet(theme: theme, appearance: appearance)
        }
        var configured = theme
        configured.typography = Preferences.shared.effectiveTypography
        configured.typography.bodySize *= state.profile.typographyScale.value
        configured.typography.measureCharacters = state.profile.measureCharacters
        return StyleSheet(
            theme: configured,
            appearance: appearance,
            reduceMotionOverride: state.profile.motionPreference == .reduced ? true : nil,
            inlineCodeBorders: Preferences.shared.values.inlineCodeBorders,
            inlineCodeBackgroundEnabled: Preferences.shared.values.inlineCodeBackgroundEnabled,
            inlineCodeBackgroundOverride: Preferences.shared.values.inlineCodeBackgroundColor
                .flatMap { NSColor(hexString: $0) }
        )
    }

    /// The command toggles, like every other panel command.  Building a fresh
    /// picker on each invocation replaced the panel instead of closing it, so
    /// the command had no off state.
    /// The inspector's tab provider. Tasks and History are created by their
    /// own commands; Reader Profiles and the default Document panel are here.
    func inspectorContent(for section: InspectorSection) -> NSView? {
        switch section {
        case .tasks: return ensureTaskPanel()
        case .history: return ensureHistoryInspector()
        case .readerProfiles: return ensureReaderProfilePicker()
        case .context: return ensureDocumentLensPanel()
        case .search: return nil
        }
    }

    /// The picker, created once per window and reused by both the command and
    /// the Profiles tab.
    @discardableResult
    func ensureReaderProfilePicker() -> ReaderProfilePickerView {
        if let picker = readerProfileState.picker { return picker }
        let picker = ReaderProfilePickerView(store: readerProfileState.store, styleSheet: activeStyleSheet)
        picker.delegate = self
        readerProfileState.picker = picker
        picker.primeSelection(id: readerProfile.id)
        return picker
    }

    func showReaderProfiles() {
        // The cached picker is only a live panel while a surface is up and the
        // host still owns it. The close button dismisses the surface without
        // clearing this reference, so trusting it turned the next menu click
        // into a no-op cleanup and only the one after that opened the panel.
        if let picker = readerProfileState.picker, floatingSurface != nil,
           inspectorHost?.content(for: .readerProfiles) === picker {
            if inspectorHost?.selectedSection == .readerProfiles {
                dismissTrailing(picker, section: .readerProfiles)
                readerProfileState.picker = nil
            } else {
                // The command opened the inspector on another tab; show the
                // picker instead of tearing the whole surface down.
                showInInspector(picker, section: .readerProfiles, title: Command.readerProfiles.panelTitle)
            }
            return
        }
        installTrailing(ensureReaderProfilePicker(), section: .readerProfiles)
    }

    func applyReaderProfile(_ profile: ReaderProfile) {
        let state = readerProfileState
        state.profile = profile
        state.isApplied = true

        // Always compose from the theme itself. `activeStyleSheet` already
        // carries the profile's scaled type, so deriving a "base" from it made
        // repeated previews compound the scale.
        activeStyleSheet = makeStyleSheet(
            theme: ThemeStore.shared.current,
            appearance: window?.effectiveAppearance ?? NSApp.effectiveAppearance
        )
        applyStyleSheet()

        window?.toolbar?.displayMode = .iconOnly
        window?.toolbar?.sizeMode = profile.chromeDensity == .compact
            ? .small : .regular
        breadcrumbView.isHidden = profile.chromeDensity == .compact
    }

    func readerProfilePicker(_ picker: ReaderProfilePickerView, didPreview profile: ReaderProfile) {
        applyReaderProfile(profile)
    }

    func readerProfilePicker(_ picker: ReaderProfilePickerView, didSelect profile: ReaderProfile) {
        applyReaderProfile(profile)
    }
}
