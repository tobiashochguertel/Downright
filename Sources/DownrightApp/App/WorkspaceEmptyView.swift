import AppKit
import MarkdownRender

/// What an empty workspace shows: the way into a document, and nothing else.
///
/// A window with no document is a legitimate state once New Window exists — it
/// is where a second workspace starts. Leaving it blank reads as a failure, and
/// reusing the start window's recents list would put the whole welcome screen
/// inside a document window. This is the small version: a symbol, one line, and
/// the two ways to open something.
final class WorkspaceEmptyView: NSView {
    var onOpen: (() -> Void)?
    var onBrowse: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "")
    private let iconView = NSImageView()
    private let openButton = NSButton(title: "", target: nil, action: nil)
    private let browseButton = NSButton(title: "", target: nil, action: nil)
    private var styleSheet: StyleSheet = .current

    init(styleSheet: StyleSheet) {
        self.styleSheet = styleSheet
        super.init(frame: .zero)
        build()
    }

    required init?(coder: NSCoder) { nil }

    func update(styleSheet: StyleSheet) {
        self.styleSheet = styleSheet
        apply()
    }

    private func build() {
        iconView.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 34, weight: .light)
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.alignment = .center
        hintLabel.maximumNumberOfLines = 0
        hintLabel.lineBreakMode = .byWordWrapping
        openButton.bezelStyle = .rounded
        openButton.target = self
        openButton.action = #selector(openDocument)
        browseButton.bezelStyle = .inline
        browseButton.isBordered = false
        browseButton.target = self
        browseButton.action = #selector(browse)
        openButton.title = L10n.tr("Open a Document…")
        browseButton.title = L10n.tr("Or drop a file onto this window")
        titleLabel.stringValue = L10n.tr("This window has no document yet")
        hintLabel.stringValue = L10n.tr("Open one and it joins this window. Documents stay in one window per workspace.")

        let column = NSStackView(views: [iconView, titleLabel, hintLabel, openButton, browseButton])
        column.orientation = .vertical
        column.alignment = .centerX
        column.spacing = 10
        column.setCustomSpacing(18, after: hintLabel)
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.centerXAnchor.constraint(equalTo: centerXAnchor),
            column.centerYAnchor.constraint(equalTo: centerYAnchor),
            column.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -80),
            iconView.widthAnchor.constraint(equalToConstant: 44),
            iconView.heightAnchor.constraint(equalToConstant: 44),
        ])
        apply()
    }

    private func apply() {
        iconView.contentTintColor = styleSheet.textFaint
        titleLabel.textColor = styleSheet.text
        hintLabel.textColor = styleSheet.textSecondary
        openButton.contentTintColor = styleSheet.accent
        browseButton.contentTintColor = styleSheet.textFaint
    }

    @objc private func openDocument() { onOpen?() }
    @objc private func browse() { onBrowse?() }
}
