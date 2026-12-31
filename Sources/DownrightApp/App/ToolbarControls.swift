import AppKit
import MarkdownRender

/// One policy for toolbar motion and emphasis. Keeping these decisions pure
/// prevents individual controls from drifting into different timings or tones.
enum ToolbarChromePolicy {
    enum InteractionState {
        case idle
        case hover
        case pressed
    }

    struct ScrubState: Equatable {
        let indicatorCenterX: CGFloat
        let segment: Int
    }

    // Timing is `Motion`'s to decide, not this file's.  These names stay
    // because the controls read better for them, but they are views onto the
    // one vocabulary rather than a second set of numbers that can drift.
    static let hoverDuration: CFTimeInterval = Motion.hover
    static let pressInDuration: CFTimeInterval = Motion.pressIn
    static let pressOutDuration: CFTimeInterval = Motion.pressOut
    static let selectionDuration: CFTimeInterval = Motion.selection
    static let emphasisDuration: CFTimeInterval = Motion.emphasis
    static let pressedScale: CGFloat = 0.985
    /// The task ring's press dips further than a plate button's: the glyph
    /// itself compresses, so the travel has to read at 22pt — a 1.5% dip
    /// would be invisible on a ring that small.
    static let ringPressedScale: CGFloat = 0.86

    static func timingFunction() -> CAMediaTimingFunction {
        Motion.timing(.snap)
    }

    static func feedbackOpacity(
        for state: InteractionState,
        increaseContrast: Bool
    ) -> Float {
        switch (state, increaseContrast) {
        case (.idle, _): 0
        case (.hover, false): 0.075
        case (.hover, true): 0.11
        case (.pressed, false): 0.14
        case (.pressed, true): 0.19
        }
    }

    static func indicatorOpacity(isWindowActive: Bool, increaseContrast: Bool) -> Float {
        switch (isWindowActive, increaseContrast) {
        case (true, false): 0.82
        case (true, true): 1
        case (false, false): 0.38
        case (false, true): 0.56
        }
    }

    /// The same state for a gesture that reports how far across the rail it
    /// has travelled rather than where a pointer sits — the two-finger swipe
    /// happens over the document and has no pointer in the control to read.
    static func scrubState(
        position: CGFloat,
        leftCenterX: CGFloat,
        rightCenterX: CGFloat
    ) -> ScrubState {
        let travelled = min(max(position, 0), 1)
        return scrubState(
            pointerX: leftCenterX + (rightCenterX - leftCenterX) * travelled,
            leftCenterX: leftCenterX,
            rightCenterX: rightCenterX
        )
    }

    static func scrubState(
        pointerX: CGFloat,
        leftCenterX: CGFloat,
        rightCenterX: CGFloat
    ) -> ScrubState {
        let lowerBound = min(leftCenterX, rightCenterX)
        let upperBound = max(leftCenterX, rightCenterX)
        let centerX = min(max(pointerX, lowerBound), upperBound)
        return ScrubState(
            indicatorCenterX: centerX,
            segment: centerX < ((lowerBound + upperBound) / 2) ? 0 : 1
        )
    }
}

enum ToolbarScrubPhase {
    case began
    case changed
    case ended
    case cancelled
}

/// Leading titlebar identity. It mirrors the window's document title while
/// preserving a deliberate two-line hierarchy and the titlebar drag region.
/// A quiet proxy opens the path menu; a compact native label names exceptional
/// document state. Neutral documents remain visually silent.
@MainActor
final class ToolbarDocumentIdentityView: NSView {
    private enum Metrics {
        /// The identity sizes to its own text between these bounds; a fixed
        /// width left a short name floating in an empty pill and clipped a long
        /// one in the same place.
        static let minWidth: CGFloat = 120
        static let maxWidth: CGFloat = 360
        static let height: CGFloat = 36
        static let proxySize: CGFloat = 16
        static let titleSize: CGFloat = 12.5
        static let stateSize: CGFloat = 9.5
        static let contextSize: CGFloat = 10
        static let lineGap: CGFloat = 1
    }

    private weak var hostWindow: NSWindow?
    private let proxyButton = ToolbarInteractiveButton(frame: .zero)
    private let stateLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let contextLabel = NSTextField(labelWithString: "")
    private let titleRow = NSStackView()
    private let secondaryRow = NSStackView()
    private let textColumn = NSStackView()
    private var titleObservation: NSKeyValueObservation?
    private var subtitleObservation: NSKeyValueObservation?
    private var editedObservation: NSKeyValueObservation?
    private var urlObservation: NSKeyValueObservation?
    private var activationObservers: [NSObjectProtocol] = []

    var isEdited: Bool = false {
        didSet {
            guard isEdited != oldValue, documentState.externalReadFailure == nil else { return }
            if isEdited, documentState.phase == .neutral {
                documentState = .init(phase: .edited, provenance: "Edit", detail: nil)
            } else if !isEdited, documentState.phase == .edited {
                documentState = .neutral
            }
        }
    }

    var hasExternalChanges: Bool = false {
        didSet {
            guard hasExternalChanges != oldValue, documentState.externalReadFailure == nil else { return }
            if hasExternalChanges, documentState.phase == .neutral {
                documentState = .init(phase: .changedOnDisk, provenance: nil, detail: nil)
            }
        }
    }

    var documentState: MarkdownDocument.PresentationState = .neutral {
        didSet {
            guard documentState != oldValue else { return }
            refreshDocumentState()
        }
    }

    /// Called when the natural width changes (title, subtitle or state), so
    /// the toolbar item can follow it.
    var onPreferredWidthChange: ((CGFloat) -> Void)?

    override var intrinsicContentSize: NSSize {
        NSSize(width: preferredWidth, height: Metrics.height)
    }

    private var preferredWidth: CGFloat {
        // Measured from the labels, not the stack: a just-unhidden arranged
        // subview is detached for one layout pass and would report a stale
        // width.
        let title = ceil(titleLabel.intrinsicContentSize.width)
        let state = stateLabel.isHidden ? 0 : ceil(stateLabel.intrinsicContentSize.width) + 5
        let context = contextLabel.isHidden ? 0 : ceil(contextLabel.intrinsicContentSize.width)
        let text = max(title, state + context) + Metrics.proxySize + 2 + 5 + 4
        return min(max(text, Metrics.minWidth), Metrics.maxWidth)
    }

    private func updatePreferredWidth() {
        invalidateIntrinsicContentSize()
        onPreferredWidthChange?(preferredWidth)
    }

    init(window: NSWindow) {
        hostWindow = window
        super.init(frame: .zero)

        proxyButton.feedbackInsetX = 1
        proxyButton.feedbackInsetY = 1
        proxyButton.feedbackCornerRadius = 3
        proxyButton.image = NSImage(
            systemSymbolName: "doc.text",
            accessibilityDescription: L10n.tr("Document path")
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium))
        proxyButton.imagePosition = .imageOnly
        proxyButton.imageScaling = .scaleProportionallyDown
        proxyButton.isBordered = false
        proxyButton.bezelStyle = .inline
        proxyButton.focusRingType = .default
        proxyButton.setAccessibilityRole(.button)
        proxyButton.setAccessibilityLabel(L10n.tr("Document path"))
        proxyButton.toolTip = L10n.tr("Show document path")
        proxyButton.target = self
        proxyButton.action = #selector(showPathMenu(_:))

        stateLabel.font = .systemFont(ofSize: Metrics.stateSize, weight: .medium)
        stateLabel.lineBreakMode = .byTruncatingTail
        stateLabel.maximumNumberOfLines = 1
        stateLabel.isHidden = true
        stateLabel.setContentHuggingPriority(.required, for: .horizontal)
        stateLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.maximumNumberOfLines = 1
        titleLabel.font = .systemFont(ofSize: Metrics.titleSize, weight: .semibold)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        contextLabel.lineBreakMode = .byTruncatingMiddle
        contextLabel.maximumNumberOfLines = 1
        contextLabel.font = .systemFont(ofSize: Metrics.contextSize, weight: .medium)
        contextLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        contextLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.detachesHiddenViews = true
        titleRow.addArrangedSubview(titleLabel)

        secondaryRow.orientation = .horizontal
        secondaryRow.alignment = .centerY
        secondaryRow.spacing = 5
        secondaryRow.detachesHiddenViews = true
        secondaryRow.addArrangedSubview(stateLabel)
        secondaryRow.addArrangedSubview(contextLabel)

        textColumn.orientation = .vertical
        textColumn.alignment = .leading
        textColumn.spacing = Metrics.lineGap
        textColumn.addArrangedSubview(titleRow)
        textColumn.addArrangedSubview(secondaryRow)

        proxyButton.translatesAutoresizingMaskIntoConstraints = false
        textColumn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(proxyButton)
        addSubview(textColumn)

        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)

        NSLayoutConstraint.activate([
            proxyButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            proxyButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            proxyButton.widthAnchor.constraint(equalToConstant: Metrics.proxySize + 2),
            proxyButton.heightAnchor.constraint(equalToConstant: Metrics.proxySize + 2),

            textColumn.leadingAnchor.constraint(equalTo: proxyButton.trailingAnchor, constant: 5),
            textColumn.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            textColumn.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        titleObservation = window.observe(\.title, options: [.initial, .new]) { [weak self] window, _ in
            MainActor.assumeIsolated { self?.update(title: window.title, context: window.subtitle) }
        }
        subtitleObservation = window.observe(\.subtitle, options: [.initial, .new]) { [weak self] window, _ in
            MainActor.assumeIsolated { self?.update(title: window.title, context: window.subtitle) }
        }
        editedObservation = window.observe(\.isDocumentEdited, options: [.initial, .new]) { [weak self] window, _ in
            MainActor.assumeIsolated { self?.isEdited = window.isDocumentEdited }
        }
        urlObservation = window.observe(\.representedURL, options: [.initial, .new]) { [weak self] window, _ in
            MainActor.assumeIsolated { self?.updateProxyIcon(for: window.representedURL) }
        }
        activationObservers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshEmphasis() }
            }
        }
        refreshEmphasis()
        refreshDocumentState()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        // The observations retain the window they observe and their closures
        // capture it strongly.  Without invalidating them here, closing the
        // document window leaves the whole toolbar chain — window, toolbar,
        // item, this view — alive in a retain cycle.
        titleObservation?.invalidate()
        subtitleObservation?.invalidate()
        editedObservation?.invalidate()
        urlObservation?.invalidate()
        for observer in activationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// A click on the name opens the document menu. Letting the window own the
    /// gesture (`true`) consumed the click for dragging before this view saw
    /// it, which is why the title felt inert; the toolbar background is still
    /// a window-drag target.
    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // `point` is in the superview's coordinate space.
        let pointInSelf = convert(point, from: superview)
        if proxyButton.frame.insetBy(dx: -2, dy: -2).contains(pointInSelf) {
            return proxyButton
        }
        return self
    }

    /// The proxy wears the document's own icon, the way the titlebar proxy in
    /// every other macOS document window does.  A generic `doc.text` symbol is
    /// the single clearest tell that a titlebar was hand-built: it says the
    /// same thing for a Markdown file, a folder, and an alias.
    private func updateProxyIcon(for url: URL?) {
        guard let url, FileManager.default.fileExists(atPath: url.path) else {
            proxyButton.image = NSImage(
                systemSymbolName: "doc.text", accessibilityDescription: L10n.tr("Document path")
            )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium))
            proxyButton.contentTintColor = hostWindow?.isKeyWindow == true
                ? .secondaryLabelColor
                : .tertiaryLabelColor
            return
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: Metrics.proxySize, height: Metrics.proxySize)
        proxyButton.image = icon
        // A file icon is already coloured; tinting it would flatten it to a
        // silhouette.
        proxyButton.contentTintColor = nil
    }

    /// Dragging the proxy hands the file to whatever is under the pointer —
    /// Finder, Mail, a terminal.  It is the other half of what makes a proxy a
    /// proxy rather than a button with a picture on it.
    override func mouseDragged(with event: NSEvent) {
        let start = convert(event.locationInWindow, from: nil)
        guard proxyButton.frame.insetBy(dx: -2, dy: -2).contains(start),
              let url = hostWindow?.representedURL,
              FileManager.default.fileExists(atPath: url.path) else {
            super.mouseDragged(with: event)
            return
        }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 32, height: 32)
        item.setDraggingFrame(
            NSRect(x: start.x - 16, y: start.y - 16, width: 32, height: 32),
            contents: icon
        )
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if proxyButton.frame.insetBy(dx: -2, dy: -2).contains(local) {
            super.mouseDown(with: event)
            return
        }
        // The whole identity is the target: icon, name, subtitle and the
        // padding between them. A title that only responds on its glyphs
        // reads as broken.
        showPathMenu(nil)
    }

    override func rightMouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if proxyButton.frame.insetBy(dx: -2, dy: -2).contains(local) {
            super.rightMouseDown(with: event)
            return
        }
        showPathMenu(nil)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    @objc private func showPathMenu(_ sender: Any?) {
        guard let menu = makePathMenu() else {
            NSSound.beep()
            return
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.minY), in: self)
    }

    /// The document menu: copy actions first, then the path chain and Reveal.
    /// `Document Path` was previously only reachable from the 16pt icon.
    func makePathMenu() -> NSMenu? {
        guard let url = hostWindow?.representedURL else { return nil }
        let menu = NSMenu(title: L10n.tr("Document Path"))
        menu.addItem(pathActionItem(L10n.tr("Copy File Path"), #selector(copyPath(_:))))
        menu.addItem(pathActionItem(L10n.tr("Copy File Name"), #selector(copyFileName(_:))))
        menu.addItem(.separator())

        var current = url.absoluteURL
        var urls: [URL] = []
        while current.path != "/" {
            urls.append(current)
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        for pathURL in urls {
            let item = NSMenuItem(
                title: pathURL.lastPathComponent,
                action: #selector(openPathComponent(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = pathURL
            item.image = NSWorkspace.shared.icon(forFile: pathURL.path)
            item.image?.size = NSSize(width: 16, height: 16)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let reveal = NSMenuItem(
            title: L10n.tr("Reveal in Finder"),
            action: #selector(revealInFinder(_:)),
            keyEquivalent: ""
        )
        reveal.target = self
        reveal.representedObject = url
        menu.addItem(reveal)
        return menu
    }

    private func pathActionItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))
        return item
    }

    @objc private func copyPath(_ sender: Any?) {
        guard let url = hostWindow?.representedURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    @objc private func copyFileName(_ sender: Any?) {
        guard let url = hostWindow?.representedURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.lastPathComponent, forType: .string)
    }

    /// Test seam: the menu is built without being presented.
    func pathMenuTitlesForTesting() -> [String] {
        makePathMenu()?.items.map(\.title) ?? []
    }

    @objc private func openPathComponent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        if url == hostWindow?.representedURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path)
        }
    }

    @objc private func revealInFinder(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL ?? hostWindow?.representedURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func update(title: String, context: String) {
        titleLabel.stringValue = title
        contextLabel.stringValue = context
        contextLabel.isHidden = context.isEmpty
        updatePreferredWidth()
        refreshToolTip()
        refreshAccessibility()
    }

    private var identityDescription: String {
        contextLabel.stringValue.isEmpty
            ? titleLabel.stringValue
            : "\(titleLabel.stringValue), \(contextLabel.stringValue)"
    }

    private func refreshAccessibility() {
        let base = identityDescription
        let state = stateDescription
        let label = state == nil ? base : "\(base), \(state!)"
        setAccessibilityRole(.group)
        setAccessibilityLabel(label)
    }

    private var stateDescription: String? {
        guard let title = stateTitle else { return nil }
        if let error = documentState.externalReadFailure { return "\(title): \(error)" }
        let provenance = documentState.provenance.map { " — \($0)" } ?? ""
        let detail = documentState.detail.flatMap { $0 == title ? nil : ": \($0)" } ?? ""
        return title + provenance + detail
    }

    private var stateTitle: String? {
        if documentState.externalReadFailure != nil { return L10n.tr("Couldn’t load external changes") }
        switch documentState.phase {
        case .neutral, .edited, .saving, .saved:
            return nil
        case .changedOnDisk:
            return documentState.detail == "File missing" || documentState.detail == L10n.tr("File missing")
                ? L10n.tr("File missing")
                : L10n.tr("Changed externally")
        case .conflict: return L10n.tr("Conflict")
        case .saveFailed: return L10n.tr("Save failed")
        }
    }

    private func refreshDocumentState() {
        if let stateTitle {
            stateLabel.stringValue = stateTitle
            stateLabel.isHidden = false
        } else {
            stateLabel.stringValue = ""
            stateLabel.isHidden = true
        }
        updatePreferredWidth()
        refreshToolTip()
        refreshEmphasis()
        refreshAccessibility()
    }

    private func refreshToolTip() {
        let base = identityDescription
        guard let state = stateDescription else {
            toolTip = base.isEmpty ? nil : base
            return
        }
        toolTip = base.isEmpty ? state : "\(base) — \(state)"
    }

    private func refreshEmphasis() {
        titleLabel.textColor = hostWindow?.isKeyWindow == true ? .labelColor : .secondaryLabelColor
        contextLabel.textColor = .tertiaryLabelColor
        stateLabel.textColor = stateColor
        updateProxyIcon(for: hostWindow?.representedURL)
    }

    private var stateColor: NSColor {
        if documentState.externalReadFailure != nil { return .systemRed }
        switch documentState.phase {
        case .conflict, .saveFailed:
            return .systemRed
        case .changedOnDisk:
            return AppTheme.styleSheet().accent
        case .neutral, .edited, .saving, .saved:
            return .tertiaryLabelColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshEmphasis()
    }
}

extension ToolbarDocumentIdentityView: NSDraggingSource {
    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link] : .copy
    }
}

/// Label colours for the Document/Source control.
///
/// The system label colours are translucent (label 0.85, secondary 0.50,
/// tertiary 0.26) and are tuned for system backgrounds, not for this control's
/// glass pill: unselected + inactive text measured 1.9:1 in light and 2.3:1 in
/// dark. These colours are opaque blends of the theme's own text colour toward
/// the pill colour, dimmed only as far as the target contrast allows, so the
/// glass behind them cannot change the result.
@MainActor
enum ToolbarPresentationPalette {
    static func targetContrast(windowActive: Bool, selected: Bool, increaseContrast: Bool) -> CGFloat {
        if increaseContrast { return 7 }
        guard windowActive else { return selected ? 4.5 : 3.0 }
        return 4.5
    }

    /// How far a state may fade even if more dimming would still meet the
    /// floor. Without this the selected and unselected segments would both sit
    /// exactly on 4.5:1 and the selection would disappear.
    static func maximumDim(windowActive: Bool, selected: Bool, increaseContrast: Bool) -> CGFloat {
        if increaseContrast { return 0 }
        if selected { return windowActive ? 0 : 0.2 }
        return windowActive ? 0.75 : 0.85
    }

    static func titleColor(
        sheet: StyleSheet,
        windowActive: Bool,
        selected: Bool,
        increaseContrast: Bool
    ) -> NSColor {
        let pill = ChromeGlass.opaqueFallbackColor(sheet, tint: .control)
        let band = ChromeGlass.opaqueFallbackColor(sheet, tint: .band)
        let base = composited(sheet.text, over: pill)
        let target = targetContrast(
            windowActive: windowActive,
            selected: selected,
            increaseContrast: increaseContrast
        )
        func acceptable(_ color: NSColor) -> Bool {
            contrast(color, over: pill) >= target && contrast(color, over: band) >= target
        }
        // A theme that cannot reach the target keeps its text colour rather
        // than becoming unreadable in the other direction.
        guard !increaseContrast, acceptable(base) else { return base }

        // The largest dim that still satisfies the target, capped per state so
        // selection stays visible instead of every state landing on the floor.
        var dimmed: CGFloat = 0
        var limit = maximumDim(
            windowActive: windowActive,
            selected: selected,
            increaseContrast: increaseContrast
        )
        for _ in 0..<24 {
            let mid = (dimmed + limit) / 2
            if acceptable(blend(base, toward: pill, fraction: mid)) {
                dimmed = mid
            } else {
                limit = mid
            }
        }
        return blend(base, toward: pill, fraction: dimmed)
    }

    static func contrast(_ color: NSColor, over background: NSColor) -> CGFloat {
        contrastRatio(composited(color, over: background), background)
    }

    static func contrastRatio(_ first: NSColor, _ second: NSColor) -> CGFloat {
        let a = luminance(first)
        let b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    static func composited(_ foreground: NSColor, over background: NSColor) -> NSColor {
        let f = foreground.usingColorSpace(.sRGB) ?? foreground
        let b = background.usingColorSpace(.sRGB) ?? background
        let alpha = f.alphaComponent
        return NSColor(
            srgbRed: f.redComponent * alpha + b.redComponent * (1 - alpha),
            green: f.greenComponent * alpha + b.greenComponent * (1 - alpha),
            blue: f.blueComponent * alpha + b.blueComponent * (1 - alpha),
            alpha: 1
        )
    }

    static func blend(_ color: NSColor, toward target: NSColor, fraction: CGFloat) -> NSColor {
        let a = color.usingColorSpace(.sRGB) ?? color
        let b = target.usingColorSpace(.sRGB) ?? target
        return NSColor(
            srgbRed: a.redComponent + (b.redComponent - a.redComponent) * fraction,
            green: a.greenComponent + (b.greenComponent - a.greenComponent) * fraction,
            blue: a.blueComponent + (b.blueComponent - a.blueComponent) * fraction,
            alpha: 1
        )
    }

    private static func luminance(_ color: NSColor) -> CGFloat {
        let rgb = color.usingColorSpace(.sRGB) ?? .black
        func channel(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(rgb.redComponent)
            + 0.7152 * channel(rgb.greenComponent)
            + 0.0722 * channel(rgb.blueComponent)
    }
}

/// A two-state titlebar rail for the document surface. Selection is expressed
/// by typography and one baseline, not a capsule competing with the document.
@MainActor
final class ToolbarPresentationControl: Motion.SpringSurfaceView {
    var styleSheet: StyleSheet = .current {
        didSet {
            guard styleSheet != oldValue else { return }
            glass.styleSheet = styleSheet
            documentButton.styleSheet = styleSheet
            sourceButton.styleSheet = styleSheet
            selectionIndicator.backgroundColor = styleSheet.accent.cgColor
        }
    }
    private enum Metrics {
        static let width: CGFloat = 184
        static let height: CGFloat = 34
        static let segmentWidth: CGFloat = 91
        static let indicatorWidth: CGFloat = 34
        static let indicatorHeight: CGFloat = 2
    }

    private let glass: ChromeGlass
    private let documentButton: ToolbarModeButton
    private let sourceButton: ToolbarModeButton
    private let selectionIndicator = CALayer()
    private var indicatorCenter = Motion.SpringScalar(
        value: 0,
        perceptualDuration: Motion.springQuick,
        bounce: 0.08
    )
    private var activationObservers: [NSObjectProtocol] = []
    private var accessibilityObserver: NSObjectProtocol?
    private var scrubbedSegment: Int?
    private var indicatorLayoutWidth: CGFloat?
    private(set) var selectedSegment = -1

    let onChange: (Int) -> Void
    let performHapticFeedback: () -> Void

    override var intrinsicContentSize: NSSize {
        NSSize(width: Metrics.width, height: Metrics.height)
    }

    var segmentTitles: [String] {
        [documentButton.displayTitle, sourceButton.displayTitle]
    }
    func modeTitleColorForTesting(segment: Int) -> NSColor? {
        (segment == 0 ? documentButton : sourceButton).titleColorForTesting
    }

    init(
        onChange: @escaping (Int) -> Void,
        performHapticFeedback: @escaping () -> Void = {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    ) {
        glass = ChromeGlass(
            styleSheet: .current,
            cornerRadius: 12,
            tint: .control
        )
        documentButton = ToolbarModeButton(
            title: L10n.tr("Document", context: "renderMode"),
            typography: .document,
            accessibilityLabel: L10n.tr("Document", context: "renderMode")
        )
        sourceButton = ToolbarModeButton(
            title: L10n.tr("Source", context: "renderMode"),
            typography: .source,
            accessibilityLabel: L10n.tr("Source", context: "renderMode")
        )
        self.onChange = onChange
        self.performHapticFeedback = performHapticFeedback
        super.init(frame: .zero)

        wantsLayer = true
        glass.shadowRadius = 8
        glass.shadowOffset = NSSize(width: 0, height: -2)
        glass.shadowOpacity = 0.08
        glass.autoresizingMask = [.width, .height]
        glass.frame = bounds
        addSubview(glass)
        glass.contentView.wantsLayer = true
        selectionIndicator.cornerRadius = Metrics.indicatorHeight / 2
        glass.contentView.layer?.addSublayer(selectionIndicator)

        documentButton.tag = 0
        sourceButton.tag = 1
        documentButton.target = self
        sourceButton.target = self
        documentButton.action = #selector(segmentPressed(_:))
        sourceButton.action = #selector(segmentPressed(_:))
        documentButton.onNavigate = { [weak self] target in self?.selectFromKeyboard(target) }
        sourceButton.onNavigate = { [weak self] target in self?.selectFromKeyboard(target) }
        addGestureRecognizer(NSPanGestureRecognizer(target: self, action: #selector(scrubSelection(_:))))

        for button in [documentButton, sourceButton] {
            button.translatesAutoresizingMaskIntoConstraints = false
            glass.contentView.addSubview(button)
        }

        NSLayoutConstraint.activate([
            documentButton.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: 1),
            documentButton.topAnchor.constraint(equalTo: glass.contentView.topAnchor, constant: 1),
            documentButton.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor, constant: -1),
            sourceButton.topAnchor.constraint(equalTo: documentButton.topAnchor),
            sourceButton.bottomAnchor.constraint(equalTo: documentButton.bottomAnchor),
            sourceButton.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -1),
            sourceButton.leadingAnchor.constraint(equalTo: documentButton.trailingAnchor),
            documentButton.widthAnchor.constraint(equalToConstant: Metrics.segmentWidth),
            sourceButton.widthAnchor.constraint(equalTo: documentButton.widthAnchor),
        ])

        setSelectedSegment(0)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.tr("Source Focus"))
        setAccessibilityHelp(L10n.tr("Switch between rendered Document and Source Focus"))
        documentButton.toolTip = L10n.tr("Rendered document")
        sourceButton.toolTip = L10n.tr("Source Focus — show raw Markdown")
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshWindowEmphasis(animated: false) }
        }
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        for observer in activationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        if let accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopObservingWindowActivation()
        guard let window else { return }
        activationObservers = [
            (NSWindow.didBecomeKeyNotification, window),
            (NSWindow.didResignKeyNotification, window),
            // Cmd-Tab away often leaves the window "key" inside an inactive app;
            // the control follows the app's state as well as the window's.
            (NSApplication.didBecomeActiveNotification, NSApp),
            (NSApplication.didResignActiveNotification, NSApp),
        ].map { name, object in
            NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshWindowEmphasis(animated: true) }
            }
        }
        refreshWindowEmphasis(animated: false)
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        if scrubbedSegment == nil,
           indicatorLayoutWidth.map({ abs($0 - bounds.width) > 0.01 }) ?? true
        {
            // Button layout happens below this view in AppKit's layout pass.
            // Derive the indicator from our stable capsule geometry instead
            // of sampling child frames before Auto Layout has placed them.
            indicatorLayoutWidth = bounds.width
            settleIndicatorOnLayout()
        }
    }

    override func springTick(dt: CGFloat) -> Bool {
        indicatorCenter.advance(dt: dt)
    }

    override func springApply() {
        placeSelectionIndicator(centerX: indicatorCenter.value)
    }

    override func springsSettleImmediately() {
        indicatorCenter.snap(to: indicatorCenterX(for: selectedSegment))
        springApply()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        selectionIndicator.backgroundColor = styleSheet.accent.cgColor
        refreshWindowEmphasis(animated: false)
    }

    func setSelectedSegment(_ segment: Int) {
        let normalized = min(max(segment, 0), 1)
        guard normalized != selectedSegment else { return }
        selectedSegment = normalized
        applyVisualSelection(normalized)
        setAccessibilityValue(segmentTitles[normalized])
        updateSelectionIndicator(animated: window != nil)
    }

    @objc private func segmentPressed(_ sender: NSButton) {
        guard sender.tag != selectedSegment else { return }
        setSelectedSegment(sender.tag)
        onChange(sender.tag)
    }

    private func selectFromKeyboard(_ target: Int) {
        guard target != selectedSegment else { return }
        setSelectedSegment(target)
        onChange(target)
        window?.makeFirstResponder(target == 0 ? documentButton : sourceButton)
    }

    @objc private func scrubSelection(_ recognizer: NSPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            updateScrub(at: recognizer.location(in: self).x, phase: .began)
        case .changed:
            updateScrub(at: recognizer.location(in: self).x, phase: .changed)
        case .ended:
            updateScrub(at: recognizer.location(in: self).x, phase: .ended)
        case .cancelled, .failed:
            updateScrub(at: recognizer.location(in: self).x, phase: .cancelled)
        case .possible:
            break
        @unknown default:
            updateScrub(at: recognizer.location(in: self).x, phase: .cancelled)
        }
    }

    func updateScrub(at pointerX: CGFloat, phase: ToolbarScrubPhase) {
        let centers = segmentCenters
        let state = ToolbarChromePolicy.scrubState(
            pointerX: pointerX,
            leftCenterX: centers.left,
            rightCenterX: centers.right
        )

        switch phase {
        case .began, .changed:
            let previousSegment = scrubbedSegment
            scrubbedSegment = state.segment
            applyVisualSelection(state.segment)
            updateSelectionIndicator(centerX: state.indicatorCenterX)
            if let previousSegment, previousSegment != state.segment {
                performHapticFeedback()
            }
        case .ended:
            scrubbedSegment = nil
            commitScrubbedSegment(state.segment)
        case .cancelled:
            scrubbedSegment = nil
            applyVisualSelection(selectedSegment)
            updateSelectionIndicator(animated: true)
        }
    }

    /// Track a gesture that owns the mode change itself — the two-finger
    /// swipe over the document.  Unlike `updateScrub`, this never calls
    /// `onChange`: the document has already switched behind the transition,
    /// and switching again on release would undo it.
    ///
    /// `position` runs `0` at Document to `1` at Source.
    func trackSwipe(position: CGFloat) {
        let centers = segmentCenters
        let state = ToolbarChromePolicy.scrubState(
            position: position,
            leftCenterX: centers.left,
            rightCenterX: centers.right
        )
        let previousSegment = scrubbedSegment
        scrubbedSegment = state.segment
        applyVisualSelection(state.segment)
        updateSelectionIndicator(centerX: state.indicatorCenterX)
        if let previousSegment, previousSegment != state.segment {
            performHapticFeedback()
        }
    }

    /// Land the indicator on a segment after such a gesture.  Unconditional
    /// rather than a `setSelectedSegment` no-op, because a cancelled swipe
    /// ends on the segment it started from with the rail scrubbed away from it.
    func settleSwipe(at segment: Int) {
        let normalized = min(max(segment, 0), 1)
        scrubbedSegment = nil
        selectedSegment = normalized
        setAccessibilityValue(segmentTitles[normalized])
        applyVisualSelection(normalized)
        updateSelectionIndicator(animated: window != nil)
    }

    private func applyVisualSelection(_ segment: Int) {
        documentButton.isSelected = segment == 0
        sourceButton.isSelected = segment == 1
    }

    private func commitScrubbedSegment(_ segment: Int) {
        guard segment != selectedSegment else {
            applyVisualSelection(selectedSegment)
            updateSelectionIndicator(animated: true)
            return
        }
        setSelectedSegment(segment)
        onChange(segment)
    }

    private func updateSelectionIndicator(centerX: CGFloat) {
        parkSprings()
        indicatorCenter.snap(to: centerX)
        springApply()
    }

    private func updateSelectionIndicator(animated: Bool) {
        guard selectedSegment >= 0 else { return }
        let centerX = indicatorCenterX(for: selectedSegment)
        selectionIndicator.backgroundColor = styleSheet.accent.cgColor
        guard animated, window != nil, !styleSheet.reduceMotion else {
            parkSprings()
            indicatorCenter.snap(to: centerX)
            springApply()
            return
        }
        indicatorCenter.target(centerX)
        if !armSprings() {
            indicatorCenter.snap(to: centerX)
            springApply()
        }
    }

    private var segmentCenters: (left: CGFloat, right: CGFloat) {
        let inset: CGFloat = 1
        let availableWidth = max(0, bounds.width - 2 * inset)
        let segmentWidth = availableWidth / 2
        return (
            inset + segmentWidth / 2,
            inset + segmentWidth * 1.5
        )
    }

    private func indicatorCenterX(for segment: Int) -> CGFloat {
        segment == 0 ? segmentCenters.left : segmentCenters.right
    }

    private func settleIndicatorOnLayout() {
        guard selectedSegment >= 0 else { return }
        parkSprings()
        indicatorCenter.snap(to: indicatorCenterX(for: selectedSegment))
        springApply()
    }

    private func placeSelectionIndicator(centerX: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        selectionIndicator.frame = NSRect(
            x: centerX - Metrics.indicatorWidth / 2,
            y: 4,
            width: Metrics.indicatorWidth,
            height: Metrics.indicatorHeight
        )
        CATransaction.commit()
    }

    private func refreshWindowEmphasis(animated: Bool) {
        let active = NSApp.isActive && window?.isKeyWindow == true
        documentButton.setWindowActive(active)
        sourceButton.setWindowActive(active)
        let opacity = ToolbarChromePolicy.indicatorOpacity(
            isWindowActive: active,
            increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        )
        guard animated, !styleSheet.reduceMotion else {
            selectionIndicator.removeAnimation(forKey: "window-emphasis")
            selectionIndicator.opacity = opacity
            return
        }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = selectionIndicator.presentation()?.opacity ?? selectionIndicator.opacity
        animation.toValue = opacity
        animation.duration = ToolbarChromePolicy.emphasisDuration
        animation.timingFunction = ToolbarChromePolicy.timingFunction()
        selectionIndicator.add(animation, forKey: "window-emphasis")
        selectionIndicator.opacity = opacity
    }

    private func stopObservingWindowActivation() {
        for observer in activationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        activationObservers.removeAll(keepingCapacity: true)
    }

    var selectionIndicatorFrameForTesting: NSRect { selectionIndicator.frame }
    var selectedSegmentCenterForTesting: CGFloat { indicatorCenterX(for: selectedSegment) }
}

/// Shared compositor-only pointer feedback for titlebar buttons. One owner
/// keeps hover timing, press scale, tracking, and Reduce Motion behavior in
/// sync across the mode rail and trailing menu.
@MainActor
class ToolbarInteractiveButton: NSButton {
    var styleSheet: StyleSheet = .current {
        didSet {
            guard styleSheet != oldValue else { return }
            styleSheetDidChange()
        }
    }
    func styleSheetDidChange() {}
    var feedbackInsetX: CGFloat = 5
    var feedbackInsetY: CGFloat = 3
    var feedbackCornerRadius: CGFloat = 5
    var permitsHoverFeedback: Bool { true }

    private let feedbackLayer = CALayer()
    private var isPointerInside = false
    private var isPressedForFeedback = false
    private var accessibilityObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        feedbackLayer.opacity = 0
        layer?.insertSublayer(feedbackLayer, at: 0)
        refreshFeedbackColor()
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshInteractionFeedback(animated: false) }
        }
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        if let accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver)
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        feedbackLayer.frame = bounds.insetBy(dx: feedbackInsetX, dy: feedbackInsetY)
        feedbackLayer.cornerRadius = feedbackCornerRadius
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshFeedbackColor()
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        ))
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        isPointerInside = true
        refreshInteractionFeedback(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isPointerInside = false
        refreshInteractionFeedback(animated: true)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        setPressedFeedback(true)
        defer { setPressedFeedback(false) }
        super.mouseDown(with: event)
    }

    func setPressedFeedback(_ pressed: Bool) {
        guard pressed != isPressedForFeedback else { return }
        isPressedForFeedback = pressed
        refreshInteractionFeedback(animated: true)
        updatePressTransform(animated: true)
    }

    func refreshInteractionFeedback(animated: Bool) {
        let state: ToolbarChromePolicy.InteractionState = if isPressedForFeedback {
            .pressed
        } else if isPointerInside, permitsHoverFeedback {
            .hover
        } else {
            .idle
        }
        let targetOpacity = ToolbarChromePolicy.feedbackOpacity(
            for: state,
            increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        )
        animateFeedbackOpacity(to: targetOpacity, animated: animated)
    }

    private func refreshFeedbackColor() {
        feedbackLayer.backgroundColor = NSColor.labelColor.cgColor
    }

    private func animateFeedbackOpacity(to opacity: Float, animated: Bool) {
        let reduceMotion = styleSheet.reduceMotion
        guard animated, !reduceMotion else {
            feedbackLayer.removeAnimation(forKey: "feedback-opacity")
            feedbackLayer.opacity = opacity
            return
        }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = feedbackLayer.presentation()?.opacity ?? feedbackLayer.opacity
        animation.toValue = opacity
        animation.duration = ToolbarChromePolicy.hoverDuration
        animation.timingFunction = ToolbarChromePolicy.timingFunction()
        feedbackLayer.add(animation, forKey: "feedback-opacity")
        feedbackLayer.opacity = opacity
    }

    private func updatePressTransform(animated: Bool) {
        let scale = isPressedForFeedback ? ToolbarChromePolicy.pressedScale : 1
        let transform = CATransform3DMakeScale(scale, scale, 1)
        let reduceMotion = styleSheet.reduceMotion
        guard animated, !reduceMotion else {
            layer?.transform = transform
            return
        }
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = layer?.presentation()?.transform ?? layer?.transform
        animation.toValue = transform
        animation.duration = isPressedForFeedback
            ? ToolbarChromePolicy.pressInDuration
            : ToolbarChromePolicy.pressOutDuration
        animation.timingFunction = ToolbarChromePolicy.timingFunction()
        layer?.add(animation, forKey: "press-transform")
        layer?.transform = transform
    }
}

/// One segment in `ToolbarPresentationControl`.
@MainActor
private final class ToolbarModeButton: ToolbarInteractiveButton {
    enum Typography {
        case document
        case source
    }

    let displayTitle: String
    private let typography: Typography
    private var isWindowActive = true
    var onNavigate: ((Int) -> Void)?

    override var permitsHoverFeedback: Bool { !isSelected }
    var titleColorForTesting: NSColor? {
        attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    }

    var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            updateTitle()
            setAccessibilityValue(isSelected ? L10n.tr("Selected") : L10n.tr("Not selected"))
            refreshInteractionFeedback(animated: true)
        }
    }

    init(title: String, typography: Typography, accessibilityLabel: String) {
        displayTitle = title
        self.typography = typography
        super.init(frame: .zero)

        self.title = title
        bezelStyle = .regularSquare
        controlSize = .small
        isBordered = false
        alignment = .center
        focusRingType = .default
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(accessibilityLabel)
        toolTip = accessibilityLabel
        updateTitle()
    }

    required init?(coder: NSCoder) { nil }

    private func updateTitle() {
        let font: NSFont = switch typography {
        case .document:
            .systemFont(ofSize: 12, weight: isSelected ? .semibold : .medium)
        case .source:
            .monospacedSystemFont(ofSize: 11.5, weight: isSelected ? .semibold : .medium)
        }
        attributedTitle = NSAttributedString(
            string: displayTitle,
            attributes: [
                .font: font,
                .foregroundColor: titleColor,
            ]
        )
    }

    private var titleColor: NSColor {
        ToolbarPresentationPalette.titleColor(
            sheet: styleSheet,
            windowActive: isWindowActive,
            selected: isSelected,
            increaseContrast: styleSheet.increaseContrast
        )
    }

    func setWindowActive(_ active: Bool) {
        guard active != isWindowActive else { return }
        isWindowActive = active
        updateTitle()
    }

    override func styleSheetDidChange() {
        updateTitle()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123:
            onNavigate?(0)
        case 124:
            onNavigate?(1)
        default:
            super.keyDown(with: event)
        }
    }

}

/// Compact trailing menu button.  `NSMenuToolbarItem` adds a second pill and
/// chevron around the symbol; this keeps one deliberate icon and lets the
/// menu itself provide the disclosure affordance when opened.
@MainActor
final class ToolbarMenuButton: ToolbarInteractiveButton {
    private enum Metrics {
        static let width: CGFloat = PanelMetrics.toolbarControlSide
        static let height: CGFloat = PanelMetrics.toolbarControlSide
        static let cornerRadius: CGFloat = 7
    }

    private let popupMenu: NSMenu

    var popupMenuItems: [NSMenuItem] { popupMenu.items }

    init(menu: NSMenu) {
        popupMenu = menu
        super.init(frame: .zero)
        feedbackInsetX = 1
        feedbackInsetY = 1
        feedbackCornerRadius = Metrics.cornerRadius
        image = NSImage(
            systemSymbolName: "ellipsis",
            accessibilityDescription: L10n.tr("More actions")
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        imagePosition = .imageOnly
        imageScaling = .scaleProportionallyDown
        bezelStyle = .accessoryBarAction
        controlSize = .regular
        isBordered = false
        focusRingType = .default
        // A real target/action is what makes Space and Return reach the menu:
        // `mouseDown` never calls super, so without this the button had no
        // keyboard path at all and only VoiceOver's press worked.
        target = self
        action = #selector(showMenu(_:))
        setAccessibilityRole(.popUpButton)
        setAccessibilityLabel(L10n.tr("More actions"))
        setAccessibilityHelp(L10n.tr("Open document actions"))
        toolTip = L10n.tr("More document actions")
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Metrics.width, height: Metrics.height)
    }

    override func mouseDown(with event: NSEvent) {
        presentMenu()
    }

    @objc private func showMenu(_ sender: Any?) {
        presentMenu()
    }

    override func accessibilityPerformPress() -> Bool {
        presentMenu()
        return true
    }

    private func presentMenu() {
        PerformanceTrace.span("menu.actions", "open") {
            setPressedFeedback(true)
            defer { setPressedFeedback(false) }
            popupMenu.popUp(positioning: nil, at: NSPoint(x: bounds.maxX, y: bounds.minY), in: self)
        }
    }
}

/// A plain symbol button for the toolbar's trailing cluster.
///
/// The toolbar used to carry exactly one interactive control on the right — the
/// `···` overflow — with Outline, Find, and everything else folded inside it.
/// That is a lot of the app to hide behind an unlabelled glyph in a window that
/// has room for three more buttons, and it made the two panels a reader reaches
/// for constantly cost a menu each time.
///
/// It shares `ToolbarInteractiveButton`'s hover plate and press feedback with
/// `ToolbarMenuButton`, and its 30pt square is the same geometry, so the
/// cluster reads as one row of controls rather than as a row of near-misses.
final class ToolbarActionButton: ToolbarInteractiveButton {
    private enum Metrics {
        static let side: CGFloat = PanelMetrics.toolbarControlSide
        static let cornerRadius: CGFloat = 7
    }

    private var glass: ChromeGlass?
    private let symbolView = NSImageView()
    private(set) var symbolName: String

    /// Lit the way the task ring lights when its panel is open, so "this panel
    /// is showing" is said the same way by every control that owns one.
    var isOn: Bool = false {
        didSet {
            guard isOn != oldValue else { return }
            refreshInteractionFeedback(animated: window != nil)
            applyTint()
            needsDisplay = true
        }
    }

    override func styleSheetDidChange() { applyTint() }

    init(
        symbol: String,
        label: String,
        help: String,
        target: AnyObject?,
        action: Selector,
        usesGlassSurface: Bool = false
    ) {
        symbolName = symbol
        super.init(frame: .zero)
        feedbackInsetX = 1
        feedbackInsetY = 1
        feedbackCornerRadius = Metrics.cornerRadius
        let configuredImage = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(
                pointSize: usesGlassSurface ? 15 : 13,
                weight: .medium
            ))
        image = usesGlassSurface ? nil : configuredImage
        imagePosition = .imageOnly
        imageScaling = .scaleProportionallyDown
        bezelStyle = .accessoryBarAction
        controlSize = .regular
        isBordered = false
        self.target = target
        self.action = action
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        setAccessibilityHelp(help)
        toolTip = help
        if usesGlassSurface {
            // The glass is circular. A rounded-square hover layer beneath it
            // leaked around the rim and looked like a second button. Keep the
            // hit target square, but make its visual feedback the same circle.
            feedbackInsetX = 0
            feedbackInsetY = 0
            feedbackCornerRadius = Metrics.side / 2
            let glass = ChromeGlass(
                styleSheet: styleSheet,
                cornerRadius: PanelMetrics.toolbarControlSide / 2,
                tint: .control
            )
            glass.passesThroughHits = true
            glass.shadowRadius = 8
            glass.shadowOffset = NSSize(width: 0, height: -2)
            glass.shadowOpacity = 0.10
            glass.autoresizingMask = [.width, .height]
            addSubview(glass)
            symbolView.image = configuredImage
            symbolView.imageScaling = .scaleProportionallyDown
            // Centred in the glass, not positioned from the button's bounds.
            // `layout()` used to put it at `bounds.insetBy(dx: 8, dy: 8)`,
            // measured against the button while its superview — the glass's
            // content view — had not been resized yet, so the glyph landed in
            // a corner of the circle whenever that ordering went the other way.
            symbolView.translatesAutoresizingMaskIntoConstraints = false
            glass.contentView.addSubview(symbolView)
            NSLayoutConstraint.activate([
                symbolView.centerXAnchor.constraint(equalTo: glass.contentView.centerXAnchor),
                symbolView.centerYAnchor.constraint(equalTo: glass.contentView.centerYAnchor),
            ])
            self.glass = glass
        }
        applyTint()
    }

    required init?(coder: NSCoder) { nil }

    /// Swap the glyph for a state change (sidebar side, play/pause, …).
    func setSymbol(_ name: String) {
        symbolName = name
        let configured = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        image = configured
        if glass != nil { symbolView.image = configured }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Metrics.side, height: Metrics.side)
    }

    override func layout() {
        super.layout()
        glass?.frame = bounds
    }

    /// Where the glyph sits, in this button's coordinates. The regression test
    /// reads it: a centred glyph is centred at every control size.
    var symbolFrameForTesting: NSRect {
        symbolView.convert(symbolView.bounds, to: self)
    }

    private func applyTint() {
        let tint = isOn ? styleSheet.accent : styleSheet.text
        contentTintColor = tint
        symbolView.contentTintColor = tint
        glass?.styleSheet = styleSheet
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTint()
    }

    var usesGlassSurfaceForTesting: Bool { glass != nil }
}

/// The trailing cluster as one toolbar item: activity, Find, the task ring,
/// the update pill, and the `···` overflow, laid out by hand on a fixed pitch.
///
/// These used to ship as five separate toolbar items, which leaves the gaps
/// to AppKit — and AppKit pads every custom-view item by roughly 20pt, a tax
/// even the collapsed 1pt placeholders pay, so the row rendered with a 14pt
/// gap beside a 42pt one and the buttons' plates auto-stretched to 36pt next
/// to the ring's 30pt one.  One stack view takes the geometry back: every gap
/// is `Metrics.spacing`, every plate is 30pt, every centre is on the same
/// line, and the spinner and pill cost nothing while hidden because a stack
/// view detaches hidden arranged subviews outright.
@MainActor
final class ToolbarTrailingCluster: NSStackView {
    private enum Metrics {
        /// Edge-to-edge gap between neighbours.  Tight enough that the row
        /// reads as one cluster against the trailing edge, wide enough that
        /// two adjacent hover plates never touch.
        static let spacing: CGFloat = 8
    }

    init(views: [NSView]) {
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .centerY
        spacing = Metrics.spacing
        // The layout depends on this: the activity cue and the update pill
        // hide rather than resize, and a detached view takes no spacing with
        // it, so a hidden neighbour never leaves a hole in the row.
        detachesHiddenViews = true
        for view in views { addArrangedSubview(view) }
    }

    required init?(coder: NSCoder) { nil }
}
