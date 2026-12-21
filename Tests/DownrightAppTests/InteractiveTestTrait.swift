import Foundation
import Testing

extension Trait where Self == ConditionTrait {
    /// A test that needs the real display, a key window or system focus.
    ///
    /// These are excluded from the ordinary gate so working in another app is
    /// not interrupted. Run them once after merging, or on request, with
    /// `mise run downright:test-interactive`
    /// (`DOWNRIGHT_INTERACTIVE_TESTS=1 Scripts/test.sh`).
    static var interactive: Self {
        .enabled(
            if: ProcessInfo.processInfo.environment["DOWNRIGHT_INTERACTIVE_TESTS"] == "1",
            "Needs the display/system focus; run with DOWNRIGHT_INTERACTIVE_TESTS=1 or mise run downright:test-interactive"
        )
    }
}
