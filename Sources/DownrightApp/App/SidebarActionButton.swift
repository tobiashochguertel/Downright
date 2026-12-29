import AppKit
import MarkdownRender

/// Sidebar action-strip button with theme-aware hover/pressed feedback and a
/// prompt local help popover. The quick tooltip avoids AppKit's slow default
/// help-tag delay while keeping the description out of the click path.
@MainActor
final class SidebarActionButton: NSButton {
    /// Seconds of hover before the compact help popover appears.
    static var tooltipDelay: TimeInterval = 0.18

    var styleSheet: StyleSheet? {
        didSet { applyAppearance() }
    }

    private var isHovered = false
    private var isPressed = false
    private var trackingArea: NSTrackingArea?
    private var tooltipWorkItem: DispatchWorkItem?
    private var tooltipPanel: NSPanel?
    private var tooltipLabel: NSTextField?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        isBordered = false
        title = ""
        imagePosition = .imageOnly
    }

    required init?(coder: NSCoder) { nil }

    override var toolTip: String? {
        didSet {
            guard toolTip != oldValue else { return }
            if isHovered {
                scheduleTooltip()
            } else {
                hideTooltip()
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false)
    }

    override func mouseDown(with event: NSEvent) {
        hideTooltip()
        isPressed = true
        applyAppearance()
        super.mouseDown(with: event)
        isPressed = false
        applyAppearance()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { setHovered(false) }
    }

    func setHoveredForTesting(_ hovered: Bool) {
        setHovered(hovered)
    }

    private func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        applyAppearance()
        if hovered {
            scheduleTooltip()
        } else {
            hideTooltip()
        }
    }

    private func applyAppearance() {
        let hoverAlpha: CGFloat = isPressed && isEnabled ? 0.16 : (isHovered && isEnabled ? 0.08 : 0)
        layer?.backgroundColor = hoverAlpha > 0
            ? (styleSheet?.text.withAlphaComponent(hoverAlpha).cgColor ?? NSColor.labelColor.withAlphaComponent(hoverAlpha).cgColor)
            : NSColor.clear.cgColor
        if let styleSheet {
            contentTintColor = isHovered && isEnabled ? styleSheet.text : styleSheet.textSecondary
        }
    }

    private func scheduleTooltip() {
        tooltipWorkItem?.cancel()
        guard isEnabled, let text = toolTip, !text.isEmpty else {
            hideTooltip()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            self?.presentTooltip(text)
        }
        tooltipWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.tooltipDelay, execute: work)
    }

    private func hideTooltip() {
        tooltipWorkItem?.cancel()
        tooltipWorkItem = nil
        tooltipPanel?.orderOut(nil)
    }

    private func presentTooltip(_ text: String) {
        guard isHovered, isEnabled, let window, window.isVisible, window.isKeyWindow else { return }
        let panel = tooltipPanel ?? makeTooltipPanel()
        tooltipPanel = panel
        tooltipLabel?.stringValue = text
        let textSize = tooltipLabel?.intrinsicContentSize ?? .zero
        let size = NSSize(width: max(40, textSize.width + 16), height: max(24, textSize.height + 8))
        let buttonRect = window.convertToScreen(convert(bounds, to: nil))
        let origin = NSPoint(
            x: buttonRect.midX - size.width / 2,
            y: max(8, buttonRect.minY - size.height - 4)
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFront(nil)
    }

    private func makeTooltipPanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 80, height: 24),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true

        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 6
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        panel.contentView = effect

        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 11)
        label.textColor = .labelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: effect.centerYAnchor),
        ])
        tooltipLabel = label
        return panel
    }

#if DEBUG
    var isHoveredForTesting: Bool { isHovered }
    var isPressedForTesting: Bool { isPressed }
    var hoverFeedbackOpacityForTesting: CGFloat {
        layer?.backgroundColor?.alpha ?? 0
    }
    var tooltipPanelIsVisibleForTesting: Bool { tooltipPanel?.isVisible == true }
#endif
}
