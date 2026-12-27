import AppKit
import drdownright

/// The application's About window. AppKit's standard panel already displays
/// the icon, name, version/build and copyright; the credits text adds the
/// build's Git identity from Info.plist so an installed app can be traced back
/// to the commit it came from.
@MainActor
enum AboutPanel {
    static func show() {
        let info = BuildInfo(infoDictionary: Bundle.main.infoDictionary ?? [:])
        var options: [NSApplication.AboutPanelOptionKey: Any] = [:]
        if let credits = credits(for: info) {
            options[.credits] = credits
        }
        NSApp.orderFrontStandardAboutPanel(options: options)
    }

    /// Centered secondary-label credits line, or nil for builds with no
    /// embedded Git metadata.
    static func credits(for info: BuildInfo) -> NSAttributedString? {
        guard let summary = gitSummary(for: info) else { return nil }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        return NSAttributedString(
            string: L10n.tr("Git: %@", summary),
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph,
            ]
        )
    }

    static func gitSummary(for info: BuildInfo) -> String? {
        info.gitSummary(dirtyLabel: L10n.tr("Modified"))
    }
}
