import Foundation

/// Resolves every citation in a parsed document against a bibliography and
/// CSL style. Pure and deterministic: numbering follows first appearance in
/// source order, and nothing here mutates the document or reads files.
public enum CitationProcessor {
    public static func resolve(
        document: ParsedDocument,
        library: CitationLibrary
    ) -> CitationResolution {
        let occurrences = citations(in: document)
        guard !occurrences.isEmpty else {
            return CitationResolution(warnings: library.warnings)
        }

        // Case-insensitive fallback keeps hand-written `[@Doe2020]` matching a
        // BibTeX key the author capitalised differently, while exact keys win.
        var lowerLookup: [String: String] = [:]
        for key in library.items.keys.sorted() where lowerLookup[key.lowercased()] == nil {
            lowerLookup[key.lowercased()] = key
        }
        func resolvedKey(_ key: String) -> String? {
            if library.items[key] != nil { return key }
            return lowerLookup[key.lowercased()]
        }

        // Pass 1: number known keys every time they first appear, and collect
        // missing keys for the tooltip and warnings.
        var keyToNumber: [String: Int] = [:]
        var orderedKeys: [String] = []
        var missing: [String] = []
        for occurrence in occurrences {
            for item in occurrence.group.items {
                guard let key = resolvedKey(item.key) else {
                    if !missing.contains(item.key), !keyToNumber.keys.contains(where: { $0.caseInsensitiveCompare(item.key) == .orderedSame }) {
                        missing.append(item.key)
                    }
                    continue
                }
                if keyToNumber[key] == nil {
                    keyToNumber[key] = orderedKeys.count + 1
                    orderedKeys.append(key)
                }
            }
        }

        // Pass 2: format bibliography entries in citation order.
        var entries: [BibliographyEntry] = []
        for (index, key) in orderedKeys.enumerated() {
            guard let item = library.items[key] else { continue }
            let number = index + 1
            var text = library.style.renderBibliographyEntry(item, number: number)
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let author = item.authors.first?.sortedDisplay
                let title = item.title ?? item.id
                text = [author, title].compactMap { $0 }.joined(separator: ". ")
                if !text.isEmpty, !text.hasSuffix(".") { text += "." }
                text = "[\(number)] " + text
            }
            entries.append(BibliographyEntry(key: key, number: number, text: text))
        }
        let entryByKey = Dictionary(uniqueKeysWithValues: entries.map { ($0.key, $0) })

        // Pass 3: render each group using the style's numeric layout affixes.
        let layout = library.style.citationNumberLayout ?? CSLStyle.CitationNumberLayout()
        var groups: [CitationGroupDisplay] = []
        var groupWarnings: [String] = []
        for occurrence in occurrences {
            var itemStrings: [String] = []
            var groupKeys: [String] = []
            var groupMissing: [String] = []
            for item in occurrence.group.items {
                let key = resolvedKey(item.key)
                let core: String
                if let key, let number = keyToNumber[key] {
                    groupKeys.append(key)
                    core = item.locator.isEmpty ? String(number) : "\(number), \(item.locator)"
                } else {
                    groupKeys.append(item.key)
                    groupMissing.append(item.key)
                    core = "?"
                    if !groupWarnings.contains(item.key) { groupWarnings.append(item.key) }
                }
                let withPrefix = item.prefix.isEmpty ? core : "\(item.prefix) \(core)"
                let withAffixes = layout.itemPrefix + withPrefix + layout.itemSuffix
                itemStrings.append(withAffixes)
            }
            let joined = itemStrings.joined(separator: layout.delimiter)
            let display = layout.groupPrefix + joined + layout.groupSuffix
            var tips: [String] = []
            for key in groupKeys {
                if let entry = entryByKey[key] {
                    tips.append(entry.text)
                } else {
                    tips.append("Missing citation: \(key)")
                }
            }
            groups.append(CitationGroupDisplay(
                range: occurrence.range,
                keys: groupKeys,
                displayText: display,
                tooltip: tips.joined(separator: "\n"),
                missingKeys: groupMissing
            ))
        }

        var warnings = library.warnings
        for key in missing + groupWarnings where !warnings.contains("Missing citation: \(key)") {
            warnings.append("Missing citation: \(key)")
        }
        return CitationResolution(
            groups: groups,
            entries: entries,
            keyToNumber: keyToNumber,
            warnings: warnings
        )
    }

    public struct Occurrence: Sendable, Equatable {
        public var range: NSRange
        public var group: CitationGroup

        public init(range: NSRange, group: CitationGroup) {
            self.range = range
            self.group = group
        }
    }

    /// Every citation span in source order, including table cells.
    public static func citations(in document: ParsedDocument) -> [Occurrence] {
        var found: [Occurrence] = []
        document.root.walk { block in
            for span in block.inlines {
                span.walk { inline in
                    if case .citation(let group) = inline.kind, inline.range.length > 0 {
                        found.append(Occurrence(range: inline.range, group: group))
                    }
                }
            }
            if case .table(let table) = block.content {
                for row in table.rows {
                    for cell in row.cells {
                        for span in cell.inlines {
                            span.walk { inline in
                                if case .citation(let group) = inline.kind, inline.range.length > 0 {
                                    found.append(Occurrence(range: inline.range, group: group))
                                }
                            }
                        }
                    }
                }
            }
        }
        return found.sorted { $0.range.location < $1.range.location }
    }
}
