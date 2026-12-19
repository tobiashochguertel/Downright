import Foundation

/// One saved named session in the version-1 YAML format documented in
/// `Docs/NAMED-SESSIONS.md`. Pure Foundation so both the app and `down` share
/// one parser and writer.
public struct NamedSession: Equatable, Sendable {
    public static let supportedVersion = 1

    public var version: Int
    public var name: String
    public var savedAt: Date
    public var workspaces: [NamedSessionWorkspace]

    public init(
        version: Int = NamedSession.supportedVersion,
        name: String,
        savedAt: Date = Date(),
        workspaces: [NamedSessionWorkspace]
    ) {
        self.version = version
        self.name = name
        self.savedAt = savedAt
        self.workspaces = workspaces
    }

    /// The default directory for named session files, matching the app's
    /// Application Support location (or its test/CLI override).
    public static var defaultDirectory: URL {
        let environment = ProcessInfo.processInfo.environment
        if let override = environment["DOWNRIGHT_SUPPORT_DIRECTORY"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true).standardizedFileURL
                .appendingPathComponent("Sessions", isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Downright/Sessions", isDirectory: true)
    }

    /// A readable default filename for a session name in the default folder.
    public static func defaultFileURL(forName name: String, in directory: URL = defaultDirectory) -> URL {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = (trimmed.isEmpty ? "Session" : trimmed)
            .lowercased()
            .map { character -> Character in
                if character.isLetter || character.isNumber { return character }
                if character == "-" || character == "_" { return character }
                return "-"
            }
            .reduce(into: "") { result, character in
                if character == "-", result.last == "-" { return }
                result.append(character)
            }
        let stem = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        return directory.appendingPathComponent((stem.isEmpty ? "session" : stem) + ".yaml", isDirectory: false)
    }

    /// Serializes the deterministic version-1 YAML representation.
    public func yaml() -> String {
        var lines: [String] = []
        lines.append("version: \(NamedSession.supportedVersion)")
        lines.append("name: \(YAMLWriter.quote(name))")
        lines.append("savedAt: \(YAMLWriter.quote(YAMLWriter.dateFormatter().string(from: savedAt)))")
        if workspaces.isEmpty {
            lines.append("workspaces: []")
        } else {
            lines.append("workspaces:")
            for workspace in workspaces {
                lines.append("  - frame: \(YAMLWriter.quote(workspace.frame))")
                lines.append("    fullScreen: \(workspace.fullScreen ? "true" : "false")")
                if let activeIndex = workspace.activeIndex {
                    lines.append("    activeIndex: \(activeIndex)")
                }
                if let tabGroup = workspace.tabGroup {
                    lines.append("    tabGroup: \(tabGroup)")
                }
                if workspace.documents.isEmpty {
                    lines.append("    documents: []")
                } else {
                    lines.append("    documents:")
                    for document in workspace.documents {
                        lines.append("      - path: \(YAMLWriter.quote(document.path))")
                        lines.append("        mode: \(YAMLWriter.quote(document.mode))")
                    }
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public func write(to url: URL) throws {
        let data = Data(yaml().utf8)
        try data.write(to: url, options: .atomic)
    }

    public static func read(from url: URL) throws -> NamedSession {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw NamedSessionError(message: "cannot read \(url.path): \(error.localizedDescription)")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw NamedSessionError(message: "\(url.path) is not valid UTF-8")
        }
        return try parse(text)
    }

    public static func parse(_ text: String) throws -> NamedSession {
        var parser = YAMLParser(text: text)
        let root = try parser.parseDocument()
        return try NamedSession.build(from: root)
    }

    private static func build(from node: YAMLValue) throws -> NamedSession {
        let map = try node.mapping("top-level session")
        let versionValue = try map.required("version", in: node)
        let version = try versionValue.integer("version")
        guard version == supportedVersion else {
            throw NamedSessionError(
                line: versionValue.line,
                message: "unsupported session format version \(version); expected \(supportedVersion)"
            )
        }
        let nameValue = try map.required("name", in: node)
        let name = try nameValue.string("name")
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NamedSessionError(line: nameValue.line, message: "session name must not be empty")
        }
        let savedAtValue = try map.required("savedAt", in: node)
        let savedAtText = try savedAtValue.string("savedAt")
        guard let savedAt = YAMLWriter.dateFormatter().date(from: savedAtText)
            ?? {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                return formatter.date(from: savedAtText)
            }()
        else {
            throw NamedSessionError(
                line: savedAtValue.line,
                message: "savedAt must be an ISO 8601 date-time, got \(savedAtText.debugDescription)"
            )
        }
        let workspacesValue = try map.required("workspaces", in: node)
        let workspaceNodes = try workspacesValue.sequence("workspaces")
        guard !workspaceNodes.isEmpty else {
            throw NamedSessionError(line: workspacesValue.line, message: "session contains no workspaces")
        }
        let workspaces = try workspaceNodes.map { try buildWorkspace($0) }
        return NamedSession(version: version, name: name, savedAt: savedAt, workspaces: workspaces)
    }

    private static func buildWorkspace(_ node: YAMLValue) throws -> NamedSessionWorkspace {
        let map = try node.mapping("workspace")
        let frameValue = try map.required("frame", in: node)
        let frame = try frameValue.string("frame")
        guard !frame.isEmpty else {
            throw NamedSessionError(line: frameValue.line, message: "workspace frame must not be empty")
        }
        let fullScreen = try map.optional("fullScreen").map {
            try $0.boolean("fullScreen")
        } ?? false
        let activeIndex: Int?
        if let activeValue = map["activeIndex"], !activeValue.isNull {
            activeIndex = try activeValue.integer("activeIndex")
            if let activeIndex, activeIndex < 0 {
                throw NamedSessionError(line: activeValue.line, message: "activeIndex must not be negative")
            }
        } else {
            activeIndex = nil
        }
        let tabGroup: Int?
        if let groupValue = map["tabGroup"], !groupValue.isNull {
            tabGroup = try groupValue.integer("tabGroup")
            if let tabGroup, tabGroup < 0 {
                throw NamedSessionError(line: groupValue.line, message: "tabGroup must not be negative")
            }
        } else {
            tabGroup = nil
        }
        let documentsValue = try map.required("documents", in: node)
        let documentNodes = try documentsValue.sequence("documents")
        let documents = try documentNodes.map { try buildDocument($0) }
        return NamedSessionWorkspace(
            frame: frame, fullScreen: fullScreen, activeIndex: activeIndex,
            tabGroup: tabGroup, documents: documents
        )
    }

    private static func buildDocument(_ node: YAMLValue) throws -> NamedSessionDocument {
        let map = try node.mapping("document")
        let pathValue = try map.required("path", in: node)
        let path = try pathValue.string("path")
        guard path.hasPrefix("/") else {
            throw NamedSessionError(line: pathValue.line, message: "document path must be absolute: \(path)")
        }
        let mode = try map.optional("mode").map { try $0.string("mode") } ?? "live"
        guard ["live", "source", "read"].contains(mode) else {
            throw NamedSessionError(
                line: map["mode"]?.line ?? node.line,
                message: "document mode must be live, source, or read, got \(mode.debugDescription)"
            )
        }
        return NamedSessionDocument(path: path, mode: mode)
    }
}

public struct NamedSessionWorkspace: Equatable, Sendable {
    public var frame: String
    public var fullScreen: Bool
    public var activeIndex: Int?
    public var tabGroup: Int?
    public var documents: [NamedSessionDocument]

    public init(
        frame: String,
        fullScreen: Bool = false,
        activeIndex: Int? = nil,
        tabGroup: Int? = nil,
        documents: [NamedSessionDocument] = []
    ) {
        self.frame = frame
        self.fullScreen = fullScreen
        self.activeIndex = activeIndex
        self.tabGroup = tabGroup
        self.documents = documents
    }
}

public struct NamedSessionDocument: Equatable, Sendable {
    public var path: String
    public var mode: String

    public init(path: String, mode: String = "live") {
        self.path = path
        self.mode = mode
    }
}

public struct NamedSessionError: Error, LocalizedError, Equatable, Sendable {
    public let line: Int?
    public let message: String

    public init(line: Int? = nil, message: String) {
        self.line = line
        self.message = message
    }

    public var errorDescription: String? {
        if let line { return "line \(line): \(message)" }
        return message
    }
}

// MARK: - YAML reader (version-1 subset)

private enum YAMLNode {
    case string(String)
    case boolean(Bool)
    case integer(Int)
    case null
    case sequence([YAMLValue])
    case mapping([String: YAMLValue])
}

private struct YAMLValue {
    let node: YAMLNode
    let line: Int

    var isNull: Bool {
        if case .null = node { return true }
        return false
    }

    func mapping(_ context: String) throws -> [String: YAMLValue] {
        guard case .mapping(let map) = node else {
            throw NamedSessionError(line: line, message: "\(context) must be a mapping")
        }
        return map
    }

    func sequence(_ context: String) throws -> [YAMLValue] {
        guard case .sequence(let values) = node else {
            throw NamedSessionError(line: line, message: "\(context) must be a sequence")
        }
        return values
    }

    func string(_ field: String) throws -> String {
        guard case .string(let value) = node else {
            throw NamedSessionError(line: line, message: "\(field) must be a string")
        }
        return value
    }

    func boolean(_ field: String) throws -> Bool {
        guard case .boolean(let value) = node else {
            throw NamedSessionError(line: line, message: "\(field) must be true or false")
        }
        return value
    }

    func integer(_ field: String) throws -> Int {
        guard case .integer(let value) = node else {
            throw NamedSessionError(line: line, message: "\(field) must be an integer")
        }
        return value
    }
}

private extension Dictionary where Key == String, Value == YAMLValue {
    func required(_ key: String, in parent: YAMLValue) throws -> YAMLValue {
        guard let value = self[key] else {
            throw NamedSessionError(line: parent.line, message: "missing required field \(key)")
        }
        return value
    }

    func optional(_ key: String) -> YAMLValue? { self[key] }
}

private enum YAMLWriter {
    static func dateFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }

    static func quote(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }
}

private struct YAMLLine {
    let number: Int
    let indent: Int
    let content: String
}

private struct YAMLParser {
    private var lines: [YAMLLine] = []
    private var index = 0

    init(text: String) {
        // Split preserving CRLF/LF and stripping comments outside quotes.
        for (offset, rawLine) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let number = offset + 1
            var line = String(rawLine)
            if line.hasSuffix("\r") { line.removeLast() }
            // Tabs in indentation are rejected by the line scanner below.
            var indent = 0
            var cursor = line.startIndex
            while cursor < line.endIndex {
                let character = line[cursor]
                if character == " " {
                    indent += 1
                    cursor = line.index(after: cursor)
                } else if character == "\t" {
                    // A tab before content is an indentation error.
                    if line[cursor...].contains(where: { $0 != "\t" && $0 != " " && $0 != "#" }) {
                        lines.append(YAMLLine(number: number, indent: -1, content: ""))
                    }
                    cursor = line.endIndex
                    break
                } else {
                    break
                }
            }
            guard cursor < line.endIndex || indent > 0 else { continue }
            if indent == 0 && line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            let rawContent = String(line[cursor...])
            let content = Self.stripComment(rawContent).trimmingCharacters(in: .whitespaces)
            if content.isEmpty { continue }
            lines.append(YAMLLine(number: number, indent: indent, content: content))
        }
    }

    private static func stripComment(_ text: String) -> String {
        var result = ""
        var inDouble = false
        var escaped = false
        var previousWasSpace = true
        for character in text {
            if inDouble {
                result.append(character)
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inDouble = false
                }
                previousWasSpace = character.isWhitespace
                continue
            }
            if character == "\"" {
                inDouble = true
                result.append(character)
                previousWasSpace = false
                continue
            }
            if character == "#", previousWasSpace {
                break
            }
            result.append(character)
            previousWasSpace = character.isWhitespace
        }
        return result
    }

    mutating func parseDocument() throws -> YAMLValue {
        guard let first = lines.first else {
            throw NamedSessionError(message: "session file is empty")
        }
        guard first.indent == 0 else {
            throw NamedSessionError(line: first.number, message: "top-level fields must start at column zero")
        }
        let value = try parseBlock(indent: 0)
        if index < lines.count {
            let line = lines[index]
            throw NamedSessionError(line: line.number, message: "unexpected content")
        }
        return value
    }

    private mutating func parseBlock(indent: Int) throws -> YAMLValue {
        guard index < lines.count else {
            throw NamedSessionError(message: "expected a value")
        }
        let current = lines[index]
        if current.indent != indent {
            throw NamedSessionError(line: current.number, message: "unexpected indentation")
        }
        if current.content == "-" || current.content.hasPrefix("- ") {
            return try parseSequence(indent: indent)
        }
        return try parseMapping(indent: indent)
    }

    private mutating func parseMapping(indent: Int) throws -> YAMLValue {
        guard index < lines.count else {
            throw NamedSessionError(message: "expected a mapping")
        }
        let startLine = lines[index].number
        var map: [String: YAMLValue] = [:]
        while index < lines.count, lines[index].indent == indent {
            let line = lines[index]
            if line.content == "-" || line.content.hasPrefix("- ") { break }
            let (key, rawValue) = try splitKeyValue(line)
            guard map[key] == nil else {
                throw NamedSessionError(line: line.number, message: "duplicate field \(key)")
            }
            index += 1
            let value = try parseValue(rawValue, line: line, parentIndent: indent)
            map[key] = value
        }
        return YAMLValue(node: .mapping(map), line: startLine)
    }

    private mutating func parseSequence(indent: Int) throws -> YAMLValue {
        let startLine = lines[index].number
        var values: [YAMLValue] = []
        while index < lines.count, lines[index].indent == indent,
              (lines[index].content == "-" || lines[index].content.hasPrefix("- ")) {
            let line = lines[index]
            let remainder = line.content == "-" ? "" : String(line.content.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            if remainder.isEmpty {
                index += 1
                if index < lines.count, lines[index].indent > indent {
                    values.append(try parseBlock(indent: lines[index].indent))
                } else {
                    values.append(YAMLValue(node: .null, line: line.number))
                }
                continue
            }
            if let (key, rawValue) = try? splitInlineKeyValue(remainder, line: line) {
                // Inline first mapping entry: `- key: value`.
                index += 1
                let mappingIndent = indent + 2
                var map: [String: YAMLValue] = [:]
                map[key] = try parseValue(rawValue, line: line, parentIndent: mappingIndent)
                while index < lines.count, lines[index].indent == mappingIndent {
                    let entry = lines[index]
                    if entry.content == "-" || entry.content.hasPrefix("- ") { break }
                    let (nextKey, nextRaw) = try splitKeyValue(entry)
                    guard map[nextKey] == nil else {
                        throw NamedSessionError(line: entry.number, message: "duplicate field \(nextKey)")
                    }
                    index += 1
                    map[nextKey] = try parseValue(nextRaw, line: entry, parentIndent: mappingIndent)
                }
                values.append(YAMLValue(node: .mapping(map), line: line.number))
            } else {
                index += 1
                values.append(YAMLValue(node: try scalarNode(remainder, line: line), line: line.number))
            }
        }
        return YAMLValue(node: .sequence(values), line: startLine)
    }

    private func splitKeyValue(_ line: YAMLLine) throws -> (String, String) {
        guard let pair = splitKeyValueRaw(line.content) else {
            throw NamedSessionError(line: line.number, message: "expected key: value")
        }
        return pair
    }

    private func splitInlineKeyValue(_ text: String, line: YAMLLine) throws -> (String, String) {
        guard let pair = splitKeyValueRaw(text) else {
            throw NamedSessionError(line: line.number, message: "expected key: value")
        }
        return pair
    }

    private func splitKeyValueRaw(_ text: String) -> (String, String)? {
        var inDouble = false
        var escaped = false
        var depth = 0
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if inDouble {
                if escaped { escaped = false }
                else if character == "\\" { escaped = true }
                else if character == "\"" { inDouble = false }
            } else {
                if character == "\"" { inDouble = true }
                else if character == "[" || character == "{" { depth += 1 }
                else if character == "]" || character == "}" { depth -= 1 }
                else if character == ":", depth == 0 {
                    let key = String(text[..<index]).trimmingCharacters(in: .whitespaces)
                    let value = String(text[text.index(after: index)...]).trimmingCharacters(in: .whitespaces)
                    guard !key.isEmpty else { return nil }
                    return (key, value)
                }
            }
            index = text.index(after: index)
        }
        return nil
    }

    private mutating func parseValue(_ raw: String, line: YAMLLine, parentIndent: Int) throws -> YAMLValue {
        let value = raw.trimmingCharacters(in: .whitespaces)
        if value.isEmpty || value == "null" || value == "~" {
            if index < lines.count, lines[index].indent > parentIndent {
                return try parseBlock(indent: lines[index].indent)
            }
            return YAMLValue(node: .null, line: line.number)
        }
        if value == "[]" {
            return YAMLValue(node: .sequence([]), line: line.number)
        }
        if value == "{}" {
            return YAMLValue(node: .mapping([:]), line: line.number)
        }
        if value.hasPrefix("|") || value.hasPrefix(">") || value.hasPrefix("&")
            || value.hasPrefix("*") || value.hasPrefix("!")
        {
            throw NamedSessionError(
                line: line.number,
                message: "unsupported YAML construct in value: \(value)"
            )
        }
        if value.hasPrefix("[") || value.hasPrefix("{") {
            throw NamedSessionError(line: line.number, message: "flow collections are not supported in version 1")
        }
        if index < lines.count, lines[index].indent > parentIndent {
            throw NamedSessionError(line: lines[index].number, message: "unexpected nested content after a scalar")
        }
        return YAMLValue(node: try scalarNode(value, line: line), line: line.number)
    }

    private func scalarNode(_ raw: String, line: YAMLLine) throws -> YAMLNode {
        let value = raw.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("\"") {
            guard let data = value.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(String.self, from: data)
            else {
                throw NamedSessionError(line: line.number, message: "invalid quoted string")
            }
            return .string(decoded)
        }
        if value.hasPrefix("'") {
            guard value.hasSuffix("'"), value.count >= 2 else {
                throw NamedSessionError(line: line.number, message: "invalid single-quoted string")
            }
            let inner = value.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'")
            return .string(inner)
        }
        if value == "true" { return .boolean(true) }
        if value == "false" { return .boolean(false) }
        if value == "null" || value == "~" { return .null }
        if Int(value) != nil { return .integer(Int(value)!) }
        if value.contains(": ") || value.hasPrefix("-") && value.count > 1 && value.dropFirst().first?.isWhitespace == true {
            throw NamedSessionError(line: line.number, message: "invalid scalar value: \(value)")
        }
        return .string(value)
    }
}
