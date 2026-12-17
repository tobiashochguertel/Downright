import AppKit
import MarkdownRender

/// The one place app surfaces compose a `StyleSheet` from the selected theme,
/// the system appearance, and the reader's app-wide preferences.
///
/// `MarkdownRender` owns the palette and token resolution (`Theme`,
/// `ThemePalette`, `StyleSheet`). The app layer owns *which* theme and
/// appearance apply, plus the app-only display choices that sit on top of the
/// palette: effective typography, inline-code borders/background controls and
/// reader-profile motion. Every window, panel, preview and notice resolves its
/// sheet through here so a preference or theme change reaches the same tokens
/// everywhere instead of each view re-deriving them.
@MainActor
enum AppTheme {
    static func styleSheet(
        theme: Theme? = nil,
        appearance: NSAppearance? = nil,
        typography: TypographyConfig? = nil,
        reduceMotionOverride: Bool? = nil
    ) -> StyleSheet {
        var configured = theme ?? ThemeStore.shared.current
        configured.typography = typography ?? Preferences.shared.effectiveTypography
        let resolvedAppearance = appearance ?? NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
        let preferences = Preferences.shared.values
        return StyleSheet(
            theme: configured,
            appearance: resolvedAppearance,
            reduceMotionOverride: reduceMotionOverride,
            inlineCodeBorders: preferences.inlineCodeBorders,
            inlineCodeBackgroundEnabled: preferences.inlineCodeBackgroundEnabled,
            inlineCodeBackgroundOverride: preferences.inlineCodeBackgroundColor
                .flatMap { NSColor(hexString: $0) }
        )
    }
}
