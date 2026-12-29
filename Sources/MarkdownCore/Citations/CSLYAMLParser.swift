import Foundation

/// Reads the small YAML subset CSL YAML uses: a top-level list of item maps,
/// nested maps and lists, inline `[a, b]` lists, and quoted scalars. Anything
/// outside that subset is ignored rather than treated as an error so a
/// bibliography with an unusual field still contributes its readable items.
public enum CSLYAMLParser {
    public static func parse(_ source: String) -> [String: CSLItem] {
        let lines = tokenize(source)
        var index = 0
        let root: Any?
        if let first = lines.first {
            root = parseBlock(lines, index: &index, indent: first.indent)
        } else {
            root = nil
        }
        guard let root else { return [:] }
        return CSLJSONParser.parse(root: root)
    }

    private struct Line {
        var indent: Int
        var content: String
    }

    private static func tokenize(_ source: String) -> [Line] {
        var lines: [Line] = []
        for rawLine in source.components(separatedBy: .newlines) {
            var line = rawLine
            if let hash = indexOfUnquoted("#", in: line) {
                line = String(line[..<hash])
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed == "---" || trimmed == "..." { continue }
            let indent = line.prefix { $0 == " " || $0 == "\t" }.count
            lines.append(Line(indent: indent, content: trimmed))
        }
        return lines
    }

    private static func indexOfUnquoted(_ needle: Character, in line: String) -> String.Index? {
        var inSingle = false
        var inDouble = false
        var escaped = false
        var index = line.startIndex
        while index < line.endIndex {
            let ch = line[index]
            if escaped { escaped = false; index = line.index(after: index); continue }
            if ch == "\\" && inDouble { escaped = true; index = line.index(after: index); continue }
            if ch == "'" && !inDouble { inSingle.toggle() }
            else if ch == "\"" && !inSingle { inDouble.toggle() }
            else if ch == needle && !inSingle && !inDouble {
                // For `#`, only a comment marker when preceded by whitespace or
                // at the start; a hash inside a name is ordinary text.
                if needle == "#" {
                    if index == line.startIndex || line[line.index(before: index)].isWhitespace {
                        return index
                    }
                } else {
                    return index
                }
            }
            index = line.index(after: index)
        }
        return nil
    }

    private static func parseBlock(_ lines: [Line], index: inout Int, indent: Int) -> Any? {
        guard index < lines.count, lines[index].indent == indent else { return nil }
        if lines[index].content == "-" || lines[index].content.hasPrefix("- ") {
            return parseArray(lines, index: &index, indent: indent)
        }
        return parseMap(lines, index: &index, indent: indent)
    }

    private static func parseArray(_ lines: [Line], index: inout Int, indent: Int) -> [Any] {
        var result: [Any] = []
        while index < lines.count, lines[index].indent == indent {
            let content = lines[index].content
            guard content == "-" || content.hasPrefix("- ") else { break }
            let remainder = content == "-" ? "" : String(content.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            if remainder.isEmpty {
                index += 1
                if index < lines.count, lines[index].indent > indent {
                    result.append(parseBlock(lines, index: &index, indent: lines[index].indent) ?? "")
                } else {
                    result.append("")
                }
                continue
            }
            if let pair = splitKeyValue(remainder) {
                // `- key: value` starts a map item. The mapping's own keys sit
                // two columns deeper than the dash.
                var map: [String: Any] = [:]
                let mapIndent = indent + 2
                index += 1
                assign(pair: pair, map: &map, lines: lines, index: &index, mapIndent: mapIndent)
                while index < lines.count, lines[index].indent == mapIndent,
                      !lines[index].content.hasPrefix("- ") {
                    let line = lines[index]
                    guard let field = splitKeyValue(line.content) else { index += 1; continue }
                    index += 1
                    assign(pair: field, map: &map, lines: lines, index: &index, mapIndent: mapIndent)
                }
                result.append(map)
            } else if remainder.hasPrefix("[") || remainder.hasPrefix("{") {
                result.append(parseScalar(remainder))
                index += 1
            } else {
                result.append(parseScalar(remainder))
                index += 1
            }
        }
        return result
    }

    private static func parseMap(_ lines: [Line], index: inout Int, indent: Int) -> [String: Any] {
        var map: [String: Any] = [:]
        while index < lines.count, lines[index].indent == indent {
            let line = lines[index]
            if line.content.hasPrefix("- ") || line.content == "-" { break }
            guard let pair = splitKeyValue(line.content) else { index += 1; continue }
            index += 1
            assign(pair: pair, map: &map, lines: lines, index: &index, mapIndent: indent)
        }
        return map
    }

    private static func assign(
        pair: (key: String, value: String), map: inout [String: Any],
        lines: [Line], index: inout Int, mapIndent: Int
    ) {
        if pair.value.isEmpty {
            if index < lines.count, lines[index].indent > mapIndent {
                map[pair.key] = parseBlock(lines, index: &index, indent: lines[index].indent) ?? ""
            } else {
                map[pair.key] = ""
            }
        } else {
            map[pair.key] = parseScalar(pair.value)
        }
    }

    private static func splitKeyValue(_ content: String) -> (key: String, value: String)? {
        var inSingle = false
        var inDouble = false
        var escaped = false
        var depth = 0
        var index = content.startIndex
        while index < content.endIndex {
            let ch = content[index]
            if escaped { escaped = false; index = content.index(after: index); continue }
            if ch == "\\" && inDouble { escaped = true; index = content.index(after: index); continue }
            if ch == "'" && !inDouble { inSingle.toggle() }
            else if ch == "\"" && !inSingle { inDouble.toggle() }
            else if !inSingle && !inDouble {
                if ch == "[" || ch == "{" { depth += 1 }
                else if ch == "]" || ch == "}" { depth = max(0, depth - 1) }
                else if ch == ":" && depth == 0 {
                    let next = content.index(after: index)
                    if next == content.endIndex || content[next].isWhitespace {
                        let key = String(content[..<index]).trimmingCharacters(in: .whitespaces)
                        let value = String(content[next...]).trimmingCharacters(in: .whitespaces)
                        if key.isEmpty { return nil }
                        return (key, value)
                    }
                }
            }
            index = content.index(after: index)
        }
        return nil
    }

    private static func parseScalar(_ raw: String) -> Any {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return "" }
        if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
            let inner = String(value.dropFirst().dropLast())
            return inner
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
                .replacingOccurrences(of: "\\n", with: "\n")
        }
        if value.hasPrefix("'"), value.hasSuffix("'"), value.count >= 2 {
            return String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        if value.hasPrefix("["), value.hasSuffix("]") {
            let inner = String(value.dropFirst().dropLast())
            return splitInline(inner).map { parseScalar($0) }
        }
        if value.hasPrefix("{"), value.hasSuffix("}") {
            let inner = String(value.dropFirst().dropLast())
            var map: [String: Any] = [:]
            for part in splitInline(inner) {
                if let pair = splitKeyValue(part) {
                    map[pair.key] = parseScalar(pair.value)
                }
            }
            return map
        }
        let lower = value.lowercased()
        if lower == "true" { return true }
        if lower == "false" { return false }
        if lower == "null" || lower == "~" { return NSNull() }
        if let int = Int(value) { return int }
        if let double = Double(value) { return double }
        return value
    }

    private static func splitInline(_ inner: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var depth = 0
        var escaped = false
        for ch in inner {
            if escaped { current.append(ch); escaped = false; continue }
            if ch == "\\" && inDouble { current.append(ch); escaped = true; continue }
            if ch == "'" && !inDouble { inSingle.toggle() }
            else if ch == "\"" && !inSingle { inDouble.toggle() }
            else if !inSingle && !inDouble {
                if ch == "[" || ch == "{" { depth += 1 }
                else if ch == "]" || ch == "}" { depth = max(0, depth - 1) }
                else if ch == "," && depth == 0 {
                    parts.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                    continue
                }
            }
            current.append(ch)
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty {
            parts.append(current.trimmingCharacters(in: .whitespaces))
        }
        return parts
    }
}
