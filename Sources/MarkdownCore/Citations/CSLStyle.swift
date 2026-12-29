import Foundation

/// A deliberately local CSL evaluator for numeric citation styles. It parses
/// the style XML itself (no web service, no Panda/Citeproc binary) and
/// implements the elements numeric thesis styles rely on: layouts, macros,
/// groups, text, names, dates, numbers, labels, and conditional branches.
public struct CSLStyle: Sendable, Equatable {
    /// Affixes and delimiter used to assemble an in-text citation group from
    /// already-resolved citation numbers.
    public struct CitationNumberLayout: Sendable, Equatable {
        public var groupPrefix: String
        public var groupSuffix: String
        public var delimiter: String
        public var itemPrefix: String
        public var itemSuffix: String

        public init(
            groupPrefix: String = "[", groupSuffix: String = "]", delimiter: String = ", ",
            itemPrefix: String = "", itemSuffix: String = ""
        ) {
            self.groupPrefix = groupPrefix
            self.groupSuffix = groupSuffix
            self.delimiter = delimiter
            self.itemPrefix = itemPrefix
            self.itemSuffix = itemSuffix
        }
    }

    public let name: String?
    public let isNumeric: Bool
    public let citationNumberLayout: CitationNumberLayout?
    let macros: [String: CSLNode]
    let terms: [String: String]
    let citationLayout: CSLNode?
    let bibliographyLayout: CSLNode?
    let citationEtAlMin: Int?
    let citationEtAlUseFirst: Int?
    let bibliographyEtAlMin: Int?
    let bibliographyEtAlUseFirst: Int?
    let bibliographySecondFieldAlign: Bool

    /// Built-in numeric fallback used when front matter names no CSL file or
    /// names a style this evaluator cannot treat as numeric.
    public static let builtIn = CSLStyle(parsing: builtInStyleXML) ?? CSLStyle.empty

    private static let empty = CSLStyle(
        name: "Built-in numeric", isNumeric: true,
        citationNumberLayout: CitationNumberLayout(), macros: [:], terms: defaults,
        citationLayout: nil, bibliographyLayout: nil,
        citationEtAlMin: nil, citationEtAlUseFirst: nil,
        bibliographyEtAlMin: nil, bibliographyEtAlUseFirst: nil,
        bibliographySecondFieldAlign: false
    )

    private init(
        name: String?, isNumeric: Bool, citationNumberLayout: CitationNumberLayout?,
        macros: [String: CSLNode], terms: [String: String],
        citationLayout: CSLNode?, bibliographyLayout: CSLNode?,
        citationEtAlMin: Int?, citationEtAlUseFirst: Int?,
        bibliographyEtAlMin: Int?, bibliographyEtAlUseFirst: Int?,
        bibliographySecondFieldAlign: Bool
    ) {
        self.name = name
        self.isNumeric = isNumeric
        self.citationNumberLayout = citationNumberLayout
        self.macros = macros
        self.terms = terms
        self.citationLayout = citationLayout
        self.bibliographyLayout = bibliographyLayout
        self.citationEtAlMin = citationEtAlMin
        self.citationEtAlUseFirst = citationEtAlUseFirst
        self.bibliographyEtAlMin = bibliographyEtAlMin
        self.bibliographyEtAlUseFirst = bibliographyEtAlUseFirst
        self.bibliographySecondFieldAlign = bibliographySecondFieldAlign
    }

    public static func parse(xml: String) -> CSLStyle? {
        guard let root = XMLTree.parse(xml), root.name == "style" else { return nil }
        return CSLStyle(root: root)
    }

    private static func parseRoot(_ xml: String) -> CSLNode? {
        XMLTree.parse(xml)
    }

    private init?(parsing xml: String) {
        guard let root = Self.parseRoot(xml) else { return nil }
        self = CSLStyle(root: root)
    }

    private init(root: CSLNode) {
        let styleName = root.attributes["id"].flatMap { $0.split(separator: "/").last.map(String.init) }
            ?? root.attributes["name"]
        self.name = styleName
        var macros: [String: CSLNode] = [:]
        for child in root.children where child.name == "macro" {
            if let name = child.attributes["name"] { macros[name] = child }
        }
        self.macros = macros
        var mergedTerms = Self.defaults
        for locale in root.children where locale.name == "locale" {
            for termsNode in locale.children where termsNode.name == "terms" {
                for term in termsNode.children where term.name == "term" {
                    guard let termName = term.attributes["name"] else { continue }
                    let form = term.attributes["form"] ?? "long"
                    let single = term.attributes["single"]
                    let multiple = term.attributes["multiple"]
                    if let single, !single.isEmpty {
                        mergedTerms["\(termName)|\(form)|single"] = single
                    }
                    if let multiple, !multiple.isEmpty {
                        mergedTerms["\(termName)|\(form)|multiple"] = multiple
                    }
                    if single == nil || multiple == nil {
                        let text = term.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty {
                            mergedTerms["\(termName)|\(form)"] = text
                        }
                    }
                }
            }
        }
        for term in root.children where term.name == "term" {
            guard let termName = term.attributes["name"] else { continue }
            let form = term.attributes["form"] ?? "long"
            let text = term.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { mergedTerms["\(termName)|\(form)"] = text }
        }
        self.terms = mergedTerms

        let citationNode = root.children.first { $0.name == "citation" }
        let bibliographyNode = root.children.first { $0.name == "bibliography" }
        self.citationLayout = citationNode?.children.first { $0.name == "layout" }
        self.bibliographyLayout = bibliographyNode?.children.first { $0.name == "layout" }
        self.citationEtAlMin = citationNode.flatMap { Self.intAttribute($0, "et-al-min") }
        self.citationEtAlUseFirst = citationNode.flatMap { Self.intAttribute($0, "et-al-use-first") }
        self.bibliographyEtAlMin = bibliographyNode.flatMap { Self.intAttribute($0, "et-al-min") }
        self.bibliographyEtAlUseFirst = bibliographyNode.flatMap { Self.intAttribute($0, "et-al-use-first") }
        self.bibliographySecondFieldAlign = bibliographyNode?.attributes["second-field-align"] != nil

        let numeric = Self.usesCitationNumber(citationLayout, macros: macros)
        self.isNumeric = numeric
        if numeric, let layout = citationLayout {
            let layoutAttrs = layout.attributes
            let affixes = Self.citationNumberAffixes(layout, macros: macros, visited: [])
            self.citationNumberLayout = CitationNumberLayout(
                groupPrefix: layoutAttrs["prefix"] ?? "",
                groupSuffix: layoutAttrs["suffix"] ?? "",
                delimiter: layoutAttrs["delimiter"] ?? ", ",
                itemPrefix: affixes?.prefix ?? "",
                itemSuffix: affixes?.suffix ?? ""
            )
        } else {
            self.citationNumberLayout = nil
        }
    }

    private static func intAttribute(_ node: CSLNode, _ name: String) -> Int? {
        node.attributes[name].flatMap(Int.init)
    }

    private static func usesCitationNumber(_ node: CSLNode?, macros: [String: CSLNode]) -> Bool {
        guard let node else { return false }
        return usesCitationNumber(node, macros: macros, visited: [])
    }

    private static func usesCitationNumber(_ node: CSLNode, macros: [String: CSLNode], visited: Set<String>) -> Bool {
        if node.name == "text" {
            if node.attributes["variable"] == "citation-number" { return true }
            if let macro = node.attributes["macro"], !visited.contains(macro),
               let target = macros[macro] {
                var next = visited
                next.insert(macro)
                return usesCitationNumber(target, macros: macros, visited: next)
            }
        }
        return node.children.contains { usesCitationNumber($0, macros: macros, visited: visited) }
    }

    /// Finds the citation-number node and any group that wraps only that
    /// citation, carrying the prefix/suffix on the number itself first and
    /// from its innermost wrapping group otherwise. Official IEEE puts `[` and
    /// `]` on a `<group>` rather than the `<layout>`.
    private static func citationNumberAffixes(
        _ node: CSLNode, macros: [String: CSLNode], visited: Set<String>,
        groupPrefix: String? = nil, groupSuffix: String? = nil
    ) -> (prefix: String, suffix: String)? {
        if node.name == "text" {
            if node.attributes["variable"] == "citation-number" {
                let prefix = node.attributes["prefix"] ?? groupPrefix ?? ""
                let suffix = node.attributes["suffix"] ?? groupSuffix ?? ""
                return (prefix, suffix)
            }
            if let macro = node.attributes["macro"], !visited.contains(macro),
               let target = macros[macro] {
                var next = visited
                next.insert(macro)
                if let found = citationNumberAffixes(
                    target, macros: macros, visited: next,
                    groupPrefix: groupPrefix, groupSuffix: groupSuffix
                ) { return found }
            }
        }
        let nextPrefix = node.name == "group"
            ? (node.attributes["prefix"] ?? groupPrefix)
            : groupPrefix
        let nextSuffix = node.name == "group"
            ? (node.attributes["suffix"] ?? groupSuffix)
            : groupSuffix
        for child in node.children {
            if let found = citationNumberAffixes(
                child, macros: macros, visited: visited,
                groupPrefix: nextPrefix, groupSuffix: nextSuffix
            ) { return found }
        }
        return nil
    }

    // MARK: Rendering

    /// Formats one bibliography entry in citation order. The style's
    /// bibliography layout owns punctuation and the leading number.
    public func renderBibliographyEntry(_ item: CSLItem, number: Int) -> String {
        guard let layout = bibliographyLayout else {
            return "[\(number)] \(item.authors.map(\.sortedDisplay).joined(separator: ", ")) \(item.title ?? "")."
                .trimmingCharacters(in: .whitespaces)
        }
        let context = RenderContext(
            item: item, number: number,
            etAlMin: bibliographyEtAlMin, etAlUseFirst: bibliographyEtAlUseFirst,
            isBibliography: true, locator: nil, depth: 0
        )
        return render(layout, context: context, isLayout: true)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Evaluation

    private struct RenderContext {
        let item: CSLItem
        let number: Int
        let etAlMin: Int?
        let etAlUseFirst: Int?
        let isBibliography: Bool
        let locator: String?
        let depth: Int
        func deeper() -> RenderContext {
            RenderContext(
                item: item, number: number, etAlMin: etAlMin, etAlUseFirst: etAlUseFirst,
                isBibliography: isBibliography, locator: locator, depth: depth + 1
            )
        }
    }

    private func render(_ node: CSLNode, context: RenderContext, isLayout: Bool = false) -> String {
        guard context.depth < 48 else { return "" }
        switch node.name {
        case "layout":
            let joined = renderChildren(node.children, context: context, delimiter: node.attributes["delimiter"] ?? "")
            return applyAffixes(joined, to: node)
        case "text":
            return renderText(node, context: context)
        case "group":
            let variables = Self.calledVariables(in: node, macros: macros, visited: [])
            if !variables.isEmpty, !variables.contains(where: { hasVariable($0, context: context) }) {
                return ""
            }
            let joined = renderChildren(node.children, context: context, delimiter: node.attributes["delimiter"] ?? "")
            guard !joined.isEmpty else { return "" }
            return applyAffixes(joined, to: node)
        case "names":
            return renderNames(node, context: context)
        case "date":
            return renderDate(node, context: context)
        case "number":
            return renderNumber(node, context: context)
        case "label":
            return renderLabel(node, context: context)
        case "choose":
            return renderChoose(node, context: context)
        case "substitute":
            return renderChildren(node.children, context: context, delimiter: "")
        default:
            let joined = renderChildren(node.children, context: context, delimiter: node.attributes["delimiter"] ?? "")
            return joined.isEmpty ? "" : applyAffixes(joined, to: node)
        }
    }

    private func renderChildren(_ children: [CSLNode], context: RenderContext, delimiter: String) -> String {
        let next = context.deeper()
        var parts: [String] = []
        for child in children {
            let text = render(child, context: next)
            if !text.isEmpty { parts.append(text) }
        }
        return parts.joined(separator: delimiter)
    }

    private func renderText(_ node: CSLNode, context: RenderContext) -> String {
        var value = ""
        if let variable = node.attributes["variable"] {
            value = variableValue(variable, form: node.attributes["form"], context: context)
        } else if let macro = node.attributes["macro"] {
            if let target = macros[macro] {
                value = renderChildren(target.children, context: context, delimiter: target.attributes["delimiter"] ?? "")
                value = applyTextCase(value, textCase: target.attributes["text-case"])
            }
        } else if let term = node.attributes["term"] {
            value = termText(term, form: node.attributes["form"] ?? "long", plural: node.attributes["plural"] == "true")
        } else if let literal = node.attributes["value"] {
            value = literal
        }
        guard !value.isEmpty else { return "" }
        if node.attributes["strip-periods"] == "true" {
            value = value.replacingOccurrences(of: ".", with: "")
        }
        value = applyTextCase(value, textCase: node.attributes["text-case"])
        if node.attributes["quotes"] == "true" {
            value = "“\(value)”"
        }
        var rendered = applyAffixes(value, to: node)
        if context.isBibliography,
           node.attributes["variable"] == "citation-number",
           bibliographySecondFieldAlign,
           !rendered.hasSuffix(" ") {
            rendered += " "
        }
        return rendered
    }

    /// Every item variable a subtree asks about, following macros with a
    /// cycle guard. Used for CSL's group suppression rule.
    private static func calledVariables(
        in node: CSLNode, macros: [String: CSLNode], visited: Set<String>
    ) -> Set<String> {
        var result: Set<String> = []
        func visit(_ node: CSLNode, visited: Set<String>) {
            switch node.name {
            case "text", "number", "label", "date", "names":
                if let variable = node.attributes["variable"] {
                    for token in variable.split(whereSeparator: \.isWhitespace) {
                        result.insert(String(token))
                    }
                }
                if node.name == "text", let macro = node.attributes["macro"], !visited.contains(macro),
                   let target = macros[macro] {
                    var next = visited
                    next.insert(macro)
                    for child in target.children { visit(child, visited: next) }
                }
            default:
                break
            }
            for child in node.children { visit(child, visited: visited) }
        }
        visit(node, visited: visited)
        return result
    }

    private func variableValue(_ variable: String, form: String?, context: RenderContext) -> String {
        switch variable {
        case "citation-number":
            return String(context.number)
        case "locator":
            return context.locator ?? ""
        case "author", "editor", "translator":
            let names = context.item.names(for: variable)
            return names.isEmpty ? "" : names.map(\.sortedDisplay).joined(separator: ", ")
        case "issued", "accessed":
            guard let date = context.item.dateValue(for: variable) else { return "" }
            return date.literal ?? date.year.map(String.init) ?? ""
        case "page":
            return context.item.pages ?? ""
        case "volume":
            return context.item.volume ?? ""
        case "issue":
            return context.item.issue ?? ""
        case "number":
            return context.item.extra["number"] ?? ""
        case "title":
            if form == "short", let short = context.item.titleShort { return short }
            return context.item.title ?? ""
        case "container-title":
            if form == "short", let short = context.item.containerTitleShort { return short }
            return context.item.containerTitle ?? ""
        case "publisher-place":
            return context.item.publisherPlace ?? ""
        case "publisher":
            return context.item.publisher ?? ""
        case "DOI":
            return context.item.doi ?? ""
        case "URL":
            return context.item.url ?? ""
        default:
            return context.item.stringValue(for: variable) ?? ""
        }
    }

    // MARK: Names

    private func renderNames(_ node: CSLNode, context: RenderContext) -> String {
        let variables = (node.attributes["variable"] ?? "author").split(separator: " ").map(String.init)
        var chosen: (String, [CitationName])?
        for variable in variables {
            let names = context.item.names(for: variable)
            if !names.isEmpty {
                chosen = (variable, names)
                break
            }
        }
        guard let (chosenVariable, names) = chosen else {
            for child in node.children where child.name == "substitute" {
                let substituted = renderChildren(child.children, context: context, delimiter: "")
                if !substituted.isEmpty { return applyAffixes(substituted, to: node) }
            }
            return ""
        }

        let nameNode = node.children.first { $0.name == "name" }
        let nameText = formatNames(names, attrs: nameNode?.attributes ?? [:], context: context)
        var parts: [String] = []
        var insertedName = false
        for child in node.children {
            if child.name == "name" {
                if !nameText.isEmpty { parts.append(applyAffixes(nameText, to: nameNode ?? child)) }
                insertedName = true
            } else if child.name == "substitute" {
                continue
            } else if child.name == "et-al" {
                continue
            } else if child.name == "label" {
                var labelContext = child
                if labelContext.attributes["variable"] == nil {
                    var attrs = labelContext.attributes
                    attrs["variable"] = chosenVariable
                    labelContext = CSLNode(name: child.name, attributes: attrs, children: child.children, text: child.text)
                }
                let rendered = renderLabel(labelContext, context: context)
                if !rendered.isEmpty { parts.append(rendered) }
            } else {
                let rendered = render(child, context: context)
                if !rendered.isEmpty { parts.append(rendered) }
            }
        }
        if !insertedName, !nameText.isEmpty { parts.insert(nameText, at: 0) }
        let joined = parts.joined()
        return joined.isEmpty ? "" : applyAffixes(joined, to: node)
    }

    private func formatNames(_ names: [CitationName], attrs: [String: String], context: RenderContext) -> String {
        let form = attrs["form"] ?? "long"
        if form == "count" { return String(names.count) }
        let delimiter = attrs["delimiter"] ?? ", "
        let andKind = attrs["and"]
        let initializeWith = attrs["initialize-with"]
        let sortOrder = attrs["name-as-sort-order"]
        let sortSeparator = attrs["sort-separator"] ?? ", "
        let etAlMin = attrs["et-al-min"].flatMap(Int.init) ?? context.etAlMin
        let etAlUseFirst = attrs["et-al-use-first"].flatMap(Int.init) ?? context.etAlUseFirst ?? 1
        let etAlUseLast = attrs["et-al-use-last"] == "true"

        var shown = names
        var usedEtAl = false
        if let minimum = etAlMin, minimum > 0, names.count >= minimum {
            let useFirst = max(1, etAlUseFirst)
            if names.count > useFirst {
                shown = Array(names.prefix(useFirst))
                usedEtAl = true
            }
        }

        let formatted = shown.enumerated().map { index, name in
            formatName(name, form: form, initializeWith: initializeWith,
                       sortOrder: sortOrder, sortSeparator: sortSeparator, index: index)
        }

        var result: String
        if formatted.count <= 1 {
            result = formatted.first ?? ""
        } else if let andKind {
            let conjunction = andKind == "symbol" ? "&" : termText("and", form: "long")
            let head = formatted.dropLast()
            if formatted.count == 2 {
                result = "\(head.first ?? "") \(conjunction) \(formatted.last ?? "")"
            } else {
                result = head.joined(separator: delimiter) + delimiter + conjunction + " " + (formatted.last ?? "")
            }
        } else {
            result = formatted.joined(separator: delimiter)
        }

        if usedEtAl {
            let etAl = termText("et-al", form: "long")
            if etAlUseLast, let last = names.last {
                let lastName = formatName(last, form: form, initializeWith: initializeWith,
                                          sortOrder: sortOrder, sortSeparator: sortSeparator, index: names.count - 1)
                result += delimiter + "… " + lastName + " " + etAl
            } else if result.isEmpty {
                result = etAl
            } else {
                result += formatted.count == 1 ? " " + etAl : delimiter + etAl
            }
        }
        return result
    }

    private func formatName(
        _ name: CitationName, form: String, initializeWith: String?,
        sortOrder: String?, sortSeparator: String, index: Int
    ) -> String {
        if !name.literal.isEmpty { return name.literal }
        if form == "short" {
            return name.family.nonEmpty ?? name.given.nonEmpty ?? ""
        }
        let given: String
        if let initializeWith {
            given = CitationName.initialize(name.given, with: initializeWith)
        } else {
            given = name.given.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let family = name.family.trimmingCharacters(in: .whitespacesAndNewlines)
        let inverted = sortOrder == "all" || (sortOrder == "first" && index == 0)
        if inverted {
            if family.isEmpty { return given }
            if given.isEmpty { return family }
            return family + sortSeparator + given
        }
        if family.isEmpty { return given }
        if given.isEmpty { return family }
        return given + " " + family
    }

    // MARK: Dates

    private func renderDate(_ node: CSLNode, context: RenderContext) -> String {
        guard let variable = node.attributes["variable"],
              let date = context.item.dateValue(for: variable), !date.isEmpty else { return "" }
        if let literal = date.literal, date.year == nil {
            let value = node.attributes["form"] == "numeric" ? literal : literal
            return applyAffixes(value, to: node)
        }
        let parts = node.children.filter { $0.name == "date-part" }
        let effective = parts.isEmpty
            ? [CSLNode(name: "date-part", attributes: ["name": "year"], children: [], text: "")]
            : parts
        var rendered: [String] = []
        for part in effective {
            let name = part.attributes["name"] ?? "year"
            let form = part.attributes["form"] ?? "long"
            var text = ""
            switch name {
            case "year":
                if let year = date.year {
                    text = form == "short" ? String(year % 100) : String(year)
                }
            case "month":
                if let month = date.month, (1...12).contains(month) {
                    switch form {
                    case "numeric": text = String(month)
                    case "numeric-leading-zeros": text = String(format: "%02d", month)
                    case "short": text = Self.monthShortNames[month - 1]
                    default: text = Self.monthLongNames[month - 1]
                    }
                }
            case "day":
                if let day = date.day {
                    switch form {
                    case "ordinal": text = ordinal(day)
                    case "numeric-leading-zeros": text = String(format: "%02d", day)
                    default: text = String(day)
                    }
                }
            default:
                text = ""
            }
            guard !text.isEmpty else { continue }
            text = applyTextCase(text, textCase: part.attributes["text-case"])
            rendered.append(applyAffixes(text, to: part))
        }
        let joined = rendered.joined(separator: node.attributes["delimiter"] ?? "")
        return joined.isEmpty ? "" : applyAffixes(joined, to: node)
    }

    private static let monthShortNames = ["Jan.", "Feb.", "Mar.", "Apr.", "May", "Jun.",
                                          "Jul.", "Aug.", "Sep.", "Oct.", "Nov.", "Dec."]
    private static let monthLongNames = ["January", "February", "March", "April", "May", "June",
                                         "July", "August", "September", "October", "November", "December"]

    // MARK: Number and label

    private func renderNumber(_ node: CSLNode, context: RenderContext) -> String {
        guard let variable = node.attributes["variable"] else { return "" }
        let raw = variableValue(variable, form: nil, context: context)
        guard !raw.isEmpty else { return "" }
        let form = node.attributes["form"] ?? "numeric"
        var text = raw
        switch form {
        case "ordinal":
            if let value = Int(raw) { text = ordinal(value) }
        case "long-ordinal":
            if let value = Int(raw) { text = ordinal(value) }
        case "roman":
            if let value = Int(raw) { text = roman(value) }
        default:
            break
        }
        return applyAffixes(text, to: node)
    }

    private func renderLabel(_ node: CSLNode, context: RenderContext) -> String {
        guard let variable = node.attributes["variable"] else { return "" }
        let value: String
        if variable == "locator" {
            value = context.locator ?? ""
        } else if variable == "page" {
            value = context.item.pages ?? ""
        } else if variable == "author" || variable == "editor" || variable == "translator" {
            let names = context.item.names(for: variable)
            guard !names.isEmpty else { return "" }
            value = String(names.count)
        } else {
            value = context.item.stringValue(for: variable) ?? ""
        }
        guard !value.isEmpty else { return "" }
        let plural = isPlural(value, variable: variable, context: context)
        let form = node.attributes["form"] ?? "short"
        let termName: String
        switch variable {
        case "page": termName = "page"
        case "locator": termName = "page"
        case "volume": termName = "volume"
        case "issue": termName = "issue"
        case "number": termName = "issue"
        case "editor": termName = "editor"
        case "translator": termName = "translator"
        case "edition": termName = "edition"
        case "chapter": termName = "chapter"
        case "section": termName = "section"
        case "paragraph": termName = "paragraph"
        case "figure": termName = "figure"
        case "table": termName = "table"
        case "part": termName = "part"
        case "note": termName = "note"
        default: termName = variable
        }
        let text = termText(termName, form: form, plural: plural)
        guard !text.isEmpty else { return "" }
        return applyAffixes(text, to: node)
    }

    private func isPlural(_ value: String, variable: String, context: RenderContext) -> Bool {
        if variable == "author" || variable == "editor" || variable == "translator" {
            return (Int(value) ?? 0) > 1
        }
        if value.contains("-") || value.contains("–") || value.contains(",") || value.contains("&") {
            return true
        }
        return value.split(whereSeparator: \.isWhitespace).count > 1
    }

    // MARK: Conditional branches

    private func renderChoose(_ node: CSLNode, context: RenderContext) -> String {
        for child in node.children {
            switch child.name {
            case "if", "else-if":
                if matchesConditions(child.attributes, context: context) {
                    let rendered = renderChildren(child.children, context: context, delimiter: child.attributes["delimiter"] ?? "")
                    return rendered.isEmpty ? "" : applyAffixes(rendered, to: child)
                }
            case "else":
                let rendered = renderChildren(child.children, context: context, delimiter: child.attributes["delimiter"] ?? "")
                return rendered.isEmpty ? "" : applyAffixes(rendered, to: child)
            default:
                continue
            }
        }
        return ""
    }

    private func matchesConditions(_ attrs: [String: String], context: RenderContext) -> Bool {
        let match = attrs["match"] ?? "all"
        var results: [Bool] = []
        if let variables = attrs["variable"] {
            for token in variables.split(whereSeparator: \.isWhitespace).map(String.init) {
                results.append(hasVariable(token, context: context))
            }
        }
        if let types = attrs["type"] {
            for token in types.split(whereSeparator: \.isWhitespace).map(String.init) {
                results.append(context.item.type.lowercased() == token.lowercased())
            }
        }
        if let numeric = attrs["is-numeric"] {
            for token in numeric.split(whereSeparator: \.isWhitespace).map(String.init) {
                let value = variableValue(token, form: nil, context: context)
                let hasDigit = value.rangeOfCharacter(from: .decimalDigits) != nil
                results.append(hasDigit)
            }
        }
        if let locator = attrs["locator"] {
            let present = !(context.locator ?? "").isEmpty
            for _ in locator.split(whereSeparator: \.isWhitespace) { results.append(present) }
        }
        guard !results.isEmpty else { return true }
        switch match {
        case "any": return results.contains(true)
        case "none": return results.allSatisfy { !$0 }
        default: return results.allSatisfy { $0 }
        }
    }

    private func hasVariable(_ variable: String, context: RenderContext) -> Bool {
        switch variable {
        case "citation-number": return true
        case "locator": return !(context.locator ?? "").isEmpty
        case "author", "editor", "translator": return !context.item.names(for: variable).isEmpty
        case "issued", "accessed": return !(context.item.dateValue(for: variable)?.isEmpty ?? true)
        case "page": return !(context.item.pages ?? "").isEmpty
        default: return !(context.item.stringValue(for: variable) ?? "").isEmpty
        }
    }

    // MARK: Text helpers

    private func applyAffixes(_ value: String, to node: CSLNode) -> String {
        guard !value.isEmpty else { return "" }
        let prefix = node.attributes["prefix"] ?? ""
        let suffix = node.attributes["suffix"] ?? ""
        return prefix + value + suffix
    }

    private func applyTextCase(_ value: String, textCase: String?) -> String {
        guard let textCase else { return value }
        switch textCase {
        case "uppercase": return value.uppercased()
        case "lowercase": return value.lowercased()
        case "capitalize-first":
            guard let first = value.first else { return value }
            return String(first).uppercased() + value.dropFirst()
        case "capitalize-all":
            return value.split(separator: " ", omittingEmptySubsequences: false)
                .map { word -> String in
                    guard let first = word.first else { return String(word) }
                    return String(first).uppercased() + word.dropFirst()
                }
                .joined(separator: " ")
        case "title":
            return titleCase(value)
        default:
            return value
        }
    }

    private func titleCase(_ value: String) -> String {
        let minor: Set<String> = ["a", "an", "and", "as", "at", "but", "by", "for", "from", "in",
                                  "into", "of", "on", "or", "the", "to", "with"]
        let words = value.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        return words.enumerated().map { index, word in
            if word.isEmpty { return word }
            if index > 0, index < words.count - 1, minor.contains(word.lowercased()) { return word.lowercased() }
            guard let first = word.first else { return word }
            return String(first).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    private func termText(_ name: String, form: String = "long", plural: Bool = false) -> String {
        if plural {
            if let pluralKey = terms["\(name)|\(form)|multiple"], !pluralKey.isEmpty { return pluralKey }
            if let pluralKey = terms["\(name)|\(form)"], !pluralKey.isEmpty { return pluralKey }
            if let single = terms["\(name)|\(form)|single"], !single.isEmpty {
                return single.hasSuffix(".") ? single + "." : single
            }
            if let long = terms["\(name)|long"], !long.isEmpty {
                return long.hasSuffix("s") ? long : long + "s"
            }
        } else {
            if let single = terms["\(name)|\(form)|single"], !single.isEmpty { return single }
            if let exact = terms["\(name)|\(form)"], !exact.isEmpty { return exact }
        }
        if form != "long" {
            return termText(name, form: "long", plural: plural)
        }
        return ""
    }

    private func ordinal(_ value: Int) -> String {
        let mod100 = abs(value) % 100
        if (11...13).contains(mod100) { return "\(value)th" }
        switch abs(value) % 10 {
        case 1: return "\(value)st"
        case 2: return "\(value)nd"
        case 3: return "\(value)rd"
        default: return "\(value)th"
        }
    }

    private func roman(_ value: Int) -> String {
        guard value > 0 else { return String(value) }
        let table: [(Int, String)] = [
            (1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"),
            (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i"),
        ]
        var remaining = value
        var out = ""
        for (amount, symbol) in table {
            while remaining >= amount {
                out += symbol
                remaining -= amount
            }
        }
        return out
    }

    // MARK: Built-in defaults

    static let defaults: [String: String] = [
        "and|long": "and",
        "et-al|long": "et al.",
        "page|long|single": "page",
        "page|long|multiple": "pages",
        "page|short|single": "p.",
        "page|short|multiple": "pp.",
        "volume|long|single": "volume",
        "volume|long|multiple": "volumes",
        "volume|short|single": "vol.",
        "volume|short|multiple": "vols.",
        "issue|long|single": "issue",
        "issue|long|multiple": "issues",
        "issue|short|single": "no.",
        "issue|short|multiple": "nos.",
        "edition|long|single": "edition",
        "edition|long|multiple": "editions",
        "edition|short|single": "ed.",
        "edition|short|multiple": "eds.",
        "editor|long|single": "editor",
        "editor|long|multiple": "editors",
        "editor|short|single": "ed.",
        "editor|short|multiple": "eds.",
        "translator|long|single": "translator",
        "translator|long|multiple": "translators",
        "translator|short|single": "trans.",
        "translator|short|multiple": "trans.",
        "chapter|long|single": "chapter",
        "chapter|long|multiple": "chapters",
        "chapter|short|single": "chap.",
        "chapter|short|multiple": "chaps.",
        "section|long|single": "section",
        "section|long|multiple": "sections",
        "section|short|single": "sec.",
        "section|short|multiple": "secs.",
        "paragraph|long|single": "paragraph",
        "paragraph|long|multiple": "paragraphs",
        "paragraph|short|single": "para.",
        "paragraph|short|multiple": "paras.",
        "figure|long|single": "figure",
        "figure|long|multiple": "figures",
        "figure|short|single": "fig.",
        "figure|short|multiple": "figs.",
        "table|long|single": "table",
        "table|long|multiple": "tables",
        "table|short|single": "tbl.",
        "table|short|multiple": "tbls.",
        "part|long|single": "part",
        "part|long|multiple": "parts",
        "part|short|single": "pt.",
        "part|short|multiple": "pts.",
        "note|long|single": "note",
        "note|long|multiple": "notes",
        "note|short|single": "n.",
        "note|short|multiple": "nn.",
        "number|long|single": "number",
        "number|long|multiple": "numbers",
        "number|short|single": "no.",
        "number|short|multiple": "nos.",
        "no date|long": "no date",
        "accessed|long": "accessed",
        "online|long": "online",
        "retrieved|long": "retrieved",
        "from|long": "from",
        "in press|long": "in press",
        "forthcoming|long": "forthcoming",
    ]
}

// MARK: - XML tree

struct CSLNode: Sendable, Equatable {
    var name: String
    var attributes: [String: String]
    var children: [CSLNode]
    var text: String
}

enum XMLTree {
    static func parse(_ xml: String) -> CSLNode? {
        guard let data = xml.data(using: .utf8) else { return nil }
        let parser = XMLParser(data: data)
        let delegate = Builder()
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else { return nil }
        return delegate.roots.first
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var stack: [CSLNode] = []
        var roots: [CSLNode] = []

        func parser(
            _ parser: XMLParser, didStartElement elementName: String,
            namespaceURI: String?, qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            var normalized: [String: String] = [:]
            for (key, value) in attributeDict {
                normalized[key.lowercased()] = value
            }
            stack.append(CSLNode(name: elementName.lowercased(), attributes: normalized, children: [], text: ""))
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard !stack.isEmpty else { return }
            stack[stack.count - 1].text += string
        }

        func parser(
            _ parser: XMLParser, didEndElement elementName: String,
            namespaceURI: String?, qualifiedName qName: String?
        ) {
            guard !stack.isEmpty else { return }
            let node = stack.removeLast()
            if stack.isEmpty {
                roots.append(node)
            } else {
                stack[stack.count - 1].children.append(node)
            }
        }
    }
}

// MARK: - Built-in numeric style

/// A compact IEEE-like numeric style owned by Downright. A supplied `csl:`
/// file replaces it; this keeps citation rendering useful with only a
/// bibliography file in front matter.
let builtInStyleXML = """
<?xml version="1.0" encoding="utf-8"?>
<style xmlns="http://purl.org/net/xbiblio/csl" class="in-text" version="1.0" default-locale="en-US">
  <info>
    <title>Downright Numeric</title>
    <id>https://downright.local/styles/downright-numeric</id>
  </info>
  <citation>
    <layout prefix="[" suffix="]" delimiter=", ">
      <text variable="citation-number"/>
    </layout>
  </citation>
  <bibliography>
    <layout suffix=".">
      <text variable="citation-number" prefix="[" suffix="] "/>
      <group delimiter=". ">
        <names variable="author">
          <name name-as-sort-order="all" sort-separator=", " initialize-with=". " delimiter=", " and="text"/>
        </names>
        <names variable="editor">
          <name name-as-sort-order="all" sort-separator=", " initialize-with=". " delimiter=", " and="text"/>
          <label variable="editor" form="short" prefix=", "/>
        </names>
        <text variable="title"/>
        <choose>
          <if variable="container-title">
            <group delimiter=", ">
              <text variable="container-title"/>
              <group delimiter=" ">
                <label variable="volume" form="short"/>
                <text variable="volume"/>
              </group>
              <group delimiter=" ">
                <label variable="issue" form="short"/>
                <text variable="issue"/>
              </group>
              <group delimiter=" ">
                <label variable="page" form="short"/>
                <text variable="page"/>
              </group>
            </group>
          </if>
          <else>
            <group delimiter=": ">
              <text variable="publisher-place"/>
              <group delimiter=", ">
                <text variable="publisher"/>
                <text variable="edition" prefix=""/>
              </group>
            </group>
            <group delimiter=" ">
              <label variable="page" form="short"/>
              <text variable="page"/>
            </group>
          </else>
        </choose>
        <date variable="issued">
          <date-part name="year"/>
        </date>
        <text variable="DOI" prefix="doi:"/>
        <text variable="URL"/>
      </group>
    </layout>
  </bibliography>
</style>
"""
