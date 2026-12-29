# Markdown compatibility

Downright treats the file's exact source as authoritative. Its portable
baseline is CommonMark; GitHub-flavored Markdown is the default compatibility
target for tables, task lists, strikethrough, autolinks, and ordinary README
HTML. The Contents / Outline compatibility view can compare the open document
with GitHub, CommonMark, and other built-in targets without changing the file.

Downright extensions include math, Mermaid, callouts, wikilinks, front matter,
footnotes, opt-in citations, path tokens, and additional document extensions.
They are ordinary source syntax, never a required proprietary dialect.
Unsupported targets are reported with exact ranges and reversible proposals
where a safe conversion is available; Downright does not silently normalize an
extension away.

## Citations

Settings → Editor → **Render citations and bibliography** is off by default.
When it is on, YAML front matter names the bibliography and optional style:

```yaml
---
bibliography: references.bib
csl: ieee.csl
---
```

`bibliography:` accepts BibTeX (`.bib`), CSL JSON (`.json`), CSL YAML
(`.yaml` or `.yml`), and a comma-separated list. `csl:` accepts a numeric CSL
XML style; without it, or when the style is not numeric, Downright uses its
built-in numeric style. Paths resolve inside the document's folder only.

Bracketed Pandoc citations render as numbered links in Document view and HTML
or PDF export: `[@doe2020]`, `[@doe2020; @smith2021]`,
`[see @doe2020, p. 33]`, and `[-@smith2021]`. Numbers follow first appearance
in the document. The selected style controls group punctuation — for example
`[1, 2]` with the built-in style and `[1], [2]` with IEEE. Missing keys display
`?` and are reported in the tooltip.

The reference list below the document is presentation-only. Source bytes,
Source view, Copy as Markdown, Quick Look previews, and Spotlight metadata keep
the original `[@key]` syntax. Code spans, fenced code, math, raw HTML, and
wikilinks are never scanned as citations. `link-citations` in front matter is
not needed: numbered inline citations link to the generated reference list in
exported HTML and jump to the entry in the app.

## Math

Math is typeset natively, with no WebView or network access. Inline math uses
`$…$` or `\(…\)`; display math uses `$$…$$`, `\[…\]`, or a fenced block tagged
`math`, `latex`, `tex`, or `katex`. A single `$` must sit flush against its
content and is ignored around plain amounts, so prices and shell variables stay
prose.

Click a display formula in the editable Document view to reveal its LaTeX.
Drag or extend the selection with Shift and the arrow keys to select the raw
text. Source view shows all Markdown and LaTeX at once.

Inline math inside a table cell is typeset as it is in prose. A cell cannot
hold a line break, so display math in a cell is often written
`$$ <br> expression <br> $$`; a cell that holds exactly that, with `<br>`,
`<br/>` or `<br />` between each `$$` and the expression, is typeset as one
formula. Any other HTML in the cell, or a `<br>` inside the expression, keeps
the cell as written.

Most LaTeX written for KaTeX, MathJax, Typora, and Obsidian renders, including
`align`, `equation`, `gathered`, `cases`, matrix and `array` blocks, `\dfrac`,
`\operatorname`, `\boldsymbol`, `\not`, and typed Unicode symbols. Text inside
`\text{}` may use any script, including Chinese, Japanese, and Korean. A few
decorations render approximately: `\big` delimiters keep their normal size,
`\boxed` drops its frame, and `\tag{n}` appears as "(n)" at the end of the
formula. `\underbrace{…}_{label}` draws a brace under the expression with
its label centred below. `\overset`, `\underset`, `\stackrel`, `\xrightarrow`,
`\overbrace`, `\phantom`, and `\hspace` are not supported yet; a formula that
uses them shows its source text instead of rendering incorrectly.

## Raw HTML

Document mode natively presents safe standard HTML without executing it. Block
containers (`p`, `div`, `section`, headings, `blockquote`, `pre`, `figure`),
inline formatting (`strong`/`b`, `em`/`i`, `del`/`s`, `ins`/`u`, `mark`,
`code`/`kbd`/`samp`, `sup`/`sub`, `small`/`big`), lists (`ul`/`ol`/`li`,
`dl`/`dt`/`dd`), links, images, line breaks and `wbr`, `details`/`summary`,
tables, and `hr` all render with their native presentation. Safe attributes
such as `align`, image dimensions (pixels or a percentage of the reading
column), and link destinations are honoured; benign ignored attributes such as
`class`, `id`, `style`, `data-*`, and `aria-*` do not reject the block. Unknown
non-executable tags act as transparent containers. The original tags remain in
source and reappear at the caret for editing.

Malformed markup, executable elements (`script`, `style`, `iframe`, form
controls, `svg`, media elements), event attributes, unsafe URLs, and other
unsafe input remain inert literal source. Remote images are never fetched: until
View → Load Remote Images grants the current document, an HTML `<img>` shows its
alt text (or the `[image]` placeholder when no alt is given) instead of its raw
tag, and safe surrounding presentation still renders. HTML export applies its
own escaping rules and never treats raw file HTML as trusted output.
