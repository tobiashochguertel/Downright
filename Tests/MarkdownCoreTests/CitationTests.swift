import Foundation
import Testing
@testable import MarkdownCore

@Suite("Citations")
struct CitationTests {
    private func occurrences(_ source: String) -> [CitationProcessor.Occurrence] {
        CitationProcessor.citations(in: MarkdownParser.parse(source))
    }

    @Test func scannerReadsPandocCitationGroups() throws {
        let source = """
        Text [@doe2020] and [see @smith2021, p. 33; -@jones2019].
        Ignore `[@code]`, [[@wiki]], foo@example.com, and \\[@escaped].
        """
        let found = occurrences(source)
        #expect(found.count == 2)
        let first = try #require(found.first)
        #expect(first.group.items.count == 1)
        #expect(first.group.items[0].key == "doe2020")
        let second = try #require(found.last)
        #expect(second.group.items.count == 2)
        #expect(second.group.items[0].key == "smith2021")
        #expect(second.group.items[0].prefix == "see")
        #expect(second.group.items[0].locator == "p. 33")
        #expect(second.group.items[1].key == "jones2019")
        #expect(second.group.items[1].suppressAuthor)
    }

    @Test func bibTeXReaderMapsCommonFieldsAndTeX() throws {
        let source = """
        @article{doe2020,
          author = {Doe, Jane and Smith, John},
          title = {A {Great} Study of {\\"O}res},
          journal = {Journal of Tests},
          year = {2020},
          month = mar,
          volume = {12},
          number = {3},
          pages = {33--35},
          doi = {10.1000/xyz}
        }
        @book{smith2021, author = {Smith, John}, title = {A Book},
          publisher = {Press}, address = {Berlin}, year = 2021}
        """
        let items = BibTeXParser.parse(source)
        let article = try #require(items["doe2020"])
        #expect(article.type == "article-journal")
        #expect(article.title == "A Great Study of Öres")
        #expect(article.containerTitle == "Journal of Tests")
        #expect(article.authors.map(\.family) == ["Doe", "Smith"])
        #expect(article.authors.first?.given == "Jane")
        #expect(article.volume == "12")
        #expect(article.issue == "3")
        #expect(article.pages == "33–35")
        #expect(article.doi == "10.1000/xyz")
        #expect(article.issued?.year == 2020)
        #expect(article.issued?.month == 3)
        let book = try #require(items["smith2021"])
        #expect(book.type == "book")
        #expect(book.publisher == "Press")
        #expect(book.publisherPlace == "Berlin")
    }

    @Test func cslJSONReaderKeepsCreatorsDatesAndExtraFields() throws {
        let json = """
        [
          {
            "id": "smith2021",
            "type": "article-journal",
            "title": "Linked Citations",
            "author": [{"family": "Smith", "given": "John"}],
            "container-title": "Proceedings",
            "issued": {"date-parts": [[2021, 5, 4]]},
            "DOI": "10.1/linked",
            "language": "en"
          }
        ]
        """
        let items = CSLJSONParser.parse(Data(json.utf8))
        let item = try #require(items["smith2021"])
        #expect(item.title == "Linked Citations")
        #expect(item.authors.first?.family == "Smith")
        #expect(item.issued?.year == 2021)
        #expect(item.issued?.month == 5)
        #expect(item.issued?.day == 4)
        #expect(item.doi == "10.1/linked")
        #expect(item.extra["language"] == "en")
    }

    @Test func cslYAMLReaderHandlesNestedListsAndMaps() throws {
        let yaml = """
        - id: yaml2022
          type: book
          title: "YAML References"
          author:
            - family: Example
              given: Ada
          issued:
            date-parts:
              - [2022, 7]
          publisher: Local Press
        """
        let items = CSLYAMLParser.parse(yaml)
        let item = try #require(items["yaml2022"])
        #expect(item.type == "book")
        #expect(item.title == "YAML References")
        #expect(item.authors.first?.family == "Example")
        #expect(item.authors.first?.given == "Ada")
        #expect(item.issued?.year == 2022)
        #expect(item.issued?.month == 7)
        #expect(item.publisher == "Local Press")
    }

    @Test func processorNumbersInFirstAppearanceOrderAndRendersStyle() throws {
        let items = [
            "doe2020": CSLItem(id: "doe2020", type: "article-journal", title: "First Work",
                               authors: [CitationName(family: "Doe", given: "Jane")],
                               issued: CitationDate(year: 2020)),
            "smith2021": CSLItem(id: "smith2021", type: "book", title: "Second Work",
                                 authors: [CitationName(family: "Smith", given: "John")],
                                 issued: CitationDate(year: 2021)),
        ]
        let xml = """
        <style class="in-text">
          <citation>
            <layout prefix="(" suffix=")" delimiter="; ">
              <text variable="citation-number"/>
            </layout>
          </citation>
          <bibliography>
            <layout suffix=".">
              <text variable="citation-number" prefix="[" suffix="] "/>
              <names variable="author" suffix=" "><name name-as-sort-order="all" initialize-with=". " delimiter=", " and="text"/></names>
              <group delimiter=". ">
                <text variable="title"/>
                <date variable="issued"><date-part name="year"/></date>
              </group>
            </layout>
          </bibliography>
        </style>
        """
        let style = try #require(CSLStyle.parse(xml: xml))
        let library = CitationLibrary(items: items, style: style)
        let doc = MarkdownParser.parse("Start [@smith2021], then [@doe2020; @missing] and again [@smith2021].\n")
        let resolution = CitationProcessor.resolve(document: doc, library: library)

        #expect(resolution.groups.map(\.displayText) == ["(1)", "(2; ?)", "(1)"])
        #expect(resolution.entries.map(\.key) == ["smith2021", "doe2020"])
        #expect(resolution.entries[0].text == "[1] Smith, J. Second Work. 2021.",
                "got: \(resolution.entries[0].text)")
        #expect(resolution.entries[1].text == "[2] Doe, J. First Work. 2020.",
                "got: \(resolution.entries[1].text)")
        #expect(resolution.groups[1].missingKeys == ["missing"])
        #expect(resolution.warnings.contains("Missing citation: missing"))
        #expect(resolution.groups[0].tooltip.contains("Second Work"))
    }

    @Test func builtInStyleRendersAuthorTitleAndJournalNumericReference() throws {
        let item = CSLItem(
            id: "doe2020", type: "article-journal", title: "A Great Study",
            authors: [CitationName(family: "Doe", given: "Jane")],
            containerTitle: "Journal of Tests", volume: "12", issue: "3",
            pages: "33–35", doi: "10.1000/xyz", issued: CitationDate(year: 2020)
        )
        let library = CitationLibrary(items: ["doe2020": item], style: .builtIn)
        let doc = MarkdownParser.parse("Cite [@doe2020].\n")
        let resolution = CitationProcessor.resolve(document: doc, library: library)
        let display = try #require(resolution.groups.first)
        #expect(display.displayText == "[1]")
        let entry = try #require(resolution.entries.first)
        #expect(entry.text.contains("[1] Doe, J."))
        #expect(entry.text.contains("A Great Study"))
        #expect(entry.text.contains("Journal of Tests"))
        #expect(entry.text.contains("vol. 12"))
        #expect(entry.text.contains("no. 3"))
        #expect(entry.text.contains("pp. 33–35"))
        #expect(entry.text.contains("2020"))
        #expect(entry.text.contains("doi:10.1000/xyz"))
    }

    @Test func groupedBracketLayoutProducesBracketedItemCitations() throws {
        let xml = """
        <style class="in-text">
          <citation>
            <layout delimiter=", ">
              <group prefix="[" suffix="]" delimiter=", ">
                <text variable="citation-number"/>
              </group>
            </layout>
          </citation>
          <bibliography>
            <layout><text variable="citation-number" prefix="[" suffix="] "/><text variable="title"/></layout>
          </bibliography>
        </style>
        """
        let style = try #require(CSLStyle.parse(xml: xml))
        let items = [
            "a": CSLItem(id: "a", title: "Alpha"),
            "b": CSLItem(id: "b", title: "Beta"),
        ]
        let library = CitationLibrary(items: items, style: style)
        let doc = MarkdownParser.parse("One [@a] and two [@a; @b].\n")
        let resolution = CitationProcessor.resolve(document: doc, library: library)
        #expect(style.citationNumberLayout?.itemPrefix == "[")
        #expect(style.citationNumberLayout?.itemSuffix == "]")
        #expect(resolution.groups.map(\.displayText) == ["[1]", "[1], [2]"])
        #expect(resolution.entries[0].text == "[1] Alpha")
        #expect(resolution.entries[1].text == "[2] Beta")
    }

    @Test func locatorAndPrefixStayVisibleInNumericCitation() throws {
        let item = CSLItem(id: "doe2020", title: "Work")
        let library = CitationLibrary(items: ["doe2020": item], style: .builtIn)
        let doc = MarkdownParser.parse("See [see @doe2020, p. 33].\n")
        let resolution = CitationProcessor.resolve(document: doc, library: library)
        #expect(resolution.groups.first?.displayText == "[see 1, p. 33]")
    }
}
