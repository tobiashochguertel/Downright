import AppKit
import Foundation
import MarkdownCore
@testable import MarkdownRender
import Testing
@testable import DownrightApp

@Suite("Citations setting", .serialized)
@MainActor
struct CitationsSettingTests {
    private func makeFixture() throws -> (directory: URL, document: URL) {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("citations-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bibliography = """
        @article{doe2020,
          author = {Doe, Jane},
          title = {A Great Study},
          journal = {Journal of Tests},
          year = {2020},
          volume = {12},
          pages = {33--35}
        }
        """
        try bibliography.write(
            to: directory.appendingPathComponent("references.bib"),
            atomically: true, encoding: .utf8
        )
        let document = directory.appendingPathComponent("thesis.md")
        try """
        ---
        bibliography: references.bib
        ---

        # Thesis

        A claim [@doe2020].
        """.write(to: document, atomically: true, encoding: .utf8)
        return (directory, document)
    }

    @Test func preferenceDefaultsOffAndRoundTrips() throws {
        let defaults = try JSONDecoder().decode(Preferences.Values.self, from: Data("{}".utf8))
        #expect(defaults.renderCitations == false)

        var values = Preferences.Values()
        values.renderCitations = true
        let decoded = try JSONDecoder().decode(Preferences.Values.self, from: JSONEncoder().encode(values))
        #expect(decoded.renderCitations)
    }

    @Test func editorPaneOffersTheOptInToggle() {
        let title = L10n.tr("Render citations and bibliography")
        let found = PreferencesForms.editor().contains { row in
            if case .toggle(let rowTitle, _, _, _) = row { return rowTitle == title }
            return false
        }
        #expect(found)
    }

    @Test func loaderResolvesDocumentLocalBibliographyAndRejectsTraversal() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let source = try String(contentsOf: fixture.document, encoding: .utf8)
        let parsed = MarkdownParser.parse(source)
        let loader = CitationLibraryLoader()
        let resolution = try #require(loader.resolution(for: parsed, documentURL: fixture.document))
        #expect(resolution.groups.map(\.displayText) == ["[1]"])
        #expect(resolution.entries.first?.text.contains("A Great Study") == true)

        let outside = fixture.directory.deletingLastPathComponent()
            .appendingPathComponent("outside-\(UUID().uuidString).bib")
        try "@book{x, title={Secret}}".write(to: outside, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: outside) }
        let hostile = MarkdownParser.parse("""
        ---
        bibliography: ../\(outside.lastPathComponent)
        ---

        [@x]
        """)
        #expect(loader.resolution(for: hostile, documentURL: fixture.document) == nil)
    }

    @Test func settingReachesEveryPaneAppliesLiveAndControlsExport() throws {
        let previous = Preferences.shared.values
        defer { Preferences.shared.update { $0 = previous } }
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        Preferences.shared.update { $0.renderCitations = false }
        let controller = DocumentWindowController()
        defer { controller.close() }
        try controller.open(fixture.document, mode: .live)
        #expect(controller.primaryContainer.textView.citationResolution == nil)
        #expect(!controller.exporter(forPrint: false).html().contains("class=\"references\""))
        #expect(controller.exporter(forPrint: false).html().contains("[@doe2020]"))

        Preferences.shared.update { $0.renderCitations = true }
        let resolution = try #require(controller.primaryContainer.textView.citationResolution)
        #expect(resolution.groups.first?.displayText == "[1]")
        controller.toggleSplitView()
        #expect(controller.splitContainer?.textView.citationResolution == resolution)
        controller.primaryContainer.textView.resizeToFitContent()
        #expect(!controller.primaryContainer.textView.citationFooterIsHiddenForTesting)
        #expect(controller.primaryContainer.textView.citationFooterFrameForTesting.height > 0)
        let html = controller.exporter(forPrint: false).html()
        #expect(html.contains("<a class=\"citation\" href=\"#ref-doe2020\">[1]</a>"))
        #expect(html.contains("class=\"references\""))
        #expect(html.contains("A Great Study"))

        Preferences.shared.update { $0.renderCitations = false }
        #expect(controller.primaryContainer.textView.citationResolution == nil)
        #expect(controller.splitContainer?.textView.citationResolution == nil)
        let offHTML = controller.exporter(forPrint: false).html()
        #expect(!offHTML.contains("class=\"references\""))
        #expect(offHTML.contains("[@doe2020]"))
    }

    @Test func numericCSLStyleFileControlsNumberFormat() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let style = """
        <style class="in-text">
          <citation><layout prefix="(" suffix=")" delimiter=", "><text variable="citation-number"/></layout></citation>
          <bibliography>
            <layout suffix=".">
              <text variable="citation-number" prefix="(" suffix=") "/>
              <text variable="title"/>
            </layout>
          </bibliography>
        </style>
        """
        try style.write(
            to: fixture.directory.appendingPathComponent("vancouver.csl"),
            atomically: true, encoding: .utf8
        )
        let original = try String(contentsOf: fixture.document, encoding: .utf8)
        let updated = original.replacingOccurrences(
            of: "bibliography: references.bib",
            with: "bibliography: references.bib\ncsl: vancouver.csl"
        )
        try updated.write(to: fixture.document, atomically: true, encoding: .utf8)
        let loader = CitationLibraryLoader()
        let resolution = try #require(loader.resolution(
            for: MarkdownParser.parse(updated), documentURL: fixture.document
        ))
        #expect(resolution.groups.first?.displayText == "(1)")
        #expect(resolution.entries.first?.text == "(1) A Great Study.")
    }
}
