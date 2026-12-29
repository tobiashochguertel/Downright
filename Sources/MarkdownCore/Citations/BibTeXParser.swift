import Foundation

/// Minimal, bounded BibTeX reader for the fields thesis citations use.
/// Unknown entries and malformed fields are skipped rather than failing the
/// whole bibliography; the syntax is treated as data, never executed.
public enum BibTeXParser {
    public static func parse(_ source: String) -> [String: CSLItem] {
        var reader = Reader(source: source)
        var macros: [String: String] = [:]
        var items: [String: CSLItem] = [:]
        while let entry = reader.nextEntry() {
            switch entry.type.lowercased() {
            case "comment", "preamble":
                continue
            case "string":
                for (name, value) in entry.fields {
                    macros[name.lowercased()] = value
                }
            default:
                guard let key = entry.key.nonEmpty else { continue }
                let resolved = entry.fields.mapValues { resolveMacros($0, macros: macros) }
                items[key] = makeItem(key: key, type: entry.type, fields: resolved)
            }
        }
        return items
    }

    private static func resolveMacros(_ value: String, macros: [String: String]) -> String {
        macros[value.lowercased()] ?? value
    }

    private struct Entry {
        var type: String
        var key: String
        var fields: [String: String]
    }

    private struct Reader {
        let characters: [Character]
        var index = 0

        init(source: String) {
            characters = Array(source)
        }

        mutating func nextEntry() -> Entry? {
            while index < characters.count {
                if characters[index] == "%" {
                    skipLine()
                    continue
                }
                if characters[index] == "@" {
                    index += 1
                    return readEntry()
                }
                index += 1
            }
            return nil
        }

        mutating func skipLine() {
            while index < characters.count, characters[index] != "\n" { index += 1 }
        }

        mutating func skipWhitespace() {
            while index < characters.count, characters[index].isWhitespace { index += 1 }
        }

        mutating func readIdentifier() -> String {
            skipWhitespace()
            var out = ""
            while index < characters.count, characters[index].isLetter || characters[index].isNumber || characters[index] == "_" || characters[index] == "-" {
                out.append(characters[index])
                index += 1
            }
            return out
        }

        mutating func readEntry() -> Entry {
            let type = readIdentifier()
            skipWhitespace()
            guard index < characters.count, characters[index] == "{" || characters[index] == "(" else {
                return Entry(type: type, key: "", fields: [:])
            }
            let opener = characters[index]
            let closer: Character = opener == "{" ? "}" : ")"
            index += 1
            if type.lowercased() == "comment" || type.lowercased() == "preamble" {
                skipBalanced(opener: opener, closer: closer)
                return Entry(type: type, key: "", fields: [:])
            }
            skipWhitespace()
            var key = ""
            if type.lowercased() != "string" {
                while index < characters.count, characters[index] != ",", characters[index] != closer {
                    key.append(characters[index])
                    index += 1
                }
                if index < characters.count, characters[index] == "," { index += 1 }
            }
            var fields: [String: String] = [:]
            while index < characters.count {
                skipWhitespace()
                if index >= characters.count { break }
                if characters[index] == "," { index += 1; continue }
                if characters[index] == closer { index += 1; break }
                if characters[index] == "%" { skipLine(); continue }
                let name = readIdentifier()
                if name.isEmpty {
                    index += 1
                    continue
                }
                skipWhitespace()
                guard index < characters.count, characters[index] == "=" else {
                    // Recover to the next comma or entry end.
                    while index < characters.count, characters[index] != ",", characters[index] != closer { index += 1 }
                    continue
                }
                index += 1
                let value = readValue()
                fields[name.lowercased()] = value
            }
            return Entry(type: type, key: key.trimmingCharacters(in: .whitespacesAndNewlines), fields: fields)
        }

        mutating func readValue() -> String {
            skipWhitespace()
            var value = ""
            while index < characters.count {
                skipWhitespace()
                guard index < characters.count else { break }
                let ch = characters[index]
                if ch == "{" {
                    index += 1
                    value += readBraced()
                } else if ch == "\"" {
                    index += 1
                    value += readQuoted()
                } else if ch == "#" {
                    index += 1
                    continue
                } else if ch == "," || ch == "}" || ch == ")" {
                    break
                } else {
                    var token = ""
                    while index < characters.count, characters[index] != ",", characters[index] != "}", characters[index] != ")", characters[index] != "#", !characters[index].isWhitespace {
                        token.append(characters[index])
                        index += 1
                    }
                    value += token
                }
                skipWhitespace()
                if index < characters.count, characters[index] == "#" {
                    index += 1
                    continue
                }
                break
            }
            return value
        }

        mutating func readBraced() -> String {
            var depth = 1
            var out = ""
            while index < characters.count, depth > 0 {
                let ch = characters[index]
                index += 1
                if ch == "{" {
                    depth += 1
                    if depth > 1 { out.append(ch) }
                } else if ch == "}" {
                    depth -= 1
                    if depth > 0 { out.append(ch) }
                } else {
                    out.append(ch)
                }
            }
            return out
        }

        mutating func readQuoted() -> String {
            var out = ""
            var depth = 0
            while index < characters.count {
                let ch = characters[index]
                index += 1
                if ch == "{" { depth += 1; out.append(ch); continue }
                if ch == "}" { depth = max(0, depth - 1); out.append(ch); continue }
                if ch == "\"", depth == 0 { break }
                out.append(ch)
            }
            return out
        }

        mutating func skipBalanced(opener: Character, closer: Character) {
            var depth = 1
            while index < characters.count, depth > 0 {
                let ch = characters[index]
                index += 1
                if ch == opener { depth += 1 }
                else if ch == closer { depth -= 1 }
            }
        }
    }

    private static func makeItem(key: String, type: String, fields: [String: String]) -> CSLItem {
        let lower = type.lowercased()
        var item = CSLItem(id: key, type: cslType(for: lower))
        item.title = clean(fields["title"])
        item.containerTitle = clean(fields["journal"] ?? fields["journaltitle"] ?? fields["booktitle"] ?? fields["series"])
        item.collectionTitle = clean(fields["series"])
        item.publisher = clean(fields["publisher"] ?? fields["school"] ?? fields["institution"] ?? fields["organization"])
        item.publisherPlace = clean(fields["address"] ?? fields["location"])
        item.volume = clean(fields["volume"])
        let numberField = clean(fields["number"] ?? fields["issue"])
        let numberIsIssue = ["article", "inproceedings", "conference", "incollection", "inbook"].contains(lower)
        item.issue = numberIsIssue ? numberField : nil
        item.pages = clean(fields["pages"]).map(normalizePages)
        item.edition = clean(fields["edition"])
        item.numberOfPages = clean(fields["numpages"] ?? fields["pagecount"])
        item.doi = clean(fields["doi"])
        item.url = clean(fields["url"])
        item.isbn = clean(fields["isbn"])
        item.issn = clean(fields["issn"])
        item.genre = clean(fields["type"] ?? fields["genre"])
        item.note = clean(fields["note"] ?? fields["howpublished"])
        item.authors = parseNames(fields["author"] ?? "")
        item.editors = parseNames(fields["editor"] ?? "")
        item.translators = parseNames(fields["translator"] ?? "")
        item.issued = parseDate(year: fields["year"], month: fields["month"], date: fields["date"])
        if lower == "phdthesis" { item.genre = item.genre ?? "PhD thesis" }
        if lower == "mastersthesis" { item.genre = item.genre ?? "Master's thesis" }
        for (field, value) in fields where field != "author" && field != "editor" && field != "translator" {
            if numberIsIssue, field == "number" || field == "issue" { continue }
            if let cleaned = clean(value), item.extra[field] == nil {
                item.extra[field] = cleaned
            }
        }
        return item
    }

    private static func cslType(for bibType: String) -> String {
        switch bibType {
        case "article": return "article-journal"
        case "inproceedings", "conference": return "paper-conference"
        case "incollection", "inbook": return "chapter"
        case "book", "booklet": return "book"
        case "phdthesis", "mastersthesis", "thesis": return "thesis"
        case "techreport", "report": return "report"
        case "misc", "online", "electronic", "www": return "webpage"
        case "patent": return "patent"
        case "unpublished": return "manuscript"
        default: return "article"
        }
    }

    private static func normalizePages(_ value: String) -> String {
        value.replacingOccurrences(of: "--", with: "–")
            .replacingOccurrences(of: "-", with: "–")
    }

    private static func parseDate(year: String?, month: String?, date: String?) -> CitationDate? {
        var result = CitationDate()
        if let date = clean(date) {
            let parts = date.split(whereSeparator: { $0 == "-" || $0 == "/" || $0 == "." }).map(String.init)
            if let first = parts.first, let y = Int(first) { result.year = y }
            if parts.count > 1, let m = Int(parts[1]) { result.month = m }
            if parts.count > 2, let d = Int(parts[2]) { result.day = d }
            if result.year == nil { result.literal = date }
        }
        if result.year == nil, let year = clean(year) {
            let digits = year.filter(\.isNumber)
            result.year = Int(digits)
            if result.year == nil { result.literal = year }
        }
        if result.month == nil, let month = clean(month) {
            result.month = monthNumber(month)
        }
        return result.isEmpty ? nil : result
    }

    private static func monthNumber(_ raw: String) -> Int? {
        let token = raw.lowercased().prefix(3)
        let months = ["jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
                      "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12]
        if let name = months.first(where: { $0.key == token }) { return name.value }
        return Int(raw)
    }

    static func parseNames(_ raw: String) -> [CitationName] {
        let pieces = splitNames(raw)
        return pieces.compactMap { piece -> CitationName? in
            let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            // A fully braced name is an organisation literal. Keep the outer
            // braces through splitting so `and` inside the name is protected.
            if isFullyBraced(trimmed) {
                let inner = String(trimmed.dropFirst().dropLast())
                guard let literal = clean(inner) else { return nil }
                return CitationName(literal: literal)
            }
            guard let cleaned = clean(trimmed), !cleaned.isEmpty else { return nil }
            if let comma = cleaned.firstIndex(of: ",") {
                let family = cleaned[..<comma].trimmingCharacters(in: .whitespacesAndNewlines)
                let rest = cleaned[cleaned.index(after: comma)...].trimmingCharacters(in: .whitespacesAndNewlines)
                return CitationName(family: family, given: rest)
            }
            let tokens = cleaned.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let last = tokens.last else { return nil }
            return CitationName(family: last, given: tokens.dropLast().joined(separator: " "))
        }
    }

    private static func isFullyBraced(_ text: String) -> Bool {
        guard text.hasPrefix("{"), text.hasSuffix("}") else { return false }
        var depth = 0
        var index = text.startIndex
        while index < text.endIndex {
            let ch = text[index]
            if ch == "{" { depth += 1 }
            else if ch == "}" {
                depth -= 1
                if depth == 0, text.index(after: index) != text.endIndex { return false }
            }
            index = text.index(after: index)
        }
        return depth == 0
    }

    private static func splitNames(_ raw: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        let chars = Array(raw)
        var index = 0
        func isSeparator(at start: Int) -> Int? {
            guard depth == 0 else { return nil }
            guard start + 3 <= chars.count else { return nil }
            guard String(chars[start..<(start + 3)]).lowercased() == "and" else { return nil }
            let beforeOK = start == 0 || chars[start - 1].isWhitespace
            let afterOK = start + 3 == chars.count || chars[start + 3].isWhitespace
            guard beforeOK, afterOK else { return nil }
            var after = start + 3
            while after < chars.count, chars[after].isWhitespace { after += 1 }
            return after
        }
        while index < chars.count {
            let ch = chars[index]
            if ch == "{" { depth += 1; current.append(ch); index += 1; continue }
            if ch == "}" { depth = max(0, depth - 1); current.append(ch); index += 1; continue }
            if depth == 0, let after = isSeparator(at: index) {
                // Trim the whitespace that separated the previous name.
                let trimmedCurrent = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedCurrent.isEmpty {
                    parts.append(trimmedCurrent)
                    current = ""
                    index = after
                    continue
                }
            }
            current.append(ch)
            index += 1
        }
        let final = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !final.isEmpty { parts.append(final) }
        return parts
    }

    /// Strips TeX grouping and resolves the accents and escapes that show up
    /// in real bibliographies. Unknown commands are dropped to their letters
    /// rather than left as backslash noise in a reference list.
    static func clean(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var output = ""
        var index = raw.startIndex
        let accents: [Character: [String: Character]] = [
            "\"": ["a": "ä", "o": "ö", "u": "ü", "A": "Ä", "O": "Ö", "U": "Ü", "e": "ë", "i": "ï", "y": "ÿ"],
            "'": ["a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý", "A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "c": "ć", "n": "ń", "s": "ś", "z": "ź"],
            "`": ["a": "à", "e": "è", "i": "ì", "o": "ò", "u": "ù", "A": "À", "E": "È", "I": "Ì", "O": "Ò", "U": "Ù"],
            "^": ["a": "â", "e": "ê", "i": "î", "o": "ô", "u": "û", "A": "Â", "E": "Ê", "I": "Î", "O": "Ô", "U": "Û"],
            "~": ["a": "ã", "n": "ñ", "o": "õ", "A": "Ã", "N": "Ñ", "O": "Õ"],
            "c": ["c": "ç", "C": "Ç"],
            "v": ["s": "š", "z": "ž", "S": "Š", "Z": "Ž", "c": "č", "C": "Č", "r": "ř", "R": "Ř"],
            "u": ["g": "ğ", "G": "Ğ"],
            "=": ["a": "ā", "e": "ē", "i": "ī", "o": "ō", "u": "ū"],
        ]
        while index < raw.endIndex {
            let ch = raw[index]
            if ch == "{" || ch == "}" {
                index = raw.index(after: index)
                continue
            }
            if ch == "\\" {
                let next = raw.index(after: index)
                guard next < raw.endIndex else { break }
                let marker = raw[next]
                if accents[marker] != nil {
                    // \"o, \"{o}, and {\"o} all reach here as backslash + marker.
                    var cursor = raw.index(after: next)
                    var wrapped = false
                    if cursor < raw.endIndex, raw[cursor] == "{" {
                        wrapped = true
                        cursor = raw.index(after: cursor)
                    }
                    if cursor < raw.endIndex {
                        let letter = raw[cursor]
                        if let accented = accents[marker]?[String(letter)] {
                            output.append(accented)
                            cursor = raw.index(after: cursor)
                            if wrapped, cursor < raw.endIndex, raw[cursor] == "}" {
                                cursor = raw.index(after: cursor)
                            }
                            index = cursor
                            continue
                        }
                    }
                }
                // Read the command name and keep its argument text.
                var cursor = raw.index(after: next)
                var command = String(marker)
                while cursor < raw.endIndex, raw[cursor].isLetter {
                    command.append(raw[cursor])
                    cursor = raw.index(after: cursor)
                }
                if command == "&" || command == "%" || command == "_" || command == "#" || command == "$" {
                    output.append(command)
                    index = cursor
                    continue
                }
                if command == "\\" {
                    output.append(" ")
                    index = cursor
                    continue
                }
                if cursor < raw.endIndex, raw[cursor] == "{" {
                    // Keep contents of \emph{}, \textit{}, \textbf{}, \mathrm{} etc.
                    cursor = raw.index(after: cursor)
                    var depth = 1
                    while cursor < raw.endIndex, depth > 0 {
                        let inner = raw[cursor]
                        if inner == "{" { depth += 1 }
                        else if inner == "}" { depth -= 1 }
                        if depth > 0 { output.append(inner) }
                        cursor = raw.index(after: cursor)
                    }
                }
                index = cursor
                continue
            }
            if ch == "~" {
                output.append(" ")
                index = raw.index(after: index)
                continue
            }
            if ch == "-" {
                let next = raw.index(after: index)
                if next < raw.endIndex, raw[next] == "-" {
                    let third = raw.index(after: next)
                    if third < raw.endIndex, raw[third] == "-" {
                        output.append("—")
                        index = raw.index(after: third)
                    } else {
                        output.append("–")
                        index = raw.index(after: next)
                    }
                    continue
                }
            }
            output.append(ch)
            index = raw.index(after: index)
        }
        let collapsed = output.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.nonEmpty
    }
}
