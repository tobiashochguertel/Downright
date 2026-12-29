import Foundation

/// Reads CSL JSON (an array of item objects) and converts each record to the
/// same `CSLItem` model used by the BibTeX reader.
public enum CSLJSONParser {
    public static func parse(_ data: Data) -> [String: CSLItem] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [:] }
        return parse(root: root)
    }

    public static func parse(root: Any) -> [String: CSLItem] {
        var items: [String: CSLItem] = [:]
        let records: [[String: Any]]
        if let array = root as? [Any] {
            records = array.compactMap { $0 as? [String: Any] }
        } else if let dictionary = root as? [String: Any] {
            records = [dictionary]
        } else {
            records = []
        }
        for record in records {
            if let item = CSLItemFactory.make(from: record) {
                items[item.id] = item
            }
        }
        return items
    }
}

enum CSLItemFactory {
    static func make(from record: [String: Any]) -> CSLItem? {
        guard let id = string(record["id"])?.nonEmpty else { return nil }
        var item = CSLItem(id: id, type: string(record["type"]) ?? "document")
        item.title = string(record["title"])
        item.titleShort = string(record["title-short"])
        item.authors = names(record["author"])
        item.editors = names(record["editor"])
        item.translators = names(record["translator"])
        item.containerTitle = string(record["container-title"])
        item.containerTitleShort = string(record["container-title-short"])
        item.collectionTitle = string(record["collection-title"])
        item.publisher = string(record["publisher"])
        item.publisherPlace = string(record["publisher-place"])
        item.volume = scalar(record["volume"])
        item.issue = scalar(record["issue"])
        item.pages = scalar(record["page"])
        item.edition = scalar(record["edition"])
        item.numberOfPages = scalar(record["number-of-pages"])
        item.doi = string(record["DOI"])
        item.url = string(record["URL"])
        item.isbn = string(record["ISBN"])
        item.issn = string(record["ISSN"])
        item.genre = string(record["genre"])
        item.medium = string(record["medium"])
        item.note = string(record["note"])
        item.issued = date(record["issued"])
        item.accessed = date(record["accessed"])

        let named: Set<String> = [
            "id", "type", "title", "title-short", "author", "editor", "translator",
            "container-title", "container-title-short", "collection-title",
            "publisher", "publisher-place", "volume", "issue", "page", "edition",
            "number-of-pages", "DOI", "URL", "ISBN", "ISSN", "genre", "medium",
            "note", "issued", "accessed",
        ]
        for (key, value) in record where !named.contains(key) {
            if let value = scalar(value) { item.extra[key] = value }
        }
        return item
    }

    private static func string(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        if let int = value as? Int { return String(int) }
        if let double = value as? Double { return String(double) }
        return nil
    }

    private static func scalar(_ value: Any?) -> String? {
        if let string = value as? String {
            return string.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let bool = value as? Bool {
            _ = bool
            return nil
        }
        if let int = value as? Int { return String(int) }
        if let double = value as? Double { return String(double) }
        if let number = value as? NSNumber {
            // Booleans are not useful citation fields; keep numbers as text.
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            return number.stringValue
        }
        return nil
    }

    private static func names(_ value: Any?) -> [CitationName] {
        guard let array = value as? [Any] else {
            if let literal = string(value) { return BibTeXParser.parseNames(literal) }
            return []
        }
        return array.compactMap { entry in
            if let literal = entry as? String {
                return CitationName(literal: literal)
            }
            guard let object = entry as? [String: Any] else { return nil }
            let name = CitationName(
                family: string(object["family"]) ?? "",
                given: string(object["given"]) ?? "",
                literal: string(object["literal"]) ?? ""
            )
            return name.isEmpty ? nil : name
        }
    }

    private static func date(_ value: Any?) -> CitationDate? {
        if let literal = value as? String {
            return CitationDate(literal: literal)
        }
        guard let object = value as? [String: Any] else { return nil }
        func integers(_ raw: [Any]) -> [Int] {
            raw.compactMap { value in
                if let number = value as? NSNumber { return number.intValue }
                if let int = value as? Int { return int }
                if let double = value as? Double { return Int(double) }
                if let string = value as? String { return Int(string) }
                return nil
            }
        }
        if let parts = object["date-parts"] as? [Any] {
            if let first = parts.first as? [Any] {
                let values = integers(first)
                let date = CitationDate(
                    year: values.indices.contains(0) ? values[0] : nil,
                    month: values.indices.contains(1) ? values[1] : nil,
                    day: values.indices.contains(2) ? values[2] : nil
                )
                return date.isEmpty ? nil : date
            }
            // Some producers emit a flat `date-parts: [2020, 5]`.
            let values = integers(parts)
            if !values.isEmpty {
                return CitationDate(
                    year: values.indices.contains(0) ? values[0] : nil,
                    month: values.indices.contains(1) ? values[1] : nil,
                    day: values.indices.contains(2) ? values[2] : nil
                )
            }
        }
        if let literal = string(object["literal"]) {
            return CitationDate(literal: literal)
        }
        if let raw = string(object["raw"]) {
            return CitationDate(literal: raw)
        }
        return nil
    }
}
