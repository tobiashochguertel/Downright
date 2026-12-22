import Foundation

/// The caret-reveal bookkeeping that sits beside the display map.
///
/// Everything here is in **source UTF-16 offsets**; `DisplayMap` is what turns
/// them into TextKit coordinates.  Kept as a value type so the state machine can
/// be tested without a text view (ADR 0002: each collaborator owns one
/// coordinate space).
struct CaretRevealState: Equatable {
    /// Paragraph the previous reveal pass applied to.
    private(set) var revealedParagraph: NSRange?
    /// Object whose source a local edit deliberately revealed.  It lasts until
    /// the caret leaves the object.
    private(set) var typedObjectReveal: NSRange?
    /// The local edit waiting to be attributed to an object on the next pass.
    private var pendingEdit: NSRange?

    mutating func setRevealedParagraph(_ paragraph: NSRange?) {
        revealedParagraph = paragraph
    }

    mutating func reset() {
        self = CaretRevealState()
    }

    /// Remembers a local character edit.  Programmatic writes (external
    /// changes, document replacement) never call this, so they cannot arm a
    /// source reveal.
    mutating func noteSourceEdit(_ range: NSRange) {
        pendingEdit = range
    }

    /// Attributes the pending edit to `object` when the two intersect, then
    /// clears it: one edit arms at most one object reveal.
    mutating func consumeEdit(intersecting object: NSRange) -> Bool {
        defer { pendingEdit = nil }
        guard let pendingEdit else { return false }
        return NSIntersectionRange(pendingEdit, object).length > 0
    }

    mutating func clearPendingEdit() {
        pendingEdit = nil
    }

    mutating func revealTypedObject(_ range: NSRange) {
        typedObjectReveal = range
    }

    /// Drops the typed reveal once the caret has left the object.
    mutating func retireTypedObjectReveal(caret: Int?) {
        guard let typedObjectReveal else { return }
        if caret.map({ !typedObjectReveal.contains(offset: $0) }) ?? true {
            self.typedObjectReveal = nil
        }
    }
}
