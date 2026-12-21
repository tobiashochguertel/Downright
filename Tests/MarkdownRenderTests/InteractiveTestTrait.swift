import Foundation
import Testing

extension Trait where Self == ConditionTrait {
    /// A test that needs the real display, a key window or system focus.
    ///
    /// Excluded from the ordinary gate; run with
    /// `mise run downright:test-interactive`.
    static var interactive: Self {
        .enabled(
            if: ProcessInfo.processInfo.environment["DOWNRIGHT_INTERACTIVE_TESTS"] == "1",
            "Needs the display/system focus; run with DOWNRIGHT_INTERACTIVE_TESTS=1"
        )
    }
}
