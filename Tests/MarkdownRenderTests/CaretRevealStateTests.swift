import Foundation
import Testing

@testable import MarkdownRender

/// The caret-reveal state machine in source coordinates: only a local edit
/// arms an object reveal, and it retires when the caret leaves.
@Suite("Caret reveal state")
struct CaretRevealStateTests {
    @Test func aClickWithoutAnEditNeverArmsATypedReveal() {
        var state = CaretRevealState()

        state.retireTypedObjectReveal(caret: 5)

        #expect(state.typedObjectReveal == nil)
        let consumed = state.consumeEdit(intersecting: NSRange(location: 0, length: 10))
        #expect(!consumed)
    }

    @Test func onlyAnEditInsideTheObjectArmsItAndOnlyOnce() {
        var state = CaretRevealState()
        let object = NSRange(location: 0, length: 10)

        state.noteSourceEdit(NSRange(location: 20, length: 1))
        let outside = state.consumeEdit(intersecting: object)
        #expect(!outside)

        state.noteSourceEdit(NSRange(location: 5, length: 1))
        let inside = state.consumeEdit(intersecting: object)
        #expect(inside)
        let again = state.consumeEdit(intersecting: object)
        #expect(!again, "the pending edit is consumed")
    }

    @Test func theTypedRevealLastsUntilTheCaretLeaves() {
        var state = CaretRevealState()
        state.revealTypedObject(NSRange(location: 10, length: 5))

        state.retireTypedObjectReveal(caret: 12)
        #expect(state.typedObjectReveal != nil, "the caret is still inside")

        state.retireTypedObjectReveal(caret: 20)
        #expect(state.typedObjectReveal == nil)

        state.revealTypedObject(NSRange(location: 10, length: 5))
        state.retireTypedObjectReveal(caret: nil)
        #expect(state.typedObjectReveal == nil, "no caret is not inside")
    }

    @Test func theRevealedParagraphCanBeAdvancedAndReset() {
        var state = CaretRevealState()
        state.setRevealedParagraph(NSRange(location: 0, length: 8))
        #expect(state.revealedParagraph == NSRange(location: 0, length: 8))
        state.setRevealedParagraph(NSRange(location: 20, length: 8))
        #expect(state.revealedParagraph == NSRange(location: 20, length: 8))
        state.reset()
        #expect(state == CaretRevealState())
    }
}
