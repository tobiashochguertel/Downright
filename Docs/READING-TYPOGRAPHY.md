# Reading typography — concept

A document view is pleasant when nothing in it asks for attention it does not need. Typora and Marked 3
get this right: one voice, a measure that holds the eye, hierarchy carried by space as much as by size,
and marks that recede back into the sentence. This document turns that into decisions for Downright,
measured against what the app does today.

## 1. What is wrong today

Three complaints arrived together ("every font looks similar and heavy", "the code font is not applied",
"the rendering is awkward when selected"). Each had a concrete cause; only one of them was a font bug.

| Symptom | Cause | State |
| --- | --- | --- |
| Code words sat in a box | a 1 px edge around every pill | optional since 2.1.0 |
| Code did not follow `Monospace family` | size was `0.94 × block`, not the calibrated mono size | fixed in 2.1.1 |
| Code stayed in the body face at 0.94 | same cause: size followed the body | fixed in 2.1.1 |
| "Note" and "Metadata" ignored `Font family` | four surfaces used `NSFont.systemFont(weight: .semibold)` | fixed in 2.1.2 |
| Every face looks heavy | body weight is hardcoded `.regular`; heading weight is hardcoded | **open** |
| Headings dominate the page | the scale exponent allows an H1 of 42.7 pt at 18 pt / 1.333 | **open** |
| Fonts look alike | a 120-character measure; the eye reads texture, not letterforms | **open** |

The reporter's last settings: body 18 pt, type scale 1.333, line height 1.8, measure 120 characters.
That is an H1 of **42.7 pt bold**, an H2 of 32 pt, and lines of ~120 characters — a page where headings
shout and the prose reads as a grey field. The defaults are much calmer (16 pt, 1.25, 70 characters,
H1 31.25 pt); the settings let a reader walk out of the design without noticing.

## 2. Principles

1. **One voice for prose.** The body family sets prose and headings. A second family means "verbatim"
   (code, paths, front matter) — never decoration.
2. **Hierarchy by space, then size.** A heading is separated from what precedes it far more than from what
   follows it. Weight is the last lever, not the first.
3. **The measure governs the rhythm.** 60–75 characters (68–72 default). Wider is skim mode, not reading
   mode, and the app should say so rather than silently render a 120-character line.
4. **Air is structural.** Every vertical distance is a whole baseline-grid unit, so a heading never knocks
   the body off the grid.
5. **Marks recede.** Inline code is a tint; a link is a colour; emphasis is a weight or slope shift. No
   boxes around words in running prose.
6. **Weight is a setting.** A family's Light or Medium face is part of choosing that family; today it is
   unreachable.
7. **The page has an edge.** Optical margins and hanging punctuation make a column look set rather than
   merely laid out.
8. **Nothing shouts.** No cards, no rules where a tint suffices, no heading that competes with the window's
   own chrome.
9. **The default must be excellent.** Every token below is chosen so that a reader who never opens
   Settings gets the good page.

## 3. Token table

Defaults are what the preset produces; ranges are what Settings may offer. "Today" is the value in
`TypographyConfig.default` unless noted.

| Token | Today | Proposed default | Range | Why |
| --- | --- | --- | --- | --- |
| Body size | 16 | 17 | 11–24 | 17 pt on a Retina display matches print's 11 pt at reading distance |
| Line height | 1.6 | 1.6 | 1.25–1.9 | Already correct; 1.6 on 17 pt gives 27 pt of leading |
| Measure | 70, free to 120 | 70, soft-capped | 60–120 + Full | Past ~90 characters the return sweep misses |
| Body weight | `.regular` (hardcoded) | Regular | Light / Regular / Medium | The single biggest lever for "everything is heavy" |
| Heading weight | `.bold` (H1–H3), `.semibold` (H4–H5) | Semibold | Regular / Semibold / Bold | Bold at 42 pt is a wall; semibold still separates |
| Heading scale | exponent 3 at ratio 1.25 | H1 ≤ 2.4 × body | ratio 1.2 / 1.25 / 1.333 | A ratio is not a licence to a 42 pt H1 |
| Heading space | 6 grid before, 2 after | unchanged | — | Already right: space-before does the separating |
| Paragraph space | 0.45 × line height | 0.5 × line height | 0.3–0.8 | One clear gap between paragraphs, not a line's worth |
| Code size | 0.88 of body, x-height corrected | unchanged | 0.80–0.95 | Corrected in 2.1.1 |
| Inline code | tint + optional border | tint only, no border | border on/off | 2.1.0 + 2.1.1 |
| Links | accent colour | unchanged | underline optional | Colour is enough in prose; underline for print |
| Quote rule | coloured | unchanged | — | 2 px rule, no background |
| Tables | open, horizontal rules | unchanged | — | No vertical rules, no cell borders |

## 4. The four changes that make the difference

**4.1 Body and heading weight as settings.** `StyleSheet.proseFont(weight:)` already exists and picks the
nearest member of the family. Two preferences (`bodyWeight`, `headingWeight`) turn it into a choice.
Without this, a family whose Regular is heavy cannot be calmed down, and the answer to "everything looks
bold" is "pick a different family".

**4.2 A heading scale that stops shouting.** The exponents are `[3, 2, 1.25, 0.5, −0.5, −0.75]`. At 1.333
they put H1 at 42.7 pt for an 18 pt body. Cap the ratio's effect on H1/H2 (`min(size, 2.4 × body)`), or
flatten the exponents to `[2.4, 1.8, 1.2, 0.4, −0.4, −0.6]`. Either way, an H1 is a title, not a poster.

**4.3 Measure with guidance.** Keep the choice — 60 to Full width is legitimate — but make 70 the default,
show the character count in the settings row, and mark beyond ~90 as "wide" rather than presenting 120 as
an equal option. The document is what suffers, and the setting is where the cause is.

**4.4 Reading presets instead of scattered tokens.** A reader should not have to find four rows to get a
comfortable page. Three presets, saved as reader profiles:

- **Book** — 17 pt, 70 characters, 1.65, New York or the chosen serif, semibold headings
- **Working** — 15 pt, 90 characters, 1.5, SF Pro, semibold headings, more code visible
- **Dense** — 14 pt, Full width, 1.45, for diffs and logs

A preset sets the tokens coherently; every token stays individually adjustable afterwards.

## 5. Where the code lives

| Concern | File |
| --- | --- |
| Token shapes, scale, defaults | `Sources/MarkdownRender/RenderContracts.swift` (`TypographyConfig`) |
| Resolved fonts and metrics | `Sources/MarkdownRender/Theme/StyleSheet.swift` (`proseFont`, `headingSize`, `emphasizedBodyFont`) |
| Block rhythm and paragraph spacing | `Sources/MarkdownRender/Engine/BlockStyle.swift` |
| Settings rows | `Sources/DownrightApp/App/PreferencesWindowController.swift` |
| Reader profiles | `Sources/DownrightApp/App/DocumentWindowController+ReaderProfiles.swift` |

## 6. Plan, in reading-impact order

Each is one branch, one issue, tests, a release.

1. **Body and heading weight** — two preferences, resolved through `proseFont`, applied to prose,
   headings, emphasis and the `emphasizedBodyFont` chrome. (fork issue #6)
2. **Heading scale cap** — clamp H1/H2 to the body's 2.4× / 2.0×, keep the ratio for H3–H6.
3. **Reading presets** — Book / Working / Dense as reader profiles, replacing the implicit "current
   settings" as the only state.
4. **Measure guidance** — default 70, character count shown, wide values labelled.
5. **Per-side inline-code spacing** — the remainder of fork issue #4 (padding, margin, border sides).

## 7. How we will know it worked

Judge against `Docs/sample.md`, at a 1440 pt window, in both themes:

- the measure lands at 68–72 characters at the default size;
- an H1 is at most 2.4× the body, and the space above it is at least twice the space below;
- body text at the chosen weight is comfortable to read for 300 words without touching a setting;
- a paragraph with three inline code spans and two links reads as one sentence, not as five objects;
- switching between a serif (New York, Georgia) and a grotesque (SF Pro, Avenir) changes the *feel* of the
  page without changing its rhythm;
- `mise run downright:check` stays green: the theme contrast checks, the grid-snapping tests and the
  decoration replay tests all constrain these tokens already.

## 8. Returning from a heavy page

A saved page can match no preset while being much heavier than any of them: the
reported settings were 18 pt, 120 characters, 1.333 scale and 1.8 leading. The
Settings popup then shows the page as *Custom*, which is honest but does not say
what changed or where to go back to.

`TypographyConfig.readsHeavy` is the read-only check behind the guidance. A page
that matches no preset and sets at least two of these is reported as heavy:

- a measure at or beyond 90 characters (including Full width),
- body type at 18 pt or larger,
- leading at 1.75 or looser,
- a type scale of 1.333,
- a Medium body weight or a Bold heading weight.

The Typography pane then adds a note above the controls: choosing **Book** or
**Working** returns to a comfortable page, and nothing changes until the reader
does. The check never rewrites a choice, and the note disappears as soon as the
page matches a preset again.

