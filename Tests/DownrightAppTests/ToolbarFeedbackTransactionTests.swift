import AppKit
import Testing

@testable import DownrightApp

/// Toolbar hover/press feedback must not add implicit Core Animation actions:
/// an implicit 0.25 s opacity/transform transition during a click made
/// WindowServer animate and raised GPU usage for the whole fade.
@Suite(.serialized)
@MainActor
struct ToolbarFeedbackTransactionTests {
    @Test func hoverAndPressFeedbackApplyImmediatelyWithoutLayerAnimations() throws {
        let control = ToolbarActionButton(
            symbol: "sidebar.left",
            label: "Toggle Left Sidebar",
            help: "Show or collapse the left sidebar",
            target: nil,
            action: #selector(NSApplication.terminate(_:))
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 80),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSView(frame: window.contentView!.bounds)
        window.contentView = host
        host.addSubview(control)
        control.frame = NSRect(x: 20, y: 20, width: 34, height: 34)
        control.layoutSubtreeIfNeeded()

        let increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let pressedOpacity = ToolbarChromePolicy.feedbackOpacity(
            for: .pressed, increaseContrast: increaseContrast
        )
        control.setPressedFeedback(true)
        #expect(abs(control.feedbackOpacityForTesting - pressedOpacity) < 0.001)
        #expect(abs(control.pressTransformForTesting.m11 - ToolbarChromePolicy.pressedScale) < 0.001)
        #expect(control.feedbackAnimationKeysForTesting.isEmpty)
        #expect(control.pressAnimationKeysForTesting.isEmpty)

        control.setPressedFeedback(false)
        let idleOpacity = ToolbarChromePolicy.feedbackOpacity(
            for: .idle, increaseContrast: increaseContrast
        )
        #expect(abs(control.feedbackOpacityForTesting - idleOpacity) < 0.001)
        #expect(abs(control.pressTransformForTesting.m11 - 1) < 0.001)
        #expect(control.feedbackAnimationKeysForTesting.isEmpty)
        #expect(control.pressAnimationKeysForTesting.isEmpty)
    }
}
