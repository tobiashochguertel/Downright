import Foundation

/// A person or organisation in a CSL name list.
public struct CitationName: Sendable, Equatable {
    public var family: String
    public var given: String
    public var literal: String

    public init(family: String = "", given: String = "", literal: String = "") {
        self.family = family
        self.given = given
        self.literal = literal
    }

    public var isEmpty: Bool {
        literal.isEmpty && family.isEmpty && given.isEmpty
    }

    /// Family-first display for a narrative sentence or an alphabetised list.
    public var sortedDisplay: String {
        if !literal.isEmpty { return literal }
        if given.isEmpty { return family }
        if family.isEmpty { return given }
        return "\(family), \(given)"
    }

    /// Initials for the `initialize-with` name option, preserving hyphens.
    public static func initialize(_ given: String, with separator: String) -> String {
        let trimmed = given.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let parts = trimmed.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "\u{00A0}" })
        return parts.map { part -> String in
            let pieces = part.split(separator: "-", omittingEmptySubsequences: true)
            let initials = pieces.compactMap { $0.first }.map { String($0).uppercased() }
            let joined = initials.joined(separator: "-") + separator
            return joined.trimmingCharacters(in: .whitespaces)
        }.joined(separator: " ")
    }
}

/// A CSL date. Year is the only required part; styles may render any subset.
public struct CitationDate: Sendable, Equatable {
    public var year: Int?
    public var month: Int?
    public var day: Int?
    public var literal: String?

    public init(year: Int? = nil, month: Int? = nil, day: Int? = nil, literal: String? = nil) {
        self.year = year
        self.month = month
        self.day = day
        self.literal = literal
    }

    public var isEmpty: Bool {
        (year == nil && literal == nil)
    }
}

/// One bibliography record. The common CSL JSON fields have named properties;
/// `extra` keeps any additional scalar fields a supplied CSL style may call.
public struct CSLItem: Sendable, Equatable {
    public var id: String
    public var type: String
    public var title: String?
    public var titleShort: String?
    public var authors: [CitationName]
    public var editors: [CitationName]
    public var translators: [CitationName]
    public var containerTitle: String?
    public var containerTitleShort: String?
    public var collectionTitle: String?
    public var publisher: String?
    public var publisherPlace: String?
    public var volume: String?
    public var issue: String?
    public var pages: String?
    public var edition: String?
    public var numberOfPages: String?
    public var doi: String?
    public var url: String?
    public var isbn: String?
    public var issn: String?
    public var genre: String?
    public var medium: String?
    public var note: String?
    public var issued: CitationDate?
    public var accessed: CitationDate?
    public var extra: [String: String]

    public init(
        id: String,
        type: String = "document",
        title: String? = nil,
        titleShort: String? = nil,
        authors: [CitationName] = [],
        editors: [CitationName] = [],
        translators: [CitationName] = [],
        containerTitle: String? = nil,
        containerTitleShort: String? = nil,
        collectionTitle: String? = nil,
        publisher: String? = nil,
        publisherPlace: String? = nil,
        volume: String? = nil,
        issue: String? = nil,
        pages: String? = nil,
        edition: String? = nil,
        numberOfPages: String? = nil,
        doi: String? = nil,
        url: String? = nil,
        isbn: String? = nil,
        issn: String? = nil,
        genre: String? = nil,
        medium: String? = nil,
        note: String? = nil,
        issued: CitationDate? = nil,
        accessed: CitationDate? = nil,
        extra: [String: String] = [:]
    ) {
        self.id = id
        self.type = type
        self.title = title
        self.titleShort = titleShort
        self.authors = authors
        self.editors = editors
        self.translators = translators
        self.containerTitle = containerTitle
        self.containerTitleShort = containerTitleShort
        self.collectionTitle = collectionTitle
        self.publisher = publisher
        self.publisherPlace = publisherPlace
        self.volume = volume
        self.issue = issue
        self.pages = pages
        self.edition = edition
        self.numberOfPages = numberOfPages
        self.doi = doi
        self.url = url
        self.isbn = isbn
        self.issn = issn
        self.genre = genre
        self.medium = medium
        self.note = note
        self.issued = issued
        self.accessed = accessed
        self.extra = extra
    }

    public func stringValue(for variable: String) -> String? {
        switch variable.lowercased() {
        case "id": return id
        case "type": return type
        case "title":
            return title.nonEmpty
        case "title-short":
            return (titleShort.nonEmpty ?? title.nonEmpty)
        case "container-title":
            return containerTitle.nonEmpty
        case "container-title-short":
            return (containerTitleShort.nonEmpty ?? containerTitle.nonEmpty)
        case "collection-title", "series":
            return collectionTitle.nonEmpty
        case "publisher":
            return publisher.nonEmpty
        case "publisher-place", "address":
            return publisherPlace.nonEmpty
        case "volume":
            return volume.nonEmpty
        case "issue":
            return issue.nonEmpty
        case "number":
            return extra["number"]?.nonEmpty
        case "page", "pages":
            return pages.nonEmpty
        case "edition":
            return edition.nonEmpty
        case "number-of-pages":
            return numberOfPages.nonEmpty
        case "doi":
            return doi.nonEmpty
        case "url":
            return url.nonEmpty
        case "isbn":
            return isbn.nonEmpty
        case "issn":
            return issn.nonEmpty
        case "genre":
            return genre.nonEmpty
        case "medium":
            return medium.nonEmpty
        case "note":
            return note.nonEmpty
        case "author", "editor", "translator":
            return names(for: variable).map(\.sortedDisplay).joined(separator: "; ").nonEmpty
        case "issued-year":
            return issued?.year.map(String.init)
        default:
            return extra[variable]?.nonEmpty ?? extra[variable.lowercased()]?.nonEmpty
        }
    }

    public func names(for variable: String) -> [CitationName] {
        switch variable.lowercased() {
        case "author": return authors.filter { !$0.isEmpty }
        case "editor": return editors.filter { !$0.isEmpty }
        case "translator": return translators.filter { !$0.isEmpty }
        default: return []
        }
    }

    public func dateValue(for variable: String) -> CitationDate? {
        switch variable.lowercased() {
        case "issued": return issued
        case "accessed": return accessed
        default: return nil
        }
    }

    public var hasContributors: Bool {
        !authors.isEmpty || !editors.isEmpty || !translators.isEmpty
    }
}

extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

extension Optional where Wrapped == String {
    var nonEmpty: String? {
        flatMap(\.nonEmpty)
    }
}

/// The parsed style and bibliography a document can resolve citations from.
public struct CitationLibrary: Sendable, Equatable {
    public var items: [String: CSLItem]
    public var style: CSLStyle
    public var warnings: [String]

    public init(items: [String: CSLItem], style: CSLStyle, warnings: [String] = []) {
        self.items = items
        self.style = style
        self.warnings = warnings
    }
}

public struct CitationGroupDisplay: Sendable, Equatable {
    public var range: NSRange
    public var keys: [String]
    public var displayText: String
    public var tooltip: String
    public var missingKeys: [String]

    public init(range: NSRange, keys: [String], displayText: String, tooltip: String, missingKeys: [String]) {
        self.range = range
        self.keys = keys
        self.displayText = displayText
        self.tooltip = tooltip
        self.missingKeys = missingKeys
    }
}

public struct BibliographyEntry: Sendable, Equatable {
    public var key: String
    public var number: Int
    public var text: String

    public init(key: String, number: Int, text: String) {
        self.key = key
        self.number = number
        self.text = text
    }
}

/// The resolved, display-ready form of one document's citations. Built from
/// the parsed source and a library; source bytes are never involved.
public struct CitationResolution: Sendable, Equatable {
    public var groups: [CitationGroupDisplay]
    public var entries: [BibliographyEntry]
    public var keyToNumber: [String: Int]
    public var warnings: [String]

    public init(
        groups: [CitationGroupDisplay] = [],
        entries: [BibliographyEntry] = [],
        keyToNumber: [String: Int] = [:],
        warnings: [String] = []
    ) {
        self.groups = groups
        self.entries = entries
        self.keyToNumber = keyToNumber
        self.warnings = warnings
    }

    public var isEmpty: Bool {
        groups.isEmpty && entries.isEmpty
    }

    public var hasRenderedContent: Bool {
        !groups.isEmpty || !entries.isEmpty
    }

    public func group(atSourceRange range: NSRange) -> CitationGroupDisplay? {
        groups.first { $0.range == range }
    }

    public func entry(forKey key: String) -> BibliographyEntry? {
        entries.first { $0.key == key }
    }

    public func tooltip(forKeys keys: [String]) -> String? {
        var lines: [String] = []
        for key in keys {
            if let entry = entry(forKey: key) {
                lines.append(entry.text)
            } else {
                lines.append("Missing citation: \(key)")
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}
