import Foundation
import MarkdownCore

/// Reads the document-local bibliography and CSL style named in front matter.
/// Only files inside the document's own folder are eligible, matching the
/// asset-loading boundary used by images and HTML export. Missing or invalid
/// inputs return nil (or a warning plus the built-in numeric style) rather
/// than blocking the document.
final class CitationLibraryLoader {
    private var cachedSignature: String?
    private var cachedLibrary: CitationLibrary?

    private static let maximumFileBytes = 4 * 1024 * 1024
    private static let maximumTotalBytes = 8 * 1024 * 1024

    func resolution(for document: ParsedDocument, documentURL: URL?) -> CitationResolution? {
        guard let frontMatter = document.frontMatter,
              let rawBibliography = frontMatter["bibliography"],
              let bibliography = rawBibliography.nonEmpty,
              let documentURL else {
            return nil
        }
        let cslValue = frontMatter["csl"].flatMap(\.nonEmpty) ?? ""
        let baseDirectory = documentURL.deletingLastPathComponent()
        let signature = [
            baseDirectory.standardizedFileURL.path,
            bibliography,
            cslValue,
        ].joined(separator: "\u{0}")

        let library: CitationLibrary?
        if signature == cachedSignature {
            library = cachedLibrary
        } else {
            library = loadLibrary(
                bibliography: bibliography,
                csl: cslValue,
                baseDirectory: baseDirectory
            )
            cachedSignature = signature
            cachedLibrary = library
        }
        guard let library, !library.items.isEmpty else { return nil }
        let resolution = CitationProcessor.resolve(document: document, library: library)
        return resolution.groups.isEmpty && resolution.entries.isEmpty ? nil : resolution
    }

    private func loadLibrary(
        bibliography: String,
        csl: String,
        baseDirectory: URL
    ) -> CitationLibrary? {
        var warnings: [String] = []
        var items: [String: CSLItem] = [:]
        var remainingBytes = Self.maximumTotalBytes
        let paths = splitList(bibliography)
        guard !paths.isEmpty else { return nil }

        for entry in paths {
            guard let url = confinedURL(for: entry, relativeTo: baseDirectory) else {
                warnings.append("Bibliography not found inside the document folder: \(entry)")
                continue
            }
            guard let data = readBounded(url, remaining: &remainingBytes) else {
                warnings.append("Bibliography could not be read: \(entry)")
                continue
            }
            let parsed: [String: CSLItem]
            switch url.pathExtension.lowercased() {
            case "bib", "bibtex":
                let text = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .isoLatin1)
                    ?? ""
                parsed = BibTeXParser.parse(text)
            case "json":
                parsed = CSLJSONParser.parse(data)
            case "yaml", "yml":
                let text = String(data: data, encoding: .utf8) ?? ""
                parsed = CSLYAMLParser.parse(text)
            default:
                // Sniff common BibTeX/JSON files without a telling extension.
                if let text = String(data: data, encoding: .utf8),
                   text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("@") {
                    parsed = BibTeXParser.parse(text)
                } else {
                    parsed = CSLJSONParser.parse(data)
                }
            }
            if parsed.isEmpty {
                warnings.append("Bibliography had no readable entries: \(entry)")
            }
            items.merge(parsed) { _, new in new }
        }

        guard !items.isEmpty else {
            if !warnings.isEmpty {
                AppLog.write(.info, "citations", warnings.joined(separator: "; "))
            }
            return nil
        }

        var style = CSLStyle.builtIn
        if !csl.isEmpty {
            if let styleURL = confinedURL(for: csl, relativeTo: baseDirectory),
               let data = readBounded(styleURL, remaining: &remainingBytes),
               let text = String(data: data, encoding: .utf8),
               let parsed = CSLStyle.parse(xml: text) {
                if parsed.isNumeric {
                    style = parsed
                } else {
                    warnings.append("Only numeric CSL styles are supported; using the built-in numeric style")
                }
            } else {
                warnings.append("CSL style not found or unreadable inside the document folder: \(csl)")
            }
        }
        return CitationLibrary(items: items, style: style, warnings: warnings)
    }

    private func splitList(_ value: String) -> [String] {
        value.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .map { item in
                var value = item
                if value.count >= 2,
                   (value.hasPrefix("\"") && value.hasSuffix("\""))
                    || (value.hasPrefix("'") && value.hasSuffix("'")) {
                    value = String(value.dropFirst().dropLast())
                }
                return value
            }
            .filter { !$0.isEmpty }
    }

    /// Resolves a relative path and requires the real path to stay under the
    /// document folder, including after following symlinks.
    private func confinedURL(for path: String, relativeTo base: URL) -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("~"),
              !trimmed.contains("://") else { return nil }
        let baseResolved = base.resolvingSymlinksInPath().standardizedFileURL
        let candidate = base.appendingPathComponent(trimmed).standardizedFileURL
        let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
        let prefix = baseResolved.path.hasSuffix("/") ? baseResolved.path : baseResolved.path + "/"
        guard resolved.path.hasPrefix(prefix) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { return nil }
        return resolved
    }

    private func readBounded(_ url: URL, remaining: inout Int) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize,
              size > 0, size <= Self.maximumFileBytes, size <= remaining else { return nil }
        guard let data = try? Data(contentsOf: url), data.count <= Self.maximumFileBytes, data.count <= remaining else {
            return nil
        }
        remaining -= data.count
        return data
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
