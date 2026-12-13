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
    /// Recent documents, so a second workspace does not start by hunting for a
    /// file. Filled by the caller before the surface is shown.
    var recents: [RecentDocument] = [] {
        didSet { rebuildRecents() }
    }
    var onOpenRecent: ((URL) -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "")
    private let iconView = NSImageView()
    private let openButton = NSButton(title: "", target: nil, action: nil)
    private let browseButton = NSButton(title: "", target: nil, action: nil)
    private let recentsStack = NSStackView()
    private let recentsLabel = NSTextField(labelWithString: "")
    private static let recentLimit = 4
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

        recentsLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        recentsStack.orientation = .vertical
        recentsStack.alignment = .centerX
        recentsStack.spacing = 4
        recentsLabel.isHidden = true

        let column = NSStackView(views: [
            iconView, titleLabel, hintLabel, openButton, browseButton, recentsLabel, recentsStack,
        ])
        column.orientation = .vertical
        column.alignment = .centerX
        column.spacing = 10
        column.setCustomSpacing(18, after: hintLabel)
        column.setCustomSpacing(16, after: browseButton)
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

    private func rebuildRecents() {
        for view in recentsStack.arrangedSubviews { view.removeFromSuperview() }
        let shown = recents.prefix(Self.recentLimit)
        recentsLabel.isHidden = shown.isEmpty
        recentsLabel.stringValue = L10n.tr("Recent documents")
        for recent in shown {
            let button = NSButton(title: recent.displayName, target: self, action: #selector(openRecent(_:)))
            button.bezelStyle = .inline
            button.isBordered = false
            button.font = .systemFont(ofSize: 12)
            button.lineBreakMode = .byTruncatingMiddle
            button.toolTip = recent.path
            button.identifier = NSUserInterfaceItemIdentifier(recent.path)
            recentsStack.addArrangedSubview(button)
        }
        apply()
    }

    @objc private func openRecent(_ sender: NSButton) {
        guard let path = sender.identifier?.rawValue else { return }
        onOpenRecent?(URL(fileURLWithPath: path))
    }

    private func apply() {
        iconView.contentTintColor = styleSheet.textFaint
        titleLabel.textColor = styleSheet.text
        hintLabel.textColor = styleSheet.textSecondary
        openButton.contentTintColor = styleSheet.accent
        browseButton.contentTintColor = styleSheet.textFaint
        recentsLabel.textColor = styleSheet.textFaint
        for button in recentsStack.arrangedSubviews.compactMap({ $0 as? NSButton }) {
            button.contentTintColor = styleSheet.link
        }
    }

    @objc private func openDocument() { onOpen?() }
    @objc private func browse() { onBrowse?() }
}
