import AppKit
import MarkdownCore

/// Converts unresolved `[@key]` source groups into their numbered display
/// text. Display substitutions shorten the rendered span but never touch the
/// document's storage.
enum CitationDisplay {
    static func substitutions(
        in resolution: CitationResolution,
        styleSheet: StyleSheet,
        excluding excludedRange: NSRange?,
        font: ((NSRange) -> NSFont?)? = nil
    ) -> [DisplaySubstitution] {
        resolution.groups.compactMap { group in
            if let excludedRange,
               NSIntersectionRange(group.range, excludedRange).length > 0 {
                return nil
            }
            guard !group.displayText.isEmpty else { return nil }
            let rendered = NSAttributedString(string: group.displayText, attributes: [
                .font: font?(group.range) ?? styleSheet.bodyFont(),
                .foregroundColor: styleSheet.link,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .underlineColor: styleSheet.link.withAlphaComponent(
                    styleSheet.increaseContrast ? 0.75 : 0.35
                ),
                .drCitation: group.keys.joined(separator: "\n"),
                .toolTip: group.tooltip,
            ])
            // A display substitution may not expand past its source range.
            // Very short keys near the hundredth citation can make `[100]`
            // longer than `[@x]`; keep the source literal in that rare case.
            guard rendered.length > 0, rendered.length <= group.range.length else { return nil }
            return .replace(group.range, with: rendered)
        }
    }
}
