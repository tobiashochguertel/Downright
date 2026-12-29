import Foundation

/// One citation key inside a bracketed citation group such as
/// `[see @doe2020, p. 33; @smith2021]`.
public struct CitationItem: Sendable, Equatable {
    public var key: String
    public var suppressAuthor: Bool
    /// Text before the `@` key, for example `see`.
    public var prefix: String
    /// Text after the comma following the key, for example `p. 33`.
    public var locator: String

    public init(key: String, suppressAuthor: Bool = false, prefix: String = "", locator: String = "") {
        self.key = key
        self.suppressAuthor = suppressAuthor
        self.prefix = prefix
        self.locator = locator
    }
}

/// A Pandoc-style bracketed citation group: `[@doe2020]`,
/// `[@doe2020; @smith2021]`, or `[see @doe2020, p. 33]`.
public struct CitationGroup: Sendable, Equatable {
    public var items: [CitationItem]

    public init(items: [CitationItem]) {
        self.items = items
    }

    public var keys: [String] { items.map(\.key) }
}

/// Scans bracketed citation groups that live entirely inside one plain-text
/// span. The parser runs this as an inline extension, so code spans, math,
/// links, and front matter never reach it.
public enum CitationScanner {
    public struct Match: Sendable, Equatable {
        public var range: NSRange
        public var group: CitationGroup
    }

    public static func matches(in text: NSString, range: NSRange) -> [Match] {
        guard range.length >= 4, range.location >= 0, range.upperBound <= text.length else { return [] }
        var out: [Match] = []
        var index = range.location
        let end = range.upperBound
        while index + 3 < end {
            guard text.character(at: index) == 0x5B else {
                index += 1
                continue
            }
            if index > 0, text.character(at: index - 1) == 0x21 { // `!`
                index += 1
                continue
            }
            if isEscaped(at: index, in: text, lowerBound: range.location) {
                index += 1
                continue
            }
            // Brackets do not span a hard line break. The close must exist
            // before another opening bracket so `[[@key]]` stays a wikilink.
            var close = index + 1
            var valid = true
            while close < end {
                let ch = text.character(at: close)
                if ch == 0x5D { break }
                if ch == 0x0A || ch == 0x0D || ch == 0x5B {
                    valid = false
                    break
                }
                close += 1
            }
            guard valid, close < end else {
                index += 1
                continue
            }
            let inner = NSRange(location: index + 1, length: close - index - 1)
            if let group = parseGroup(text.substring(with: inner)) {
                out.append(Match(range: NSRange(location: index, length: close + 1 - index), group: group))
                index = close + 1
            } else {
                index += 1
            }
        }
        return out
    }

    private static func isEscaped(at index: Int, in text: NSString, lowerBound: Int) -> Bool {
        var backslashes = 0
        var cursor = index - 1
        while cursor >= lowerBound, text.character(at: cursor) == 0x5C {
            backslashes += 1
            cursor -= 1
        }
        return backslashes % 2 == 1
    }

    private static func parseGroup(_ inner: String) -> CitationGroup? {
        let parts = splitTopLevel(inner, separator: ";")
        var items: [CitationItem] = []
        for part in parts {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            guard let item = parseItem(trimmed) else { return nil }
            items.append(item)
        }
        return items.isEmpty ? nil : CitationGroup(items: items)
    }

    private static func splitTopLevel(_ string: String, separator: Character) -> [String] {
        var parts: [String] = []
        var current = ""
        var braceDepth = 0
        for ch in string {
            if ch == "{" { braceDepth += 1 }
            if ch == "}" { braceDepth = max(0, braceDepth - 1) }
            if ch == separator, braceDepth == 0 {
                parts.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        parts.append(current)
        return parts
    }

    private static func parseItem(_ text: String) -> CitationItem? {
        var atIndex: String.Index?
        var cursor = text.startIndex
        var previousWasSpaceOrDash = true
        while cursor < text.endIndex {
            let ch = text[cursor]
            if ch == "@" {
                // Reject email-like tokens: `foo@bar`, `foo.@bar`. A citation
                // marker starts the part or follows whitespace, `-`, or an
                // opening delimiter.
                if previousWasSpaceOrDash {
                    atIndex = cursor
                    break
                }
            }
            previousWasSpaceOrDash = ch.isWhitespace || ch == "-" || ch == "(" || ch == "["
            cursor = text.index(after: cursor)
        }
        guard let at = atIndex else { return nil }

        let before = String(text[..<at])
        var prefix = before.trimmingCharacters(in: .whitespacesAndNewlines)
        var suppressAuthor = false
        if prefix.hasSuffix("-") {
            suppressAuthor = true
            prefix.removeLast()
            prefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var keyEnd = text.index(after: at)
        var key = ""
        while keyEnd < text.endIndex {
            let ch = text[keyEnd]
            if ch.isWhitespace || ch == "," || ch == ";" || ch == "]" || ch == "[" || ch == "{" || ch == "}" {
                break
            }
            guard isKeyCharacter(ch) else { return nil }
            key.append(ch)
            keyEnd = text.index(after: keyEnd)
        }
        // A bare `@` in an email or prose is not a citation.
        key = key.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !key.isEmpty, key.rangeOfCharacter(from: .alphanumerics) != nil else { return nil }

        var remainder = String(text[keyEnd...]).trimmingCharacters(in: .whitespacesAndNewlines)
        var locator = ""
        if remainder.hasPrefix(",") {
            remainder.removeFirst()
            locator = remainder.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if !remainder.isEmpty {
            // Text after a key without a comma is not a citation locator.
            // Leave the brackets as plain prose rather than eating the text.
            return nil
        }
        return CitationItem(key: key, suppressAuthor: suppressAuthor, prefix: prefix, locator: locator)
    }

    private static func isKeyCharacter(_ ch: Character) -> Bool {
        if ch.isLetter || ch.isNumber { return true }
        return "_:.#$%&+?<>~/".contains(ch)
    }
}
