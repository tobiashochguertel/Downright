import AppKit
import MarkdownCore

// The render layer's stable surface.  §3.2's "one text surface, three modes" is
// enforced here: a mode is a `DecorationPolicy` value, not a separate code
// path, so Read and Live literally cannot disagree about what the document is.

// MARK: - Modes

public enum RenderMode: String, Codable, Sendable, CaseIterable {
    case read, live, source

    /// Modes exposed by the app. `read` remains decodable so old document
    /// state keeps working, but it now migrates to the editable document view.
    public static let userFacingModes: [RenderMode] = [.live, .source]

    public var normalizedForEditing: RenderMode {
        self == .read ? .live : self
    }

    public var title: String {
        switch self {
        case .read: return "Read"
        case .live: return "Document"
        case .source: return "Source"
        }
    }

    public var policy: DecorationPolicy {
        switch self {
        case .read:
            return DecorationPolicy(
                showsInsertionPoint: false, hidesBlockMarkers: true, hidesInlineMarkers: true,
                revealsAtCaret: false, showsGutterMarkers: false, highlightsMarkers: false,
                rendersFragments: true, collapsesLongCodeBlocks: true
            )
        case .live:
            return DecorationPolicy(
                showsInsertionPoint: true, hidesBlockMarkers: true, hidesInlineMarkers: true,
                revealsAtCaret: true, showsGutterMarkers: true, highlightsMarkers: false,
                rendersFragments: true, collapsesLongCodeBlocks: false
            )
        case .source:
            return DecorationPolicy(
                showsInsertionPoint: true, hidesBlockMarkers: false, hidesInlineMarkers: false,
                revealsAtCaret: false, showsGutterMarkers: false, highlightsMarkers: true,
                rendersFragments: false, collapsesLongCodeBlocks: false
            )
        }
    }
}

/// Temporary source visibility inside the one editable document surface.
///
/// `RenderMode` remains the low-level decoration contract used by Quick Look,
/// previews, and tests.  The app presents one Document surface and moves into
/// these explicit, transient focus states only when the user asks to inspect
/// or edit raw Markdown.
public enum SourceFocus: Equatable, Sendable {
    case none
    case scoped(NSRange)
    case document

    public var range: NSRange? {
        guard case .scoped(let range) = self else { return nil }
        return range
    }
}

public struct DecorationPolicy: Sendable, Equatable {
    public var showsInsertionPoint: Bool
    /// `#`, `>`, `-`, `1.` removed from the text run.  In Live mode they
    /// reappear in the gutter (§6.1a) — never inline, which is what keeps the
    /// line height and horizontal origin stable.
    public var hidesBlockMarkers: Bool
    public var hidesInlineMarkers: Bool
    /// Per-span reveal of inline markers around the caret (§6.1b).
    public var revealsAtCaret: Bool
    /// When enabled, secondary insertion carets reveal their own inline
    /// markers too. The default keeps multi-caret edits reflow-free.
    public var revealsAtAllCursors: Bool
    public var showsGutterMarkers: Bool
    /// Source mode styles markers instead of hiding them.
    public var highlightsMarkers: Bool
    /// Math, mermaid, tables, images render as objects rather than source.
    public var rendersFragments: Bool
    public var collapsesLongCodeBlocks: Bool

    public init(
        showsInsertionPoint: Bool, hidesBlockMarkers: Bool, hidesInlineMarkers: Bool,
        revealsAtCaret: Bool, showsGutterMarkers: Bool, highlightsMarkers: Bool,
        rendersFragments: Bool, collapsesLongCodeBlocks: Bool,
        revealsAtAllCursors: Bool = false
    ) {
        self.showsInsertionPoint = showsInsertionPoint
        self.hidesBlockMarkers = hidesBlockMarkers
        self.hidesInlineMarkers = hidesInlineMarkers
        self.revealsAtCaret = revealsAtCaret
        self.revealsAtAllCursors = revealsAtAllCursors
        self.showsGutterMarkers = showsGutterMarkers
        self.highlightsMarkers = highlightsMarkers
        self.rendersFragments = rendersFragments
        self.collapsesLongCodeBlocks = collapsesLongCodeBlocks
    }
}

public enum MarkdownRevealPolicy: String, Codable, Sendable, CaseIterable {
    case never
    case primaryCaret
    case allCursors
}

/// Bounded renderer-owned controls for app controllers and extensions. The
/// renderer does not persist these values or depend on DownrightApp.
public struct MarkdownRenderConfiguration: Codable, Sendable, Equatable {
    public var showInvisibles: Bool
    public var revealPolicy: MarkdownRevealPolicy
    public var typographicSubstitution: Bool
    public var typewriterScrolling: Bool
    /// Presents source-wrapped prose as one visual paragraph without changing
    /// the Markdown bytes. Kept as a renderer setting so dogfooding has an
    /// escape hatch if a document relies on physical line boundaries.
    public var reflowHardWrappedParagraphs: Bool
    /// Treats a single source newline inside a paragraph as a line break
    /// instead of CommonMark's space. Soft breaks become display-only line
    /// separators; the bytes on disk never change.
    public var preserveSoftLineBreaks: Bool
    /// Leaves a table rendered when the caret enters it, instead of swapping
    /// the block to its Markdown source. Typing inside it still reveals the
    /// source, so the reader can see what they are changing.
    public var keepTablesRendered: Bool
    /// Leaves a Mermaid or PlantUML diagram rendered when the caret enters it
    /// or it is clicked. Typing inside the fence still reveals the source,
    /// exactly as it does for a kept-rendered table.
    public var keepDiagramsRendered: Bool
    public var largeFileThresholdMegabytes: Int {
        didSet { largeFileThresholdMegabytes = min(1024, max(1, largeFileThresholdMegabytes)) }
    }
    public var codeCollapseThreshold: Int {
        didSet { codeCollapseThreshold = min(10_000, max(1, codeCollapseThreshold)) }
    }

    public init(
        showInvisibles: Bool = false,
        revealPolicy: MarkdownRevealPolicy = .primaryCaret,
        typographicSubstitution: Bool = false,
        typewriterScrolling: Bool = false,
        reflowHardWrappedParagraphs: Bool = true,
        preserveSoftLineBreaks: Bool = false,
        keepTablesRendered: Bool = false,
        keepDiagramsRendered: Bool = false,
        codeCollapseThreshold: Int = RenderMetrics.codeCollapseLineCount,
        largeFileThresholdMegabytes: Int = 5
    ) {
        self.showInvisibles = showInvisibles
        self.revealPolicy = revealPolicy
        self.typographicSubstitution = typographicSubstitution
        self.typewriterScrolling = typewriterScrolling
        self.reflowHardWrappedParagraphs = reflowHardWrappedParagraphs
        self.preserveSoftLineBreaks = preserveSoftLineBreaks
        self.keepTablesRendered = keepTablesRendered
        self.keepDiagramsRendered = keepDiagramsRendered
        self.codeCollapseThreshold = min(10_000, max(1, codeCollapseThreshold))
        self.largeFileThresholdMegabytes = min(1024, max(1, largeFileThresholdMegabytes))
    }
}

// MARK: - Custom attributes
//
// All decoration is carried as attributes on the text storage.  The §14 warning
// about TextKit 2 rendering attributes being unreliable is taken literally:
// nothing dynamic goes through `NSTextLayoutManager.addRenderingAttribute`.

extension NSAttributedString.Key {
    /// Marks a range as a syntax marker the display string omits.
    public static let drHidden = NSAttributedString.Key("drHidden")
    /// Marks a syntax marker that is currently *shown* (source mode, or
    /// revealed at the caret) so it can be dimmed rather than styled as text.
    public static let drMarker = NSAttributedString.Key("drMarker")
    /// `FragmentPayload` for ranges that render as an object.
    public static let drFragment = NSAttributedString.Key("drFragment")
    /// Heading level, for the gutter and the breadcrumb.
    public static let drHeading = NSAttributedString.Key("drHeading")
    /// `String` link destination — ours, not `.link`, so we control activation.
    public static let drLink = NSAttributedString.Key("drLink")
    /// `PathToken`, with `drPathExists` deciding the styling (§8.4).
    public static let drPathToken = NSAttributedString.Key("drPathToken")
    public static let drPathExists = NSAttributedString.Key("drPathExists")
    /// `Bool` — checkbox state, for hit testing a click on the glyph.
    public static let drCheckbox = NSAttributedString.Key("drCheckbox")
    /// `ChangeKind.rawValue` for change highlighting (§8.1).
    public static let drChange = NSAttributedString.Key("drChange")
    /// `String` — text an external write removed, held on the character at the
    /// join point.  A deletion has no range of its own in the new buffer, so
    /// this is the only place the removed bytes survive for the reader (§8.1).
    public static let drChangeGhost = NSAttributedString.Key("drChangeGhost")
    /// Footnote or reference-link identifier, for hover popovers.
    public static let drReference = NSAttributedString.Key("drReference")
    /// Newline-separated citation keys under a rendered `[n]` citation. Used
    /// for hover tooltips and to jump to the generated bibliography entry.
    public static let drCitation = NSAttributedString.Key("drCitation")
    /// `CGFloat` — on an inline image's attachment, its height in points.  A
    /// paragraph holding one taller than its line lets that line grow instead
    /// of clipping the picture to the baseline grid.
    public static let drInlineImageHeight = NSAttributedString.Key("drInlineImageHeight")
    /// Set on ranges elided by structural zoom (§5.2) or folding.
    public static let drElided = NSAttributedString.Key("drElided")
    /// `String` gutter marker text drawn in the left rail in Live mode.
    public static let drGutterMarker = NSAttributedString.Key("drGutterMarker")
    /// Search-hit marking, kept distinct from selection.
    public static let drSearchHit = NSAttributedString.Key("drSearchHit")
    public static let drCurrentSearchHit = NSAttributedString.Key("drCurrentSearchHit")
    /// Current word spoken by the system speech synthesizer.
    public static let drSpeechHighlight = NSAttributedString.Key("drSpeechHighlight")
    /// Inline-code content that receives a padded rounded background.
    public static let drInlineCode = NSAttributedString.Key("drInlineCode")
    /// Leading/trailing air reserved around an inline code span by the
    /// decoration pass. The pill reads these to align its painted band with
    /// the layout and to correct TextKit's half-kern glyph-offset quirk on the
    /// first glyph after a kerned neighbour.
    public static let drInlineCodeLead = NSAttributedString.Key("drInlineCodeLead")
    public static let drInlineCodeTrail = NSAttributedString.Key("drInlineCodeTrail")
    /// Source range temporarily shown as a flat, monospaced editing region.
    public static let drSourceFocus = NSAttributedString.Key("drSourceFocus")
    /// Marks spaces and tabs when the host asks the renderer to show them.
    public static let drInvisible = NSAttributedString.Key("drInvisible")
}

// MARK: - Fragments

public enum FragmentKind: String, Sendable {
    case codeBlock, collapsedCodeBlock, table, inlineMath, blockMath, mermaid, plantUML, image, thematicBreak, frontMatter, callout, listOrnament

    /// A block object whose content is a diagram (Mermaid, PlantUML) rather
    /// than Markdown text. One predicate so a new diagram kind inherits the
    /// caret-reveal options instead of needing another special case.
    public var isDiagram: Bool {
        switch self {
        case .mermaid, .plantUML: return true
        default: return false
        }
    }

    /// True when the fragment draws its own content instead of letting TextKit
    /// draw the element's glyphs.
    ///
    /// Anything painted *behind* text — a search hit, a changed word — has
    /// nothing to sit behind in one of these, because the characters it would
    /// have tinted are not on screen.  The tint then lands on the fragment's
    /// empty glyph box and comes out as a floating rectangle of colour with no
    /// text in it, which is exactly what those stray shaded squares were.
    public var replacesGlyphs: Bool {
        switch self {
        case .table, .collapsedCodeBlock, .blockMath, .mermaid, .plantUML, .image, .thematicBreak, .frontMatter:
            return true
        // Code keeps its glyphs (that is the point of it), and a callout, a list
        // ornament and inline math are chrome drawn *around* real text.
        case .codeBlock, .callout, .listOrnament, .inlineMath:
            return false
        }
    }
}

/// Payload attached to a range that draws as an object rather than as glyphs.
/// A class so it can ride along as an attribute value without copying.
public final class FragmentPayload: NSObject {
    public let kind: FragmentKind
    public var sourceRange: NSRange
    public let blockIdentity: BlockIdentity
    /// Fence language, mermaid diagram type, image path, LaTeX source …
    public let detail: String
    /// Table geometry, populated by the table fragment.
    public var tableData: TableData?
    /// Literal source inside a parsed code block, excluding its fences.
    var codeContentRange: NSRange?
    /// Markdown image syntax without the containing block's indentation or line ending.
    var imageSyntaxRange: NSRange?
    public var isCollapsed: Bool = false
    /// Parser-computed identity for locating an unchanged diagram after edits.
    var parsedBlockHash: UInt64?

    public init(kind: FragmentKind, sourceRange: NSRange, blockIdentity: BlockIdentity, detail: String) {
        self.kind = kind
        self.sourceRange = sourceRange
        self.blockIdentity = blockIdentity
        self.detail = detail
    }

    /// Carries absolute parser coordinates across the short interval between a
    /// source edit and the async parse that replaces this payload.
    ///
    /// `NSTextStorage` moves the attribute run itself when characters are
    /// inserted or removed. The object stored in that run is a reference type,
    /// though, so its ranges do not move with it. A length-changing edit above
    /// a table therefore used to leave the table drawing from the old offsets:
    /// leading cell text disappeared and trailing Markdown markers leaked.
    /// Project the old metadata over the same edit immediately; the fresh parse
    /// remains authoritative when it arrives.
    /// Public because every edit funnel that mutates a decorated storage —
    /// the view's own and the document layer's — must be able to keep payloads
    /// aligned with the runs they ride on.
    public func projectSourceRanges(across edit: NSRange, insertedLength: Int) {
        sourceRange = Self.project(sourceRange, across: edit, insertedLength: insertedLength)
        if let codeContentRange {
            self.codeContentRange = Self.project(codeContentRange, across: edit, insertedLength: insertedLength)
        }
        if let imageSyntaxRange {
            self.imageSyntaxRange = Self.project(imageSyntaxRange, across: edit, insertedLength: insertedLength)
        }
        guard var tableData else { return }
        tableData.delimiterRange = Self.project(
            tableData.delimiterRange, across: edit, insertedLength: insertedLength
        )
        tableData.rows = tableData.rows.map { row in
            TableRow(
                range: Self.project(row.range, across: edit, insertedLength: insertedLength),
                cells: row.cells.map { cell in
                    TableCell(
                        range: Self.project(cell.range, across: edit, insertedLength: insertedLength),
                        contentRange: Self.project(
                            cell.contentRange, across: edit, insertedLength: insertedLength
                        ),
                        inlines: cell.inlines.map {
                            Self.project($0, across: edit, insertedLength: insertedLength)
                        }
                    )
                },
                isHeader: row.isHeader
            )
        }
        self.tableData = tableData
    }

    private static func project(
        _ span: InlineSpan,
        across edit: NSRange,
        insertedLength: Int
    ) -> InlineSpan {
        InlineSpan(
            kind: span.kind,
            range: project(span.range, across: edit, insertedLength: insertedLength),
            contentRange: project(span.contentRange, across: edit, insertedLength: insertedLength),
            leadingMarkerRange: span.leadingMarkerRange.map {
                project($0, across: edit, insertedLength: insertedLength)
            },
            trailingMarkerRange: span.trailingMarkerRange.map {
                project($0, across: edit, insertedLength: insertedLength)
            },
            children: span.children.map {
                project($0, across: edit, insertedLength: insertedLength)
            }
        )
    }

    private static func project(
        _ range: NSRange,
        across edit: NSRange,
        insertedLength: Int
    ) -> NSRange {
        let delta = insertedLength - edit.length
        if range.upperBound <= edit.location { return range }
        if range.location >= edit.upperBound {
            return NSRange(location: max(0, range.location + delta), length: range.length)
        }

        // The edit intersects this semantic range. Preserve the part on each
        // side and let the replacement occupy the intersected interval.
        let prefix = max(0, edit.location - range.location)
        let suffix = max(0, range.upperBound - edit.upperBound)
        let location = min(range.location, edit.location)
        return NSRange(location: location, length: prefix + insertedLength + suffix)
    }
}

// MARK: - Theme (§11.2)
//
// JSON, not CSS (§11.2).  Colours may be literal hex or a reference to an
// `NSColor` system colour, so a theme that opts into system colours adapts to
// light/dark, the accent colour, and Increase Contrast for free.

public struct ThemeColor: Codable, Sendable, Equatable {
    public var raw: String

    public init(_ raw: String) { self.raw = raw }
    public init(from decoder: Decoder) throws {
        raw = try decoder.singleValueContainer().decode(String.self)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(raw)
    }

    /// `#rrggbb`, `#rrggbbaa`, or `system:<name>` naming an `NSColor` class
    /// property (`labelColor`, `controlAccentColor`, …).
    public func resolved() -> NSColor {
        if raw.hasPrefix("system:") {
            let name = String(raw.dropFirst("system:".count))
            if let c = NSColor.systemColorNamed(name) { return c }
            return .labelColor
        }
        return NSColor(hexString: raw) ?? .labelColor
    }
}

public enum ThemeAppearance: String, Codable, Sendable {
    case light, dark, auto
}

public struct ThemePalette: Codable, Sendable, Equatable {
    public var background: ThemeColor
    public var surface: ThemeColor
    public var text: ThemeColor
    public var textSecondary: ThemeColor
    public var textFaint: ThemeColor
    public var heading: ThemeColor
    public var marker: ThemeColor
    public var accent: ThemeColor
    public var link: ThemeColor
    public var rule: ThemeColor
    public var selection: ThemeColor
    public var codeBackground: ThemeColor
    public var inlineCodeBackground: ThemeColor
    public var codeRule: ThemeColor
    public var railTick: ThemeColor
    public var railTickCurrent: ThemeColor
    public var quoteRule: ThemeColor
    public var changeAdded: ThemeColor
    public var changeRemoved: ThemeColor
    public var changeModified: ThemeColor
    public var pathMissing: ThemeColor
    public var searchHit: ThemeColor
    public var searchHitCurrent: ThemeColor
    public var calloutNote: ThemeColor
    public var calloutWarning: ThemeColor
    public var calloutSuccess: ThemeColor
    public var calloutDanger: ThemeColor
    /// Added after the palette shipped, so a theme written against the earlier
    /// schema still decodes.  Absent, `[!IMPORTANT]` keeps falling back to the
    /// danger colour it used to share.
    public var calloutImportant: ThemeColor?
}

public struct CodeTheme: Codable, Sendable, Equatable {
    public var keyword: ThemeColor
    public var string: ThemeColor
    public var number: ThemeColor
    public var comment: ThemeColor
    public var type: ThemeColor
    public var function: ThemeColor
    public var variable: ThemeColor
    public var constant: ThemeColor
    public var `operator`: ThemeColor
    public var punctuation: ThemeColor
    public var attribute: ThemeColor
    public var diffAdded: ThemeColor
    public var diffRemoved: ThemeColor
    public var diffHeader: ThemeColor
}

public struct TypographyConfig: Codable, Sendable, Equatable {
    public static let measureRange: ClosedRange<CGFloat> = 60...120
    /// A persisted explicit choice, resolved against the available pane width.
    public static let fullWidthMeasure: CGFloat = 1000
    public static let measureChoices = Array(60...120).map(CGFloat.init) + [fullWidthMeasure]

    public static func measureTitle(_ value: CGFloat) -> String {
        if value == fullWidthMeasure { return "Full width" }
        let clamped = clampedMeasureCharacters(value)
        let characters = "\(Int(clamped)) characters"
        // Past ~90 characters the return sweep starts missing; the row says so
        // rather than presenting a 120-character line as an equal choice.
        return clamped > wideMeasureThreshold ? "\(characters) — wide" : characters
    }

    /// Beyond this many characters a line reads as a texture rather than as text.
    public static let wideMeasureThreshold: CGFloat = 90

    /// A coherent page in one choice: the tokens a reader would otherwise have
    /// to find across four rows. Every token stays individually adjustable, and
    /// `presetMatching` reports `nil` once they no longer form one of these.
    public enum PagePreset: String, Codable, Sendable, CaseIterable {
        /// Long-form prose: a serif at a comfortable measure and leading.
        case book
        /// Editing and review: denser, wider, more of the document visible.
        case working
        /// Diffs and logs: small type, the full width, tight leading.
        case dense

        public var title: String {
            switch self {
            case .book: return "Book"
            case .working: return "Working"
            case .dense: return "Dense"
            }
        }

        /// The tokens this preset sets. Everything else is left alone.
        public var values: (
            bodySize: CGFloat, measureCharacters: CGFloat, lineHeightMultiple: CGFloat,
            bodyWeight: ProseWeight, headingWeight: HeadingWeight?
        ) {
            switch self {
            case .book:
                return (17, 70, 1.65, .regular, .semibold)
            case .working:
                return (15, 90, 1.5, .regular, .semibold)
            case .dense:
                return (14, TypographyConfig.fullWidthMeasure, 1.45, .regular, .regular)
            }
        }
    }

    /// The preset this typography currently matches, if any.
    public var pagePreset: PagePreset? {
        PagePreset.allCases.first { preset in
            let wanted = preset.values
            return abs(bodySize - wanted.bodySize) < 0.01
                && abs(measureCharacters - wanted.measureCharacters) < 0.01
                && abs(lineHeightMultiple - wanted.lineHeightMultiple) < 0.01
                && bodyWeight == wanted.bodyWeight
                && headingWeight == wanted.headingWeight
        }
    }

    /// The page has drifted outside every preset into a shape that reads heavy:
    /// at least two of a wide measure, large type, loose leading, a steep scale
    /// or a heavy weight. Settings uses this to point back at Book or Working;
    /// nothing changes a reader's choice by itself.
    public var readsHeavy: Bool {
        guard pagePreset == nil else { return false }
        let signals = [
            measureCharacters >= Self.wideMeasureThreshold,
            bodySize >= 18,
            lineHeightMultiple >= 1.75,
            scaleRatio >= 1.333,
            bodyWeight == .medium || headingWeight == .bold,
        ]
        return signals.filter { $0 }.count >= 2
    }

    /// Applies a preset's tokens, leaving family, code settings and the rest.
    public mutating func apply(_ preset: PagePreset) {
        let wanted = preset.values
        bodySize = wanted.bodySize
        measureCharacters = wanted.measureCharacters
        lineHeightMultiple = wanted.lineHeightMultiple
        bodyWeight = wanted.bodyWeight
        headingWeight = wanted.headingWeight
    }

    public static func clampedMeasureCharacters(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 70 }
        if value == fullWidthMeasure { return fullWidthMeasure }
        return min(measureRange.upperBound, max(measureRange.lowerBound, value))
    }

    public enum BodyPreset: String, Codable, Sendable, CaseIterable {
        case reading   // New York — Apple's serif
        case working   // SF Pro Text

        public var title: String { self == .reading ? "Reading" : "Working" }
    }

    /// How heavy prose is set.  A family's Light or Medium face is part of
    /// choosing that family: with the weight pinned to `.regular`, a face whose
    /// regular reads heavy on a dark ground could not be calmed down at all.
    public enum ProseWeight: String, Codable, Sendable, CaseIterable {
        case light, regular, medium

        public var nsWeight: NSFont.Weight {
            switch self {
            case .light: return .light
            case .regular: return .regular
            case .medium: return .medium
            }
        }

        /// English key, translated at the settings row.
        public var title: String {
            switch self {
            case .light: return "Light"
            case .regular: return "Regular"
            case .medium: return "Medium"
            }
        }
    }

    /// How heavy headings are set.  `nil` keeps the designed hierarchy — bold
    /// H1–H3, semibold H4–H5, medium italic H6 — which is what an existing
    /// document renders today.
    public enum HeadingWeight: String, Codable, Sendable, CaseIterable {
        case regular, semibold, bold

        public var nsWeight: NSFont.Weight {
            switch self {
            case .regular: return .regular
            case .semibold: return .semibold
            case .bold: return .bold
            }
        }

        public var title: String {
            switch self {
            case .regular: return "Regular"
            case .semibold: return "Semibold"
            case .bold: return "Bold"
            }
        }
    }

    /// The chosen body family, or nil when the preset's face applies.  An
    /// empty or whitespace-only name means no choice was made.
    public var customBodyFamily: String? {
        guard let family = bodyFamily?.trimmingCharacters(in: .whitespacesAndNewlines),
              !family.isEmpty else { return nil }
        return family
    }

    public var preset: BodyPreset
    /// An installed font family for body text and headings, replacing the
    /// preset's face.  `nil` keeps the preset's face, and is what every
    /// settings file and theme written before this field existed decodes to.
    /// A family that is no longer installed resolves to the preset's face.
    public var bodyFamily: String?
    public var bodySize: CGFloat
    /// Weight of prose and headings.  Regular body keeps the designed page;
    /// `headingWeight == nil` keeps the per-level heading weights.
    public var bodyWeight: ProseWeight = .regular
    public var headingWeight: HeadingWeight?
    /// 1.2 / 1.25 / 1.333 — one ratio drives every heading size (§11.1).
    public var scaleRatio: CGFloat
    public var lineHeightMultiple: CGFloat
    /// Default reading guidance is 68–72 characters; explicit preferences may
    /// use a wider measure while narrow windows remain constrained by space.
    public var measureCharacters: CGFloat
    public var monoFamily: String
    /// Code size as a fraction of the body size.
    ///
    /// The default is the value that matches SF Mono's x-height to New York's,
    /// the same correction `mathScale` exists to make for formulas: at 0.92 the
    /// mono face's x-height was 7.78pt against the body's 7.53, so code read
    /// visibly *larger* than the prose around it while fitting fewer columns
    /// per line.  A monospace face should sit a shade under its prose
    /// companion, not over it.
    public var monoSizeAdjust: CGFloat
    public var monoLigatures: Bool
    /// Family for inline code only, when it should differ from code blocks.
    /// `nil` sets inline code in `monoFamily`, which is what a document wants
    /// unless a reader deliberately gives paths and prose a different face.
    public var inlineCodeFamily: String?
    /// Air on each side of an inline code pill, in points.
    ///
    /// The pill is measured from its glyphs, so this is the whole gap between a
    /// code word and the space beside it. 0 draws the tint tight to the glyphs,
    /// 12 gives a short span a good deal of air.
    public var inlineCodePadding: CGFloat = 5
    /// Hanging punctuation and optical margin alignment (§11.1).
    public var opticalMargins: Bool
    /// Math is sized against the body font's x-height, not its point size —
    /// the reason most apps render formulas visibly too large (§11.3).
    public var mathScale: CGFloat

    /// Explicit, because a custom `init(from:)` suppresses the memberwise one.
    /// Every parameter defaults to the designed page.
    public init(
        preset: BodyPreset = .reading,
        bodyFamily: String? = nil,
        bodySize: CGFloat = 16,
        bodyWeight: ProseWeight = .regular,
        headingWeight: HeadingWeight? = nil,
        scaleRatio: CGFloat = 1.25,
        lineHeightMultiple: CGFloat = 1.6,
        measureCharacters: CGFloat = 70,
        monoFamily: String = "SF Mono",
        monoSizeAdjust: CGFloat = 0.88,
        monoLigatures: Bool = false,
        inlineCodeFamily: String? = nil,
        inlineCodePadding: CGFloat = 5,
        opticalMargins: Bool = true,
        mathScale: CGFloat = 1.0
    ) {
        self.preset = preset
        self.bodyFamily = bodyFamily
        self.bodySize = bodySize
        self.bodyWeight = bodyWeight
        self.headingWeight = headingWeight
        self.scaleRatio = scaleRatio
        self.lineHeightMultiple = lineHeightMultiple
        self.measureCharacters = measureCharacters
        self.monoFamily = monoFamily
        self.monoSizeAdjust = monoSizeAdjust
        self.monoLigatures = monoLigatures
        self.inlineCodeFamily = inlineCodeFamily
        self.inlineCodePadding = inlineCodePadding
        self.opticalMargins = opticalMargins
        self.mathScale = mathScale
    }

    /// `lineHeightMultiple` is 1.6, which the half-unit baseline grid resolves to
    /// 26pt at a 16pt body.  1.55 resolved to 24pt — 1.50 in practice, which is
    /// tight for a serif running to 70 characters: the eye loses the line it is
    /// returning to.  The next value a whole-unit grid could reach was 28pt,
    /// loose enough to stripe the page, which is why the grid gained half units
    /// before this number moved.
    public static let `default` = TypographyConfig()

    /// Decoded field by field, so a settings file or theme written before a
    /// field existed keeps every choice it does have instead of failing whole
    /// and falling back to the default typography.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        let fallback = TypographyConfig.default
        preset = value(.preset, fallback.preset)
        bodyFamily = value(.bodyFamily, fallback.bodyFamily)
        bodySize = value(.bodySize, fallback.bodySize)
        bodyWeight = value(.bodyWeight, fallback.bodyWeight)
        headingWeight = value(.headingWeight, fallback.headingWeight)
        scaleRatio = value(.scaleRatio, fallback.scaleRatio)
        lineHeightMultiple = value(.lineHeightMultiple, fallback.lineHeightMultiple)
        measureCharacters = value(.measureCharacters, fallback.measureCharacters)
        monoFamily = value(.monoFamily, fallback.monoFamily)
        monoSizeAdjust = value(.monoSizeAdjust, fallback.monoSizeAdjust)
        monoLigatures = value(.monoLigatures, fallback.monoLigatures)
        inlineCodeFamily = value(.inlineCodeFamily, fallback.inlineCodeFamily)
        inlineCodePadding = value(.inlineCodePadding, fallback.inlineCodePadding)
        opticalMargins = value(.opticalMargins, fallback.opticalMargins)
        mathScale = value(.mathScale, fallback.mathScale)
    }
}

public struct Theme: Codable, Sendable, Equatable {
    public var name: String
    public var appearance: ThemeAppearance
    public var palette: ThemePalette
    public var code: CodeTheme
    public var typography: TypographyConfig

    public init(name: String, appearance: ThemeAppearance, palette: ThemePalette, code: CodeTheme, typography: TypographyConfig) {
        self.name = name
        self.appearance = appearance
        self.palette = palette
        self.code = code
        self.typography = typography
    }
}

// MARK: - Colour helpers

extension NSColor {
    /// The colour as `#rrggbb` (or `#rrggbbaa` when not opaque), for settings
    /// rows and persisted colour overrides.
    public var themeColorHex: String {
        let color = usingColorSpace(.sRGB) ?? self
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        let base = String(
            format: "#%02x%02x%02x",
            byte(color.redComponent), byte(color.greenComponent), byte(color.blueComponent)
        )
        return color.alphaComponent < 0.999
            ? base + String(format: "%02x", byte(color.alphaComponent))
            : base
    }

    public convenience init?(hexString: String) {
        var s = hexString.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let hasAlpha = s.count == 8
        let r = CGFloat((v >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let g = CGFloat((v >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let b = CGFloat((v >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let a = hasAlpha ? CGFloat(v & 0xFF) / 255 : 1
        self.init(srgbRed: r, green: g, blue: b, alpha: a)
    }

    static func systemColorNamed(_ name: String) -> NSColor? {
        switch name {
        case "label", "labelColor": return .labelColor
        case "secondaryLabel", "secondaryLabelColor": return .secondaryLabelColor
        case "tertiaryLabel", "tertiaryLabelColor": return .tertiaryLabelColor
        case "quaternaryLabel", "quaternaryLabelColor": return .quaternaryLabelColor
        case "textBackground", "textBackgroundColor": return .textBackgroundColor
        case "controlBackground", "controlBackgroundColor": return .controlBackgroundColor
        case "underPageBackground", "underPageBackgroundColor": return .underPageBackgroundColor
        case "accent", "controlAccentColor": return .controlAccentColor
        case "selectedTextBackground", "selectedTextBackgroundColor": return .selectedTextBackgroundColor
        case "separator", "separatorColor": return .separatorColor
        case "link", "linkColor": return .linkColor
        case "systemRed": return .systemRed
        case "systemGreen": return .systemGreen
        case "systemBlue": return .systemBlue
        case "systemOrange": return .systemOrange
        case "systemYellow": return .systemYellow
        case "systemPurple": return .systemPurple
        case "systemTeal": return .systemTeal
        case "systemPink": return .systemPink
        case "systemGray": return .systemGray
        default: return nil
        }
    }
}
