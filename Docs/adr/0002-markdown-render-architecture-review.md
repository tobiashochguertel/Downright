# ADR 0002: Markdown rendering and view architecture review

- **Status:** Accepted (2026-12-21) — Option 3: keep the architecture and harden its seams
- **Date:** 2026-12-21
- **Scope:** `MarkdownRender` and the document view in `DownrightApp`
- **Question:** Is the Markdown rendering/visualisation implementation still state of the art, or is its
  design/architecture the cause of the growing defect list? Should the rendering and view be reimplemented from
  scratch?

## Context

The open tracker currently holds fifteen todos. Eleven of them concern the document surface:

| Todo | Area |
| --- | --- |
| `hover-underline-above-inline-code` | inline code / hover |
| `heading-path-token-renders-as-inline-code` | inline code / path token |
| `inline-code-half-rendered-after-table-or-paren` | inline code / decoration |
| `viewport-jumps-when-leaving-inline-code` | inline code / viewport |
| `list-marker-shifts-on-inline-code-hover` | inline code / list geometry |
| `link-text-rendered-as-inline-code` | inline code / link |
| `code-block-duplicate-copy-control` | code block chrome |
| `code-block-bottom-border` | code block chrome |
| `sidebar-icon-action-buttons` | sidebar UI |
| `sidebar-header-right-border-gap` | sidebar layout |
| `menu-validation-crashes-on-released-surfaces` | lifecycle / crash |
| `settings-shortcut-crashes-app` | lifecycle / crash (same root cause) |
| `keys-pane-fills-settings-window` | Settings layout |
| `cli-install-prefers-path-visible-location` | CLI/system |
| `offer-crash-reports` | diagnostics |

Six of the eleven surface defects are about inline code, and two more are about the chrome of a code block. The
same area has produced earlier work: inline-code geometry and settings, Source-view artefact suppression, sidebar
theme colours, stale fragments after an external write, and inline HTML images in headings. The reader's
perception is fair: the reports are not getting fewer.

This ADR asks whether that concentration means the architecture is wrong. It reviews the documented contract,
the code structure and the failure modes, compares replacement with hardening, and proposes a decision.

**Evidence base.** This is an architectural review, not a line-by-line audit of all ~29k lines of
`MarkdownRender`: `Docs/ARCHITECTURE.md`, the source layout and metrics, the recent crash reports in
`~/Library/Logs/DiagnosticReports`, and the defects themselves.

## What the current implementation is

```mermaid
flowchart TD
    Bytes[File bytes] --> Storage[NSTextStorage: exact source]
    Storage --> Parse[cmark parse + extension pass]
    Parse --> Diff[AST subtree diff]
    Diff --> Dirty[Dirty block and inline set]
    Dirty --> Decorate[DecorationEngine: attributes]
    Decorate --> Map[DisplayMap: source to display]
    Map --> TK2[TextKit 2 layout]
    TK2 --> Frag[Custom NSTextLayoutFragment subclasses]
    Frag --> Draw[Glyphs, pills, tables, code, math, diagrams]
    TK2 --> View[One NSTextView surface]
    View --> Select[Selection and caret in source coordinates]
    Select --> Reveal[MarkerPolicy caret reveal]
    Reveal --> Map
```

The contract (`Docs/ARCHITECTURE.md`, §Goals and invariants) is explicit and sound:

1. Raw file text is the only source of truth.
2. Rendering adds attributes and fragments; it never changes source characters.
3. Read, Live and Source share one TextKit 2 surface.
4. AI is optional; reading and editing never require a network.
5. A failed parser or renderer must not destroy the source buffer.
6. File writes and external changes stay visible and recoverable.

The implementation realises that contract with an attributed source string, a source↔display index map
for hidden markers, custom layout fragments for objects (tables, code, images, math, diagrams), and a dirty-set
incremental parse/decorate path. Source UTF-16 positions are canonical; display offsets are derived.

Metrics at this date:

| Metric | Value |
| --- | --- |
| `MarkdownRender` source files | 70 |
| `MarkdownRender` source lines | ~29k |
| `MarkdownTextView.swift` | 4,253 lines, 10 major `MARK` sections |
| `MarkdownTextView+Interaction.swift` | 1,908 lines |
| `DecorationEngine.swift` | 1,449 lines |
| `DisplayMap.swift` | 983 lines |
| `InlineCodePill.swift` + `FragmentBase.swift` | ~1k lines together |
| Render test files / total tests | 54 / 1,019 passing |

## Findings

### What is sound and should not be thrown away

1. **Source preservation is the product.** Most Markdown editors either keep a raw source pane or own a
   separate document model. Keeping the exact bytes in `NSTextStorage` gives lossless editing, undo, copy,
   external-write reconciliation and crash recovery for free. A rewrite that loses this would be a product
   regression, not an architecture improvement.
2. **One native TextKit 2 surface is the right macOS shape.** It keeps native selection, IME composition,
   accessibility, find, services and Quick Look sharing. A WebView or a JavaScript editor would have to
   reimplement all of it.
3. **Incremental parse + dirty-set decoration is the right performance model** for large agent-opened files,
   and the project has the tests and budgets to defend it.
4. **Failures are local, not systemic.** Every recent crash left the source file intact; the defects are wrong
   geometry or a lost view state, not corrupted documents. That is what a fundamentally broken architecture
   usually produces.

### Where it is genuinely fragile

These are the clusters the defects fall into. They are seam problems, not a wrong core idea.

**A. Three coordinate systems with no single choke point.** Source UTF-16, display offsets (hidden markers
become joiners) and TextKit/text-container/window geometry are all in play. Conversions exist as helper calls
scattered through the view, fragments and interaction code (51 direct calls to the conversion helpers alone).
The recent defects are exactly the classic mistakes: a hover underline using `segmentRect.minY` in a flipped
view (top instead of baseline), a length-changing external write not reporting its shifted suffix, and a caret
move that changes content height and then restores the viewport against the old geometry.

**B. Object chrome is computed in several places.** The same rectangle for an inline-code pill is derived by
`InlineCodePill.inlineCodePillBands`, drawn by `InlineCodePill.drawInlineCodeBand`, suppressed by
`FragmentBase.isInsideSelection`, reserved in layout by `DecorationEngine.applyInlineCodeAir`, and hit-tested
again by interaction code. Code-block chrome has the same shape: `CodeBlockFragment.drawCopyControl`,
`drawHorizontalEdge`, `drawRule`, and `drawHoveredCodeControls` each decide part of what is visible. When one
of them disagrees, the symptom is a duplicate copy button, an unexplained border, a pill that does not match
its glyphs, or a path that looks like code.

**C. A valid lifecycle state is represented as a trap.** `primaryContainer` is an implicitly unwrapped optional
(`DocumentWindowController.swift:89`), but `releaseInterfaceForInactivity()` deliberately nils it
(`:533-535`) while the controller stays alive. There are 68 direct uses and only a few guards. The Downright
menu crash is `containerTextView` force-unwrapping it during menu validation
(`DocumentWindowController+Support.swift:13` → `DocumentWindowController+Commands.swift:30`). The same
accessor crashed earlier from `refreshBreadcrumb` on a scroll callback. This is not a random crash: it is a
type that lies about an intentional state.

**D. One class owns too many concerns.** `MarkdownTextView` (4,253 lines) owns document updates, display maps,
hidden ranges, elision, code collapse, overlays, selection, caret reveal, geometry and layout plumbing;
interaction adds another 1,908 lines. Every new feature edits the same two files, so change amplification is
high and invariants are re-derived by each caller.

**E. Attribute state has many writers and implicit ordering.** `.drInlineCode`, `.drFragment`, `.drHidden`,
`.kern`, `.drInlineCodeLead`/`Trail` are written in decoration, adjusted in the view, removed in source lenses
and read again by fragments. Which pass wins is documented in prose, not enforced by a type.

**F. Geometry is computed at draw time and rarely asserted.** Drawing from the line fragment is the right call
(it travels with the text), but the same line fragment is queried repeatedly and there are almost no tests that
assert a geometric invariant (band inside line box, underline below baseline, control rect matching the hit
rect).

### What is not the cause

- The Settings/Keys layout, the CLI install location and the VS Code workspace are ordinary app/tooling bugs.
- The inline-code defects are not evidence that TextKit 2 or source preservation is wrong. They are evidence
  that one feature area has several uncoordinated owners.
- A larger todo list is partly a measurement effect: the recent sweeps looked closely at surfaces that had
  never been audited. But three crashes in one day is a real signal, not an artefact.

## Options considered

| Option | What it means | Assessment |
| --- | --- | --- |
| **1. Keep and harden** | Keep TextKit 2 + source preservation, fix the seams, enforce invariants, split responsibilities | Lowest risk; directly addresses the evidence; preserves the product |
| **2. Replace with a WebView or third-party Markdown editor** | Embed a JS/HTML editor or a ready-made Markdown view | Loses native in-place editing, IME, accessibility, Quick Look reuse and the source-first model; adds a second language and stack; only viable for a read-only preview |
| **3. Renderer v2 in place** | Define new internal contracts (`ObjectChrome`, `SourceCoordinates`, optional surfaces) and migrate feature by feature behind tests | This is option 1 with a stronger plan; recommended |
| **4. Full rewrite of the view from scratch** | New implementation, same product | Highest cost and risk; would rediscover the same seams unless the invariants are fixed first; no evidence the core is wrong |

The deciding fact is that the failures cluster at boundaries, while the core contract has held for years of
document work. A rewrite would replace working parts and keep the same boundary problems unless the boundary
design changes.

## Decision

**Do not reimplement the renderer from scratch now. Adopt option 3: keep the architecture and harden its
seams, with a measurable re-evaluation gate.**

Revisit a replacement only if the gate below fails after the hardening work. A read-only WebView preview
remains a possible separate surface, not a replacement for the editor.

## Hardening plan

Ordered by the crash and bug evidence, each mapped to existing work:

1. **Make released surfaces unrepresentable.** Remove the IUOs from `primaryContainer`/`splitContainer` on
   paths that can run while released; make `commandContext` tolerate absent surfaces; disable document-only
   commands instead. Covers `menu-validation-crashes-on-released-surfaces` and
   `settings-shortcut-crashes-app`.
2. **One coordinate API.** Route source↔display↔TextKit↔view conversions through a single type with debug
   assertions and property tests, then fix the callers that cross axes. Covers
   `hover-underline-above-inline-code`, `viewport-jumps-when-leaving-inline-code` and
   `fix-external-write-stale-fragments`'s suffix rule.
3. **One owner for object chrome.** A single geometry value per rendered object decides band, control rects,
   edges and hit rects; fragments draw from it and interaction hit-tests it. Covers
   `code-block-duplicate-copy-control`, `code-block-bottom-border`, `inline-code-half-rendered-after-table-or-paren`.
4. **One inline-code model.** Inline code owns its font, marker, air and pill; bare path tokens and links stop
   inheriting `.drInlineCode`. Covers `heading-path-token-renders-as-inline-code`,
   `link-text-rendered-as-inline-code` and `list-marker-shifts-on-inline-code-hover`.
5. **Split `MarkdownTextView` by responsibility** (selection, viewport, decoration, object chrome) behind
   existing tests; no behaviour change in the split itself.
6. **A rendering regression corpus**: fixtures for the reported documents plus geometry assertions and
   snapshots, so each fixed defect stays fixed.

## Re-evaluation gate

After steps 1–4 are merged, review the tracker again. Keep the current architecture if:

- no new crash originates from a released surface or an IUO;
- newly reported rendering defects are not concentrated in inline code or object chrome;
- the render performance budgets still pass.

If the same clusters keep producing defects after that, open a renderer-v2 spike with the corpus as its
acceptance suite. That is the point at which a rewrite has evidence behind it.

## Consequences

- **Positive:** keeps the source-preserving, native, accessible, offline product; focuses effort on the actual
  failure seams; every change is covered by the existing 1,019 tests.
- **Positive:** the decision is falsifiable: the gate says when to revisit it.
- **Trade-off:** the hardening work is less visible than a rewrite and does not remove the historical
  complexity in one move.
- **Trade-off:** `MarkdownTextView` stays large until the responsibility split lands.

## Non-goals

- No change to the single-TextKit-surface contract.
- No change to source-coordinate canonicality or the raw-bytes invariant.
- No replacement of the parser or the incremental dirty-set pipeline.
- No new rendering dependency in this ADR.
