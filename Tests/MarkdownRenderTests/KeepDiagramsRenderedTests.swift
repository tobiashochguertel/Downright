import AppKit
import Foundation
import MarkdownCore
import Testing

@testable import MarkdownRender

/// The "Keep diagrams rendered" preference: a Mermaid or PlantUML diagram
/// stays an object when the caret enters it, while an edit still reveals the
/// source and Source view remains available.
@Suite("Keep diagrams rendered", .serialized)
@MainActor
struct KeepDiagramsRenderedTests {
    private static let mermaid = """
    Paragraph before.

    ```mermaid
    flowchart LR
        A --> B
    ```

    Paragraph after.
    """

    private static let plantUML = """
    Paragraph before.

    ```puml
    @startuml
    Alice -> Bob: Hello
    @enduml
    ```

    Paragraph after.
    """

    /// (source, a marker strictly inside the fence body)
    private func fixture(_ kind: String) -> (String, String) {
        kind == "mermaid" ? (Self.mermaid, "flowchart LR") : (Self.plantUML, "@startuml")
    }

    private func makeView(_ source: String, keepDiagramsRendered: Bool) -> MarkdownTextView {
        let storage = NSTextStorage(string: source)
        let view = MarkdownTextView(
            frame: NSRect(x: 0, y: 0, width: 640, height: 400),
            storage: storage
        )
        view.plantUMLRenderer = FixedDiagramRenderer()
        view.configuration = MarkdownRenderConfiguration(
            keepDiagramsRendered: keepDiagramsRendered
        )
        view.update(document: MarkdownParser.parse(source), dirty: .wholesale)
        return view
    }

    private func caretInsideDiagram(_ view: MarkdownTextView, in source: String, marker: String) {
        let start = (source as NSString).range(of: marker).location
        view.setSourceSelectedRanges([NSRange(location: start, length: 0)])
        view.handleSelectionChanged(allowTypewriterScrolling: false)
    }

    @Test(arguments: ["mermaid", "plantuml"])
    func clickingInsideADiagramKeepsItRendered(kind: String) {
        let (source, marker) = fixture(kind)
        let view = makeView(source, keepDiagramsRendered: true)

        caretInsideDiagram(view, in: source, marker: marker)

        #expect(view.fragmentContext.caretRevealedObject == nil)
    }

    @Test(arguments: ["mermaid", "plantuml"])
    func theDefaultStillRevealsTheDiagramForEditing(kind: String) {
        let (source, marker) = fixture(kind)
        let view = makeView(source, keepDiagramsRendered: false)

        caretInsideDiagram(view, in: source, marker: marker)

        #expect(view.fragmentContext.caretRevealedObject != nil,
                "the editable default still shows the source")
    }

    @Test(arguments: ["mermaid", "plantuml"])
    func turningTheSettingOnSnapsARevealedDiagramBack(kind: String) {
        let (source, marker) = fixture(kind)
        let view = makeView(source, keepDiagramsRendered: false)
        caretInsideDiagram(view, in: source, marker: marker)
        #expect(view.fragmentContext.caretRevealedObject != nil)

        var configuration = view.configuration
        configuration.keepDiagramsRendered = true
        view.configuration = configuration

        #expect(view.fragmentContext.caretRevealedObject == nil,
                "the caret did not move; the setting did")
    }

    @Test(arguments: ["mermaid", "plantuml"])
    func turningTheSettingOffRestoresTheReveal(kind: String) {
        let (source, marker) = fixture(kind)
        let view = makeView(source, keepDiagramsRendered: true)
        caretInsideDiagram(view, in: source, marker: marker)
        #expect(view.fragmentContext.caretRevealedObject == nil)

        var configuration = view.configuration
        configuration.keepDiagramsRendered = false
        view.configuration = configuration

        #expect(view.fragmentContext.caretRevealedObject != nil)
    }

    @Test(arguments: ["mermaid", "plantuml"])
    func selectingTextInsideADiagramKeepsItRenderedAndSelectable(kind: String) {
        let (source, _) = fixture(kind)
        let view = makeView(source, keepDiagramsRendered: true)
        let body = kind == "mermaid" ? "flowchart" : "@startuml"
        let selection = (source as NSString).range(of: body)

        view.setSourceSelectedRanges([selection])
        view.handleSelectionChanged(allowTypewriterScrolling: false)

        #expect(view.fragmentContext.caretRevealedObject == nil)
        #expect(view.sourceSelectedRange == selection, "selection still selects")
        #expect((view.textStorage?.string ?? "") == source, "selection never changes a byte")
    }

    @Test(arguments: ["mermaid", "plantuml"])
    func typingInsideADiagramRevealsItsSource(kind: String) {
        let (source, marker) = fixture(kind)
        let view = makeView(source, keepDiagramsRendered: true)
        caretInsideDiagram(view, in: source, marker: marker)
        #expect(view.fragmentContext.caretRevealedObject == nil)
        let editOffset = (source as NSString).range(of: marker).location + 1

        #expect(view.performSourceEdit(
            range: NSRange(location: editOffset, length: 0),
            replacement: " "
        ))
        // The app reparses and updates the surface from its delegate; do the
        // same here so the diagram payload describes the edited buffer.
        let edited = view.textStorage?.string ?? ""
        view.update(document: MarkdownParser.parse(edited), dirty: .wholesale)
        view.handleSelectionChanged(allowTypewriterScrolling: false)

        #expect(view.fragmentContext.caretRevealedObject != nil,
                "an edit proves intent to change the diagram")
        #expect(edited.count == source.count + 1)
    }

    @Test func sourceFocusStillWorksWhileDiagramsStayRendered() {
        let view = makeView(Self.mermaid, keepDiagramsRendered: true)

        view.focusEntireSource()
        #expect(view.mode == .source)
        #expect(view.isEditable)

        view.clearSourceFocus()
        #expect(view.mode == .live)
    }
}

private final class FixedDiagramRenderer: PlantUMLRendering {
    func cachedImage(source: String, dark: Bool) -> NSImage? {
        NSImage(size: NSSize(width: 100, height: 80))
    }

    func hasFailed(source: String, dark: Bool) -> Bool { false }
    func render(source: String, dark: Bool, completion: @escaping @MainActor () -> Void) {}
}
