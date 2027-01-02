# Changelog

All notable changes to Downright are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Version truth lives in a single place — `Config/version.env` — and every
consumer (Xcode project, bundle scripts, the `down` CLI) is verified against it
by `Scripts/sync-versions.sh`. `CFBundleVersion` increases monotonically with
every release; Sparkle orders updates by it.

## [Unreleased]

- **Settings save again with hundreds of restored documents open.** Each
  per-document file watcher now uses one vnode source on its containing
  directory instead of an FSEvents stream that opened a descriptor for every
  ancestor of the watched path. Around 220 watched documents the old streams
  exhausted the process's 2,560-descriptor limit, so changing a setting warned
  that Downright couldn't save it (`NSCocoaErrorDomain error 512`) and new
  watches failed with "could not open kqueue". Recursive directory watches
  keep FSEvents; stopping a watcher releases its descriptor.

- **Merge Session adds a saved session's documents to the current workspace.**
  File → Merge Session… and `down session merge PATH` add documents from a
  named YAML session without replacing open documents, skip files already open
  (and duplicates inside the session), keep the active document, report missing
  files once, and save the updated automatic session.

- **Light/Dark switching updates every open surface.** Toolbar segmented
  labels, the floating inspector's appearance and panel wash, task rows and
  empty states, sidebar widgets, the document text and the density gutter all
  now take the new theme tokens immediately after a live switch. Floating
  panels use a near-opaque wash so document text cannot ghost through them,
  and disabled/unselected inspector tabs meet their contrast floors.

- **Density-gutter hover previews show their section titles again.** The hover
  card no longer hides itself when a sidebar or larger text leaves a narrow
  margin; it falls back to a compact overlay over the prose and clears the rail
  hit area.

- **The Action Bar search button opens Find on the first click.** Toolbar
  controls accept first-mouse clicks, the bar is visible and focused
  immediately without a delayed mask/type reveal, opening no longer forces a
  full-window layout, and closing/reopening Find keeps the last query.

- **Smooth widget-height resizing with an immediate cursor reset.** Dragging a
  widget card's handle updates its height constraint without duplicating layout
  invalidation or reapplying the sidebar, persists the height once on release,
  and restores the arrow cursor on mouse-up, cancel (Escape) and exit.

- **Opening and closing the sidebar is immediate again.** Toggling a sidebar
  now updates only its collapsed state instead of rebuilding the open-document
  list, re-arranging the window stack, recreating widgets and required theme
  work for every preference notification. The 200-document sidebar toggle drops
  from seconds to milliseconds.

- **Toolbar hover and press feedback no longer starts a WindowServer animation.**
  Toolbar buttons now commit opacity and press-scale changes in one
  non-animated Core Animation transaction. Direct layer updates during mouse
  handling had inherited AppKit's implicit 0.25 s action, so every hover,
  press and toggle reaction triggered a full fade of compositor work and a
  visible GPU spike. Feedback stays immediate; the background animation is
  gone.

- **Both vertical sidebars resize again.** The collapse strategy no longer
  hides the resize handle on an expanded sidebar, so dragging the inner edge of
  the primary or secondary sidebar resizes it live and persists its width.

- **Outline and widget cards use the full sidebar width.** Widget card
  headers and bodies now pin their width inside the sidebar column instead of
  drifting to a narrow intrinsic width, so adding Outline shows its heading
  rows (or the right empty state) and collapse/expand keeps the body aligned
  without a stray seam or orphan scrollbar.

- **The whole Add Widget row is clickable.** Hit testing in the picker now
  routes clicks on labels, icons, previews and padding to the widget row, so
  anywhere inside a widget item adds it to the sidebar.

- **Pointing-hand cursor across the Add Widget picker.** Row labels are no
  longer selectable text fields with an I-beam cursor; every part of a row now
  shows the pointer hand.

- **Cleaner Add Widget picker layout.** The popover header and widget rows now
  fill one consistent column with left-aligned icon/title/summary/preview
  hierarchy, full-width wrapped preview plates, uniform row borders and hover
  states, and a content-fitted height.

- **Centered sidebar badge digits.** Project/folder count badges, activity
  badges and opening-order badges draw their numbers from an explicitly
  centered text rect, fixing the off-center single-digit alignment.

- **Resizable sidebar widgets.** Each widget card has a bottom-edge resize
  handle (64–420 pt); dragging resizes it live and persists the height per
  widget across relaunch, with Outline scrolling inside the chosen height.

- **Header appearance switch.** The right side of the window header now has a
  System / Light / Dark control showing the active mode, with a dropdown that
  selects any mode directly and checks the current one. The choice persists and
  updates every open window, sidebar and theme immediately.

### Changed

- **Scrollbars span the full pane height.** The vertical scrollers for the
  sidebar and the document pane now reach the top of their panes instead of
  starting below the action-strip and breadcrumb lanes; content keeps its
  existing start position and the scroller thumbs sit flush with the top of
  their tracks at the top scroll position.
- **Responsive sidebar action buttons.** Buttons in the sidebar action strip
  now show theme-aware hover/pressed feedback, brighten on hover, and show their
  description in a compact quick tooltip after a short delay instead of waiting
  for AppKit's default tooltip timer; changing sort state updates the tooltip
  immediately.
- **Dock-style folder count badges in the sidebar.** Project/folder headers now
  show their open-document count as a compact red circular badge instead of
  faint inline text, and the header's accessibility label names the count. The
  optional project-activity badge uses the theme accent so a new-document badge
  cannot be mistaken for the total document count.
- **Collapsed sidebars hide completely.** Collapsing a vertical sidebar now
  removes it from the window instead of leaving the narrow document-icon rail
  behind, so switching documents means expanding the sidebar again. The
  collapsed presentation is a strategy: the previous 46-point icon rail remains
  available as a second implementation, and future collapse UX can be added
  without branching the sidebar views.
- **Opt-in compact opening order after viewing.** A Settings switch makes
  looking at an ordered document move it one place earlier and re-index the
  other opening numbers contiguously from 1; it stays off by default.
- **Inactive documents release their view hierarchies.** After a document has
  been inactive for five minutes (or when another document becomes active),
  its TextKit and chrome surfaces are released while the document model,
  watcher and reading state stay alive; activating it again rebuilds the view
  from that state. This keeps memory tied to what is being read rather than
  everything opened during the session.
- **The local installer asks where the `down` CLI goes.** `Scripts/install.sh`
  offers a current-user link in `~/.local/bin` (preselected default) or a
  system-wide link in `/usr/local/bin` for everyone on the host; non-interactive
  runs default to the current user. `CLI_SCOPE=user|global` and `BIN_DEST`
  select the scope in scripts.
- **Theme colour resolution is central.** Every window and panel now resolves
  its style sheet through `AppTheme`, so the chosen typography, inline-code
  settings and appearance reach compare, setup, start, update, inspector and
  notice surfaces consistently instead of each view rebuilding its own sheet.
- **Settings points a heavy custom page back at a comfortable one.** When the
  typography matches no preset and at least two of a wide measure, large type,
  loose leading, a steep scale or a heavy weight are set, the Typography pane
  explains that Book or Working returns to a comfortable page. Nothing changes
  until the reader picks one, and every token stays adjustable.

### Added

- **Add widgets directly from the sidebar.** Empty expanded sidebars now show
  a centered **Add Widget** button that opens a picker listing the registered
  widgets with icons, summaries, previews, and added state. Selecting one adds
  it to that sidebar side immediately and persists the choice. Each widget card
  uses a VS Code-style collapsible section header with a disclosure chevron,
  icon, title, and an overflow menu to add, move, or remove it.
- **Full standard HTML rendering in Document view.** Safe README HTML now
  covers the standard presentational vocabulary — block containers, lists,
  block quotes, code/preformatted inline and block text, strikethrough,
  underline, highlight, sub/superscript, small/big text, horizontal rules, and
  transparent unknown containers — with benign unknown attributes ignored
  instead of rejecting the block. Markdown emphasis and links keep working in a
  paragraph that also contains HTML. Without View → Load Remote Images a safe
  HTML image now shows its alt text (or `[image]`) instead of exposing its raw
  tag, and percentage image widths scale to the reading column. Executable HTML
  and unsafe URLs remain inert literal source.
- **Outline sidebar widget.** Settings → Sidebar widgets gains an **Outline**
  widget (off by default) that shows the active document's heading tree with
  indentation, collapsible sections, current-heading highlighting and
  click-to-jump navigation. Widgets can be enabled, ordered, and assigned to
  the left or right sidebar independently, so multiple widgets can share a
  sidebar.
- **Opt-in nested project folders.** Settings → Projects gains **Show nested
  project folders** (off by default). When enabled, each project section shows
  its open documents under a collapsible folder tree derived from their paths
  relative to the project root; when the feature is on, a folder button in the
  sidebar action strip switches the folder tree on and off. Folder fold state
  and the toggle choice persist across launches, root-level documents and
  Non-project documents stay straightforward, and selection, refresh, drag and
  context-menu behaviour keep working.
- **Left and right sidebar header toggles.** The header now has a physical
  sidebar toggle on each side: the left button opens/collapses the left
  sidebar and the mirrored right button opens/collapses the right sidebar
  (initially empty until widgets are assigned). With the Projects/Documents
  sidebar moved to the right, the left button still opens the left sidebar,
  and toggling a side that has no sidebar yet opens the empty secondary sidebar
  there without moving the open documents.
- **Performance spans for diagnostic logs and Instruments.** Named spans
  carry a component path, outcome, count and optional metadata through the
  diagnostic log pipeline and emit `os_signpost` intervals when their component
  is enabled; slow calls are still promoted when logging is off. Existing tab
  switch and window open traces now use the same mechanism.
- **Component routing in diagnostic logs.** Log events can be addressed by a
  dot-separated component path such as `ui.sidebar.projects` or
  `render.textview`; a component can be raised to debug/trace (or quieted) at
  runtime without changing the level for the rest of the app, and the unified
  log uses the component path as its category. Per-component overrides live in
  the `downright.logComponentLevels` defaults dictionary and inherit through
  parent paths; the existing diagnostic file switch and slow-call promotion are
  unchanged.
- **Opt-in numbered citations and bibliography.** Settings → Editor gains
  **Render citations and bibliography**, off by default. With YAML front matter
  `bibliography:` (BibTeX `.bib`, CSL JSON `.json`, or CSL YAML) and optional
  `csl:` naming a numeric CSL style inside the document's folder, `[@key]`,
  multi-citation groups and locators render as `[1]`, `[2]`, … with a generated
  reference list below the document. Inline click moves to the matching entry;
  HTML and PDF export include linked citations and references. Source bytes are
  never changed, reads stay local to the document folder, and with the switch
  off every document stays literal. Quick Look keeps the source syntax.
- **Build details are visible.** **About Downright** now shows the Git commit,
  branch and commit date of the installed build (and a Modified marker when the
  tree had uncommitted changes). `down --about` (also `down about`) prints the
  installed app's path, version, build and the same Git details from the
  terminal; `down --about --app path` inspects a development bundle.
- **Show a document's changes as a rendered diff.** Navigate → Show Changes as
  Diff (⌥⌘D) opens a two-pane comparison of the text at the reader's last review
  against the file's current state, with the same change marks as external
  writes. The command is disabled once the changes are marked reviewed and
  advances that baseline.
- **Documents are numbered by opening order.** The vertical sidebar shows a
  stable opening-order badge on each row (assigned once, kept across tab
  reordering and session restore), and its sort control can order documents by
  that number, ascending or descending, without changing the workspace order.
- **Refresh feedback.** The sidebar's Refresh can briefly settle to a
  checkmark and optionally play a short system sound. Both are in General
  (visual on, sound off by default), and focus/timer refreshes stay quiet.
- **Sidebar document context menu.** Right-clicking a document row offers
  open, close, close others/all, reveal in Finder, copy file path, move tab
  left/right, refresh project groups and collapse/expand project. It acts on
  the clicked document without switching to it.
- **Crash reports are offered, not lost.** After a crash the next launch can
  show the newest macOS crash report with Copy Report, Reveal in Finder and a
  prefilled GitHub issue; Help → Report a Crash… reaches it any time. Nothing
  is uploaded without the reader choosing it.
- **Keep diagrams rendered.** Settings → Editor gains an opt-out for Mermaid
  and PlantUML diagrams, mirroring *Keep tables rendered*: clicking or
  selecting inside a diagram keeps the picture, while typing inside its fence
  still reveals the Markdown source. Source view is unaffected.
- **Project-grouped vertical sidebar.** An opt-in General setting lists open
  documents under their Git project (the nearest `.git` ancestor, including
  worktrees and submodules), with a Non-project section, collapsible project
  headers and a configurable project order (first opened by default, or
  alphabetical). A Refresh button re-scans Git roots; its position, refresh on
  window focus and refresh on a timer are separate options. The 46-point rail
  stays a flat icon list and horizontal tabs are unchanged.
- **The vertical tabs sidebar is resizable.** Drag its inner edge (left or
  right placement) between 160 and 420 points to read complete document names.
  The chosen width persists across launches; the 46-point rail, the
  narrow-window auto-collapse and the horizontal tab strip behave as before.
- **Named YAML sessions.** **File → Save Session…** writes the current windows,
  documents, active document, frames and tab groups to a human-readable YAML
  file under `Sessions` in the Downright support folder; **Load Session…**
  replaces the live windows with the saved session after confirming unsaved
  changes and reports missing files once. `down session save [--name NAME]
  [-o PATH]` and `down session load PATH` expose the same commands from the
  CLI. See `Docs/NAMED-SESSIONS.md` for the versioned format.
- **Crash-safe session, reading state and unsaved-buffer recovery.** Downright
  now writes the session snapshot when a window moves, resizes, changes screen
  or enters/leaves full screen, not only when it quits. Selection, scroll anchor,
  folds and split state save on a short timer while you read, so a forced quit
  keeps your place. Dirty documents journal their raw text in Application
  Support without touching the source file; reopening a file after a crash
  restores the unsaved text as a dirty buffer and clears the journal on save,
  discard or close.
- **GitHub Light and GitHub Dark bundled themes**, alongside Paper Light,
  Solarized Light, Nord, Warm Dark, High Contrast and System. A theme's light
  and dark choices pair through **Follow system appearance** and switch with
  macOS without a restart.
- **User themes from `~/.config/downright/themes`** (or
  `$XDG_CONFIG_HOME/downright/themes`), hot-reloaded alongside the legacy
  `~/Library/Application Support/Downright/Themes` folder. When the same theme
  name exists in both, the XDG copy wins; malformed theme files are skipped
  and user themes are checked with the same contrast validation.
- **Inline code background controls.** Settings → Typography now has a
  **Show inline code background** toggle (on by default) and an **Inline code
  background colour** well (defaulting to the active theme's palette colour).
  Changes apply to open documents immediately and are kept in your preferences.
  Turning the background off leaves inline code in its monospace face with no
  tinted band.

### Fixed

- **Cleaner right sidebar.** The secondary sidebar no longer draws its own
  header row (neither the duplicate collapse button nor the "Sidebar" title);
  collapsing and expanding it lives in the header actions bar beside Find.
- **Clearer sidebar action icons.** Collapse All and Expand All use compress and
  expand glyphs, each document sort mode has a distinct semantic icon, and the
  `Abc` glyph is no longer duplicated when Name sorting is active for both
  projects and documents. Project sort shows the action it will perform and
  its tooltip/localization stay in sync.
- **No empty band below the header.** The document view no longer reserves a
  14-point blank strip for transient bars when none is showing; the sidebar
  action row and document content now meet the header directly, while conflict
  and find bars keep their clearance when present.
- **Revealed front matter and other block objects no longer clip their lines.**
  Switching a block between its rendered form and source (for example a tall
  YAML front matter block revealed by a caret) now recomputes the document
  height, so the full block is visible and scrollable without switching to
  Source and back.
- **Released document surfaces no longer crash on late selection or path-resolution callbacks.** An inactive document now detaches its text views from the shared storage and binds model callbacks to an interface session, and path-token warm completions are scoped to the live interface. An external write or background path warm arriving after a document releases its surfaces is ignored instead of unwrapping the missing view hierarchy.
- **Clear all document opening-order numbers.** The sidebar action bar now has
  a Clear opening-order number button that hides every badge, resets the
  workspace counter to 1, and keeps the open documents in place; it stays
  available in the flat sidebar as well as grouped projects.
- **Configurable project activity badges.** An opt-in Build-style red count
  badge on project headers shows new documents and unread updates in that
  project; clicking the project header clears it. Settings → Projects controls
  the default-off switch.
- **Find opens and focuses from its shortcut.** In a workspace window, adding
  another document controller stole the window's menu-command target, so
  Cmd+F / the menu Find item could validate as disabled or dispatch to the
  wrong document. The workspace now keeps the command target and forwards
  validation and dispatch to the active document; Cmd+F and a remapped Ctrl+F
  open Find and focus its field immediately.
- **Opt-in project unfolding when a document opens.** A new sidebar setting can
  reveal a folded project when one of its documents opens or becomes active;
  it stays off by default so persisted folds remain respected.
- **Collapse All and Expand All for sidebar projects.** The sidebar action strip
  now has one-click controls to fold or unfold every project and the
  Non-project section, with the resulting state persisted for later opens.
- **Collapsed sidebar projects stay collapsed.** The vertical sidebar now
  remembers which project and Non-project sections the reader folded and keeps
  them folded across document opens, window rebuilds, crashes and relaunches,
  instead of unfolding every folder again whenever a document arrives.
- **The previous session comes back after a crash.** Downright marks each run
  while it is active and clears the mark on a clean quit or SIGTERM; if the
  last exit was a crash or SIGKILL, the next launch restores the saved windows
  and documents instead of starting empty, even when it is opened with a file.
  The "Restore windows from the last session" preference is still respected.
- **Scrolling after an inactive document released its surfaces no longer
  crashes.** A coalesced scroll callback from the released document is now
  dropped instead of unwrapping the missing text surface.
- **The transient change notice no longer crashes when dismissing after a
  document released its surfaces.** The notice's dismissal completion now
  ignores a released or replaced notice instead of unwrapping the missing root
  view.
- **One highlighted sidebar row.** Switching documents clears the grey hover
  fill left on the previous row, so only the active document reads as
  selected.
- **Theme and appearance resolve centrally.** Activating an open document no
  longer re-applies the appearance it was created under, which could flip the
  window between light and dark when switching documents in the sidebar.
  Every document resolves the same theme and current window appearance.
- **One copy control per code block.** Hovering a fenced code block no longer
  paints a second, smaller copy button under the closing rule; the copy target
  lives on the opening fence only, and clicking the closing band just places
  the caret.
- **Code blocks end with the band, not a stray rule.** The closing fence no
  longer paints a second horizontal edge under the last code line; the rounded
  tinted band and the following block spacing already bound it.
- **Bare paths are no longer styled as inline code.** A recognised path keeps
  its existence state, hover and activation, but no longer borrows the inline
  code marker, mono face or reserved air. In a heading such as
  `## flip-audio-format.swift → `~/.local/bin/flip-audio-format`` only the
  backticked span reads as code.
- **External rewrites no longer draw the previous text over the new one.** When
  an agent or another editor rewrites an open file with a changed length, the
  renderer now re-lays out everything after the first change instead of keeping
  cached layout fragments from the previous generation. Unchanged pages no
  longer look bolder (doubled antialiased glyphs) and changed paragraphs no
  longer show old and new lines overlapping.
- **Inline HTML images inside Markdown headings render in place.** A heading
  such as `# <img src="docs/specs/logo.svg" width="40" align="top" alt="logo" /> shop-inventory`
  now shows the logo inline before the heading text instead of exposing the
  `<img …>` tag as literal source. `width`, `height`, `align` (`top`, `middle`,
  `bottom`, `baseline`) and `alt` are honoured; missing or unsafe images fall
  back to alt text or literal source, and file bytes never change.
- **Source view shows raw inline code.** Inline code spans and recognised path
  tokens no longer paint tinted pills or reserve pill spacing in Source view or
  a scoped Source Focus; the backticks and code words read as plain monospace
  source. Returning to Document view restores the rendered pill.
- **Inline code sits cleanly inside its paragraph.** The tinted background
  previously filled the whole line box, which read as a tall slab around each
  code word and could creep over the words beside it. It now hugs the code
  glyphs with a small vertical inset, follows the line's real baseline, and the
  configured spacing is reserved in layout so the background stops at the
  neighbouring word. Line height is unchanged in body text, bold/italic spans,
  links, headings and wrapped lines.
- **Selecting another open document in the tab sidebar** no longer freezes the
  window. A row click refreshed the tab list by destroying and rebuilding every
  row while AppKit was still tracking the click; sidebar rows and horizontal
  chips are now updated in place, keeping the clicked view in the hierarchy.
- **Sidebar document names stay readable after a dark↔light theme switch.** Row
  titles, paths and close controls only received their colours when the row was
  created, so a theme or appearance change left light-theme text on a dark
  surface (and the reverse). Row and chip styling is now reapplied from the
  active theme's style sheet whenever it changes.

## [2.10.0] - 2026-12-13

### Added

- **A live typography sample** at the top of Settings → Typography: a heading, a
  sentence with a link and inline code, and a line of source, rendered at the
  size and weight you have chosen. Choosing a face used to mean finding a
  document to look at.
- **Recent documents on an empty workspace.** A New Window starts with its four
  most recent documents as buttons, opened into that window, instead of a blank
  page with one button.
- **Drag a tab to reorder it**, in the horizontal strip and in the vertical
  sidebar. A drag is only a drag once the pointer has travelled 4 pt, so a click
  still selects immediately; the drop reports the index under the pointer and the
  workspace clamps it, keeping the active document active.
- **Empty workspaces are numbered** ("Window 2"), so two of them are
  distinguishable in the Window menu and in a session.

## [2.9.0] - 2026-12-13

### Added

- **Move Tab Left / Right** (⌃⌘←, ⌃⌘→), in the View menu under Tab Placement.
  Documents were listed in the order they were opened with no way to change it;
  the tab order is now the reader's, the active document stays active through a
  move, and the session writes the order it is in. Drag-to-reorder is not built
  yet — it is tracked separately.

### Verified

- A session that lost files explains it **once**: one warning naming up to six
  of them and counting the rest, rather than a line in a log nobody reads. The
  files that do exist still open.
- A very large session is reported as large in the restore timing line
  (`large=true` past 50 documents) and stays lazy: six restored documents
  register six controllers and build exactly one surface — the one that is
  shown.

## [2.8.0] - 2026-12-13

### Added

- **View → Tab Placement** lists the three placements with the current one
  checked: horizontal, vertical left, vertical right. The toolbar button toggles
  the sidebar; this is the one place that says where the tabs live and how to get
  back to the horizontal strip, instead of a settings pane a reader has to find.
- **Close Others** and **Close All** (⌥⌘W) in the File menu, for a workspace with
  twenty documents open. Both confirm unsaved changes, one document at a time,
  and a cancelled prompt stops the sweep rather than silently skipping a tab.
  Close Others stays out of the default key map: it is a menu and palette item,
  where it cannot be hit by accident.

## [2.7.0] - 2026-12-13

### Added

- The horizontal tab strip says when it continues: a shade on whichever edge
  has chips beyond it, gone when they all fit. The active chip is scrolled into
  view after a switch, so a document opened from the palette, a link or the
  sidebar never leaves its chip out of sight.
- Joined workspaces stay joined. Two windows merged into one native macOS tab
  group come back as one group after a relaunch: the session records a
  `tabGroup` number per workspace and rejoins them on restore. Sessions written
  before this reopen as separate windows, as they did.

### Verified

- Native window tabs belong to workspaces and nothing else. Two workspaces join
  into one tab group; a document never gets a window of its own — it shares its
  workspace's window — so AppKit has nothing to put in a tab; activating a
  document in a background workspace switches to it; closing one tab leaves the
  other workspace open.

## [2.6.0] - 2026-12-13

### Added

- **File → New Window** (⌘⇧N) opens a second workspace. The workspace model
  arrived in 2.0.0, but with exactly one window its point — several workspaces
  side by side, each with its own documents — was latent. ⌘N keeps creating a
  document, so nothing already learned moves.
- A window with no document is a real state and says so: a symbol, one line and
  **Open a Document…**, which opens into *that* window rather than whichever
  one happens to be key while the panel is up.

### Fixed

- Quitting with several windows restores every one of them. The session already
  stored a list of workspaces, but a window with no documents was dropped on
  save and skipped on restore, so a New Window left empty disappeared at the
  next launch. Empty workspaces are now written and reopened.
- Closing the last document of a workspace whose documents were restored but
  never activated left an empty window open: the "last document left" decision
  was made only when the closed document was the active one. It now follows the
  document list.

## [2.5.0] - 2026-12-13

### Added

- The window can be narrower than the expanded sidebar. With vertical tabs on,
  the minimum window width was 780 points whenever the sidebar was expanded, so
  split screen and small displays simply could not be used. The floor is now 520
  points for both placements, and below 760 points of content width the sidebar
  collapses to its 46 pt rail, expanding again above 800. The gap between the two
  thresholds is deliberate: a window parked at the edge cannot flicker between
  states.
- The collapse is transient. The reader's own "collapsed" setting is never
  written, so widening the window restores exactly the state they chose, and an
  explicit collapse is never overridden by width.

### Fixed

- A resize arriving while the window was still building its chrome dereferenced
  a width constraint that did not exist yet. It is optional in the reflow now.

## [2.4.3] - 2026-12-13

### Fixed

- The glyph inside a glass toolbar button (Find, and the other circular
  controls) stays in the middle of its circle. It was positioned with
  `symbolView.frame = bounds.insetBy(dx: 8, dy: 8)` in the button's `layout()`,
  measured against the button while its superview — the glass's content view —
  had not been resized yet. Depending on which layout pass came first, the
  magnifier landed at the bottom-left of the circle, small and half outside it.
  The glyph is now centred in the glass with two constraints, so the ordering
  cannot matter, and it keeps its 15 pt size instead of scaling with the button.

## [2.4.2] - 2026-12-13

### Fixed

- The Settings window no longer draws a scrollbar when there is nothing to
  scroll. Each pane's form was pinned to at least the clip view's height, which
  made "the content fits" and "the content exactly fills the window" the same
  scrollable state; with a legacy scroller style — or a connected mouse — that
  state drew a full-height grey bar down the right edge of every pane. The form
  now hugs its own height and the scrollers hide themselves (the Keys table
  too), while a window shorter than its pane still scrolls.

## [2.4.1] - 2026-12-13

### Fixed

- The Settings window keeps the size you give it. Every pane switch set the
  window to exactly 760 points wide and a hardcoded height for that pane, so a
  window you had widened snapped back to 760 and one you had shortened grew
  again — the size could never survive moving between General, Typography and
  Keys. Each pane now has a *floor* instead: the window grows only when the
  pane would otherwise be clipped, never shrinks, never touches the width, and
  keeps its top edge so it grows downwards rather than jumping.
- The window's first size is only applied when no frame has been saved, so the
  size you left it at is what opens next launch.

## [2.4.0] - 2026-12-13

### Added

- **Inline code family** — a code word can use a different monospace face from
  a code block. Preset keeps them the same. The chosen face is calibrated the
  same way as the code face (x-height corrected, `monoSizeAdjust` honoured), so
  the size setting keeps its meaning when only the face changes.
- **Inline code spacing** — 0–12 pt of air on each side of a code word,
  replacing the constant 5 pt. The pill is measured from the glyphs, so this is
  the whole gap to the words beside it; a fragment's drawing surface is widened
  by the largest value the setting allows so a wide pill is never clipped.

Both are the remaining inline-code items from
[Docs/READING-TYPOGRAPHY.md](Docs/READING-TYPOGRAPHY.md) and close the last of
fork issue #4.

## [2.3.0] - 2026-12-13

### Added

- **Reading presets** — Settings → Typography → Reading preset: **Book** (17 pt,
  70 characters, 1.65 leading, semibold headings), **Working** (15 pt, 90,
  1.5) and **Dense** (14 pt, full width, 1.45, regular headings). One choice
  sets size, measure, leading and both weights, which is what a reader would
  otherwise have to find across four rows. Family, code settings and every
  other token are left alone, any token stays individually adjustable, and the
  row reports **Custom** as soon as the page no longer matches a preset.
- The measure row marks a line as **wide** past 90 characters, and the help text
  says why: beyond that the eye stops returning to the next line.

## [2.2.0] - 2026-12-13

### Added

- **Body weight** (Light / Regular / Medium) and **Heading weight** (Preset /
  Regular / Semibold / Bold). Both were constants: prose was always `.regular`
  and headings always bold to H3, semibold H4–H5, so a family whose regular face
  reads heavy on a dark ground could not be calmed down at all. Preset keeps the
  designed hierarchy; H6 stays the italic note in every case.
- The concept behind these settings and the open decisions are written down in
  [Docs/READING-TYPOGRAPHY.md](Docs/READING-TYPOGRAPHY.md).

### Changed

- The heading scale is flatter at the top: exponents `[2.25, 1.6, 1.1, 0.4,
  −0.35, −0.55]` instead of `[3, 2, 1.25, 0.5, −0.5, −0.75]`. An 18 pt body at
  ratio 1.333 used to give a 42.7 pt H1 and a 32 pt H2 — headings that shout
  over the prose between them. It now gives 34.2 pt and 28.6 pt, with the
  hierarchy carried more by the space above a heading, which was already six
  grid units.

### Fixed

- A settings file or theme written before a typography field existed keeps every
  choice it does have. The type decoded as one value, so a missing field would
  have reset the whole typography to the default; it now decodes field by field.

## [2.1.2] - 2026-12-13

### Fixed

- Every piece of text in a document follows `Font family`, not just the prose.
  Callout titles, the callout label, the metadata header and the narrow table's
  column labels were `NSFont.systemFont(weight: .semibold)` — SF Pro SemiBold on
  every machine, whatever family the reader chose. So the parts of a document
  that announce something looked identical, and bold, across every family,
  while the prose around them changed: with Avenir or Georgia selected, "Note"
  and the metadata header stayed SF Pro. They now use the chosen family's own
  semibold via `StyleSheet.emphasizedBodyFont(weight:size:)`.

## [2.1.1] - 2026-12-13

### Fixed

- Inline code honours `Code → Monospace family`, size adjust included. The face
  was already the configured monospace family, but the size was a hardcoded
  `0.94 × block point size`, which skipped `monoSizeAdjust` and the x-height
  correction: at the default 0.88 an 18 pt body drew code at 16.9 instead of
  15.2, so code read about 10% larger than the setting asked for and moved with
  the body face and size. The ligature switch now reaches inline code as well —
  the `.ligature` attribute is what suppresses them at layout time, and inline
  code never carried it. A heading's inline code scales with the heading
  instead of taking the body's calibrated size.
- A selected paragraph no longer draws its inline-code pills over the selection
  highlight, which stacked a rounded box on top of the selection and made a
  selected code word look like a box inside the text.
- The pill's side padding grows from 3 pt to 5 pt: the gap between a code word
  and the following word was one space minus the padding, so the next word sat
  against the box.

## [2.1.0] - 2026-12-12

### Added

- Inline code can be drawn without its hairline border. The edge was there for a
  reason — on a dark ground the pill's fill alone is a faint smudge, and pushing
  the fill brighter turns it into a slab, so a 1px edge let the fill stay quiet
  and still bound the span — but it also puts a box around every code word in a
  sentence. Settings → Editor → Display → "Borders around inline code" turns it
  off and leaves the tint, which reads with more air between a code word and the
  prose either side. On by default, so nothing changes unless asked; the choice
  survives a theme switch, a reader profile and a restart.

## [2.0.5] - 2026-12-12

### Fixed

- The document name in the titlebar sizes to its own text. It was pinned at 220
  points, so a short name floated in empty space and every document looked the
  same width. Short names now take about 120 points, long names grow to 360 and
  then truncate, and a document state label ("Changed externally", "Conflict")
  widens the item while it is shown.

## [2.0.4] - 2026-12-12

### Fixed

- The Document/Source control is readable in every window and appearance state.
  Its labels used system label colours, which are translucent by design (label
  0.85, secondary 0.50, tertiary 0.26) and tuned for system backgrounds:
  unselected text in an inactive window measured 1.9:1 in light and 2.3:1 in
  dark on the control's pill, and unselected text in an active light window
  3.95:1. The control now derives opaque colours from the theme's text and pill,
  dims each state only as far as its floor allows (4.5:1; 3.0:1 for unselected
  while the window is inactive; 7:1 with Increase Contrast) and follows the
  app's active state as well as the window's key state.

## [2.0.3] - 2026-12-12

### Fixed

- A window with many documents no longer widens itself to the size of its tab
  list. The horizontal strip laid out every chip even while hidden, and its
  scroll content was pinned to the visible width, so Auto Layout could only
  satisfy both by growing the window — the window ended up as wide as the sum
  of its tabs and could not be shrunk back. The visible surface now carries the
  rows and the strip scrolls instead of demanding width.

## [2.0.2] - 2026-12-12

### Fixed

- A session with many documents opens again. Restoring 85 documents built every
  document's full surface at launch and aborted inside SwiftUI's AttributeGraph;
  a restored document is now registered and built only when first shown.
- A window saved wider or taller than the screen is restored within the screen,
  so its edges stay reachable and it can be resized again.

## [2.0.1] - 2026-12-08

### Fixed

- The start window (Recent Files) closes from its traffic lights again. The
  window draws its content under the titlebar, and AppKit placed that content
  above the titlebar container, so clicks on the close, minimise and zoom
  buttons landed on the canvas instead of the buttons.

## [2.0.0] - 2026-12-08

### Changed

- **Documents live inside the window, not in windows of their own.** A window
  is now a workspace: it owns its position, size, full-screen state and Space,
  and only the document behind the tab bar changes. Moving or resizing the
  window and then selecting a document keeps that window exactly where you put
  it.
- The horizontal tab bar is Downright's own strip, drawn inside the window.
  Native macOS window tabs are left for what they are: joining two Downright
  windows, each a full workspace with its own documents.
- Ctrl-Tab and Ctrl-Shift-Tab cycle documents in both placements. Cmd-W closes
  the document, not the window; the window's close button closes the workspace,
  prompting for any unsaved document.
- The session file records one window per workspace with its document list, and
  upgrades a session written when every document was its own window.

### Removed

- The workaround that hid the native tab bar by dissolving tab groups and
  ordering document windows out. It existed because AppKit no longer lets an app
  hide a tab group's strip; not creating the group is the fix.

## [1.6.3] - 2026-12-08

### Fixed

- Selecting a document after moving or resizing the window keeps that window.
  The target takes the clicked window's frame before it is shown, so the window
  you arranged is the one that displays the document you picked, instead of the
  old window disappearing and another one appearing where it used to be.

## [1.6.2] - 2026-12-08

### Changed

- A vertical placement now behaves as **one window**. The other open documents
  stay loaded, on the same frame, but are ordered out, so Mission Control, the
  Window menu and Cmd-` see a single window — as with tabs. Closing the visible
  document brings the next one forward, and the Window menu's Show Previous /
  Next Document cycle the open documents in both placements (Ctrl-Shift-Tab and
  Ctrl-Tab, previously bound to AppKit's tab-group action, which a vertical
  placement has no group for).

## [1.6.1] - 2026-12-08

### Fixed

- The native tab bar is really gone while a vertical placement is active.
  AppKit stopped honouring the tab-bar toggle (macOS 26 and later), so hiding
  the strip after the fact was impossible and the two surfaces could both be
  visible. A vertical placement now keeps **one window per document** instead
  of putting them in a tab group, which is what draws the strip. The documents
  are stacked on one frame, so switching still looks like one window; they do
  show up as separate windows in Mission Control and in Cmd-` cycling.

## [1.6.0] - 2026-12-08

### Added

- **One setting decides where document tabs live.** Settings → General → Tabs →
  Document tabs is now a single choice — horizontal (the native tab bar above
  the editor), vertical on the left, or vertical on the right — instead of a
  sidebar switch plus a separate side. An existing vertical setting is migrated
  to the matching placement, and the toolbar button keeps switching between the
  vertical list and its collapsed rail.

## [1.5.1] - 2026-12-08

### Changed

- Tab switching is now timed end to end: the diagnostic log records the click
  until the target window is key, for the vertical sidebar and for native tabs.
  Both surfaces also share one activation service, so the open-document list
  and the switch measurement happen in one place instead of two.

## [1.5.0] - 2026-12-08

### Added

- **Diagnostic logging**, off by default under Settings → General → Diagnostics.
  When on, Downright records how long opening a document, switching tabs, and
  restoring the last session take in
  `~/Library/Logs/Downright/downright.log`, rotated at 5 MB. Measurements over
  50 ms also reach the unified log (`log show --subsystem
  com.ezzy.downright`), so a release build reports stalls without writing a
  file. Turn it on from Settings, or with `mise run downright:logging-on`.

### Fixed

- Clicking a document in the vertical tab sidebar switches to it again. The
  click used to re-key the window that owns the sidebar after activating the
  target, which reselected the previous tab when documents shared a native tab
  group, and pulled the old window back in front otherwise.

## [1.4.1] - 2026-12-08

### Fixed

- While vertical tabs are enabled, the native horizontal tab bar is hidden and
  its height returns to the document. Turning the feature off brings the strip
  back for tab groups.

## [1.4.0] - 2026-12-08

### Added

- **Vertical tabs**, opt-in under Settings → General → Tabs. A structural
  sidebar beside the editor lists every open document; it collapses to an
  icon-only rail from the button next to the document name and can sit on the
  left or the right. Selecting a row activates its window/tab; closing uses the
  normal save/discard flow. Tree tabs remain a later opt-in.

## [1.3.1] - 2026-12-07

### Fixed

- Open windows survive a forced quit. `SIGTERM` — `killall`, an updater helper,
  a deploy script — now writes the session before exiting, so **Restore windows
  from the last session** also works after an update or a `killall` deployment.
  A normal Cmd-Q already did this. Unsaved contents are still not written by a
  forced quit.

## [1.3.0] - 2026-12-07

### Added

- **Keep single newlines as line breaks** (Settings → Editor). CommonMark joins
  the lines of a paragraph with spaces; this option renders each source line on
  its own line in the viewer and in HTML/PDF export. The file is never changed.
  Explicit hard breaks (two trailing spaces or a backslash) behave as before.

## [1.2.1] - 2026-12-07

### Fixed

- The whole document identity opens the document menu: icon, name, folder
  subtitle and the space between them. The title area previously handed the
  click to the window-drag gesture, so only the small proxy icon worked.
- The document menu itself offers **Copy File Path** and **Copy File Name**
  before the folder chain and Reveal in Finder.

## [1.2.0] - 2026-12-07

### Added

- **Copy File Path** and **Copy File Name** in the editor context menu, the
  document menu, and the File menu (also in the command palette).
- Clicking the document name or its folder subtitle now opens the document
  menu, not just the small proxy icon. The menu keeps the folder chain and
  **Reveal in Finder**, with the copy actions first.

## [1.1.6] - 2026-12-07

### Fixed

- The inspector refits when you switch tabs, so Document no longer opens at
  the Tasks strip height and Profiles no longer inherits a previous section's
  frame.
- The floating panel uses a larger share of the window (78%) and the Document
  outline declares a usable minimum. A form taller than a short window still
  scrolls.

## [1.1.5] - 2026-12-07

### Fixed

- Every inspector tab — Tasks, History, Profiles, Document — is available from
  the first open, whether the panel came from the toolbar button or a menu.
  Choosing an unvisited tab materializes its panel; Document lands on the
  outline until a document panel replaces it.

## [1.1.4] - 2026-12-07

### Fixed

- Reader Profiles scrolls its form in a short window instead of compressing
  the rows, so the profile popup, custom-name field, setting rows and
  Revert/Done no longer overlap.
- Reader Profiles has its own **Profiles** inspector tab instead of appearing
  under **Document**. The Document tab keeps document-scoped panels.

## [1.1.3] - 2026-12-07

### Fixed

- Tasks keeps the inspector's tab strip from the first open. History and
  Document stay visible but disabled until visited, instead of the whole tab
  bar appearing only after one of them had been opened.
- Reader Profiles reopens on the first invocation after it has been closed.
  Choosing it while Tasks is showing switches to the Document tab instead of
  tearing the inspector down.

## [1.1.2] - 2026-12-07

### Fixed

- Reader Profiles no longer opens with overlapping or clipped rows. The picker
  declares its floating height from its own row metrics instead of being
  measured before it is attached, so the profile popup, custom-name field,
  setting rows and Revert/Done always have room.
- Floating panels are now effectively opaque — `0.95` alpha, `0.99` with
  Increase Contrast — rather than letting the document ghost through the body.
  Only the rim and lensing remain as material cues.

## [1.1.1] - 2026-12-07

### Fixed

- Floating panels — Tasks, Reader Profiles and the inspector host — keep a
  readable body over document text in both appearances. The glass texture is
  unchanged, but a themed wash now sits between it and the content instead of
  letting the prose behind the panel stay legible through it.
- A Reader Profile's measure (including `120 characters` and `Full width`), type
  scale and motion preference now survive theme, appearance and Settings
  changes. Opening Reader Profiles no longer changes the document, and does not
  need to be reopened to restore the chosen width.

## [1.1.0] - 2026-12-06

### Added

- **Keep tables rendered** (Settings → Editor) leaves a table as a table when
  you click into it or select text inside it, instead of swapping the block to
  its Markdown source. Typing in the table still reveals the source so in-place
  edits stay visible, and Source and Edit Table… behave exactly as before.

## [1.0.30] - 2026-12-02

### Fixed

- Typing with Find open updates the matches in place. After you close Find, ⌘G still takes you to the next match.
- Scrolling just after typing keeps the line you scrolled to while the document finishes updating.
- Find in Selection uses the text you selected in the active pane. Replace All stays within that selection.
- Each split pane keeps its own selection and reading position when another app edits the file. Closing the split keeps your place in the active pane.
- Discarding edits after a split-pane Replace All restores the saved text without crashing.
- When another app saves the same text, Downright treats it as saved. Undo still works and prompts you to save if you close with earlier text.
- Downright shows a warning if it can’t read an external change. Your edits and any pending conflict stay available while it waits for a readable version.
- Tidy refreshes a preview that changed while you were reviewing it. Table edits apply in one undo step when you click Done. Cancel discards the draft.
- Workspace search opens the correct word and line in UTF-16 files and files with mixed line endings.
- An animated image you started keeps playing when you edit elsewhere in the document.

## [1.0.29]

- Updated the automated checks used to build and verify Downright.

## [1.0.28]

### Added

- Simplified Chinese (`zh-Hans`) localization for the macOS app and Quick Look
  preview extension, including menus, settings, panels, alerts, and bilingual
  Command Palette search. Downright follows the macOS language by default and
  adds an explicit language selector in Settings → General → Language.
- Thanks to [@DHKun](https://github.com/DHKun) for the translation and
  localization work.

## [1.0.27] - 2026-11-26

### Fixed

- The Downright disk image is now signed so macOS can verify the download itself.

## [1.0.26] - 2026-11-26

### Fixed

- Local photos with rotation metadata keep the correct proportions in the document.

## [1.0.25] - 2026-11-22

### Fixed

- Display math written across line breaks in a table cell, as
  `$$ <br> … <br> $$`, is typeset instead of showing its LaTeX and the `<br>`
  tags. Only a cell holding exactly one such formula changes.
- `\underbrace{…}_{…}` draws a brace under its expression with the label
  centred below it, instead of the "Formula could not be typeset" box.
- The Front Matter editor keeps the Add Field controls on separate rows in
  short windows. The field list scrolls to make room.
- Block math stays sharp on Retina displays instead of drawing at half
  resolution.
- Tables and diagrams show their Markdown when you click or arrow into them.
  When the caret leaves a table, diagram, image or front matter, it returns to
  its rendered form immediately, including after switching back from Source
  Focus. Clicking an image opens it. Option-clicking reveals its Markdown.
  ([#68](https://github.com/ezzy1630/Downright/issues/68))
- Math inside table cells is typeset like math in a paragraph, in both the
  column and the stacked table layouts, instead of showing its LaTeX. Rows and
  columns size to the formula. A formula Downright can't typeset still shows
  its LaTeX, and so does a formula in a column heading when a narrow table
  shows its headings as field labels.

## [1.0.24] - 2026-11-18

### Added

- Choose any installed font for document text and headings in Settings →
  Typography → Font family. "Preset Default" keeps the Reading (New York) or
  Working (SF Pro Text) font, and code keeps its own monospace font. If a font
  you chose is later removed, documents go back to the preset's font, and HTML
  export uses your chosen font too.
  ([#61](https://github.com/ezzy1630/Downright/issues/61))
- Pressing Return at the end of a bulleted, numbered, or task item starts the
  next item. Return on an empty item ends the list or moves it up a level.

### Fixed

- In a narrow Quick Look window, the heading preview no longer covers the
  document map beside it, so every heading stays reachable.
  ([#62](https://github.com/ezzy1630/Downright/issues/62))
- Quick Look opens empty files, shows images stored next to the document,
  responds to the arrow keys right away, names the right heading when you
  hover the map, and recolors the map when you switch between light and dark.
  Very large files no longer show broken characters where the preview stops,
  and the metadata card no longer offers an Edit button that can't work there.
- Finder thumbnails show a document's opening text instead of a badge.
- Clicking a display formula, including one right after a heading, reveals
  its LaTeX and keeps it visible while you select it, so you can select and
  edit the source again. Double-click selects the LaTeX and triple-click its
  line. Multiline and inline formulas work the same way.
  ([#63](https://github.com/ezzy1630/Downright/issues/63))
- Copying or cutting formatted text no longer picks up stray Markdown
  markers, and pasting it back no longer doubles them.
- Double-clicking a bold or italic word selects the word instead of a
  formatting marker. In Document mode, Option-double-click selects a word
  inside a link.
- Tables stay visible after you undo an edit above them.
- Copy Code appears when you hover either end of a code block, including
  after you scroll past its top.
- Selecting a heading's `#` and typing replaces it as expected, multi-line
  pastes stay inside a focused source block, you can click and type on the
  last line of an unfinished code block, Copy Code keeps lines that only look
  like fences, and a code block that starts on a list item's line is
  recognized.
- Keep Mine saves the text you see, even after Undo returned it to the saved
  version. If another change lands on disk before Keep Mine finishes,
  Downright keeps that change and shows the conflict again instead of
  overwriting it.
- Recreate File no longer overwrites a version that arrives while you're
  recovering a damaged file.
- Checking off a task, or adding or moving one in the Task panel, no longer
  saves the document's other unsaved edits along with it. In a document with
  unsaved changes, the task change waits for your next save like any other
  edit; in a saved document it still saves right away.
- Choosing Discard when you follow a link away from unsaved changes now drops
  those changes, even if the linked document opens in another tab.
- Go to Line lands on the right line in files with mixed line endings, and
  Source mode keeps each line on its own numbered row in those files.
- Switching from Document to Source and back without scrolling returns to
  exactly the same place instead of shifting by part of a line.
- Clicking a link to a document that's already open switches to its tab or
  window instead of opening a second copy of the same file.
- `down --line`, `--review`, and `--edit` now work when Downright is already
  running, instead of opening the file at the top. If you pass more files
  than fit in one request, `down` says so instead of silently opening
  nothing.
- Code is set in SF Mono as designed. On Macs where SF Mono isn't installed as
  a separate font, code had fallen back to Menlo and Settings listed SF Mono as
  "not available".
- VoiceOver reads the name of every popup menu in Settings.
- `down export` no longer crashes on an image link without a file path, and
  `down watch` reports changes only for the files and folders you name,
  including folders reached through a symlink.
- When an update has downloaded in the background, resting the pointer on
  the title bar's "Update Now" button shows that update's release notes
  instead of "No release notes for this build." The fix takes effect for
  updates offered after you install this version.

## [1.0.23] - 2026-11-13

### Fixed

- Permission prompts, such as "Read a file from outside this document's
  folder?", respond to clicks again. Clicks inside the floating Tasks,
  History, and Document panels no longer land beside the button you pressed.
  In a short window the prompt keeps every choice visible and separate,
  scrolling its explanation instead of squeezing the buttons together, and
  long file names are shortened in the middle so their extension stays
  readable. ([#56](https://github.com/ezzy1630/Downright/issues/56))
- Math renders more of the LaTeX written for KaTeX, MathJax, Typora, and
  Obsidian instead of showing the formula's source. Newly supported:
  `\dfrac`, `\tfrac`, `\cfrac`, `\operatorname`, `\boldsymbol`, `\not=`,
  `\iint`, `\big(`, `\middle|`, `\tag{1}`, `\label`, and `\&`; `align`,
  `align*`, `equation`, `gather*`, `gathered`, `multline`, `array`, and
  `smallmatrix` blocks; and symbols such as `\leqslant`, `\implies`,
  `\therefore`, `\varnothing`, and `\checkmark`. Chinese, Japanese, and Korean
  text inside `\text{}` now appears instead of disappearing, as do typed
  symbols such as `α` and `≤`.
  ([#55](https://github.com/ezzy1630/Downright/issues/55))

## [1.0.22] - 2026-11-03

### Fixed

- Completed image loads now refresh the visible text surface, replacing stuck
  loading placeholders. Documents with many local images load pictures when
  they are visible instead of during offscreen layout. Hovering no longer starts
  repeated loads that can evict the visible picture. Image dimensions survive pixel-cache eviction,
  and the cache accounts for downsampled pixels correctly. Adjacent image-only
  lines keep independent image fragments. Unreadable local pictures settle on
  a missing-image message.

## [1.0.21] - 2026-11-03

### Added

- A one-time GitHub star suggestion after five document opens and ten minutes
  of foreground reading. It waits for idle input, leaves editing focus alone,
  and keeps eligibility and dismissal state entirely on your Mac.
- Local PlantUML rendering for `plantuml` and `puml` code fences in the Mac
  app, alongside existing Mermaid diagrams. No Java installation, WebView,
  or diagram server is required. Source Focus keeps the original diagram
  text editable. External includes and downloaded libraries stay disabled;
  Finder previews retain PlantUML fences as code.

### Fixed

- Code block backgrounds no longer cover text selection. Selected text uses
  a contrasting foreground so syntax colours cannot disappear into the highlight.
- Theme changes during an edit wait for the current parse, preventing a crash
  from applying the previous document revision's ranges to the new text.

### Maintenance

- Updated Sparkle to 2.10.1 across SwiftPM, Xcode, and release signing tools,
  with a consistency check that prevents partial dependency updates.
- Updated the pinned GitHub Actions cache and artifact upload actions.
- Shared release validation now runs source budgets, native acceptance, and
  updater acceptance concurrently and requires all three before publication.
  Added retained diagnostics, explicit skipped coverage, and fixed-seed source
  and editing checks.

## [1.0.20] - 2026-10-28

### Fixed

- Editing and deleting words in document mode preserve the reading position
  and caret alignment, including in large documents. Stale queued repairs no
  longer override newer edits or selections, and repeated scroll repairs no
  longer accumulate fractional position errors.
- Deferred layout repairs during typing restore the reading position before
  drawing, avoiding a forced repaint of the intermediate viewport.

## [1.0.19]

### Fixed

- Editing and deleting words in document mode preserve the visible reading
  position, including in large documents. Queued layout repairs no longer
  restore stale positions after a newer edit or selection.
- Scrolling keeps visible text aligned with caret placement and word deletion.

## [1.0.18] - 2026-10-27

### Added

- Inline Markdown images and linked HTML badge rows in the Mac reader. Remote
  images load only after View → Load Remote Images grants the current document;
  animated images start paused with Play/Pause controls.
- Full width and finite 60–120 character reading measures, carried through
  reader profiles, HTML export, and Quick Look previews.

### Changed

- Faster parsing, diffing, syntax highlighting, and decoration. An initial Apple M4
  release snapshot improved ten pipeline cases by 30–72%; later conservative
  comparisons exceeded 25% in seven cases, so that percentage goal is not
  consistently certified across all ten.
  [Measurements and limits](https://github.com/ezzy1630/Downright/blob/main/Docs/PERFORMANCE.md#release-pipeline-comparison-2026-10-27)
  include raw runs and distinguish source-edit timing from visible rendering.
- Lower large-document allocation and layout costs, including compact parsed
  spans, lazy paragraph presentation, bounded task-panel layers, and shorter
  lifetimes for parser and mode-transition buffers. The below-150-MB interactive
  session target remains uncertified; the latest 126.2 MB result covers opening
  the stress document only.

### Fixed

- List ornaments retain their marker and interaction metadata after editing
  continuation paragraphs and undoing the edit, including nested callouts.
- Source presentation keeps the text view wide enough for its text container.
- Clicking rendered links works with hidden Markdown syntax, including links
  on the first line and in later paragraphs.
- Split panes retain the current document’s remote-image permission. Opening a
  different file revokes permission without rebuilding stale image ranges.

### Maintenance

- CI reuses compatible build graphs while retaining source tests, release
  performance budgets, and packaged-app checks. Automatic CI runs on main;
  feature branches can run it manually.

## [1.0.17]

### Added

- Choose what happens when the last document closes in **Settings → General →
  When the last document closes**: Show start window, Quit Downright, or Do
  nothing. Show start window remains the default. ([#42](https://github.com/ezzy1630/Downright/issues/42))

### Changed

- **Reading width follows your choice.** Settings → Typography → Measure
  (characters) now supports 60–110 characters, including reader profiles and
  HTML export. The default stays at 70; narrow windows fit the column to the
  available space without overriding the saved setting.
  ([#41](https://github.com/ezzy1630/Downright/issues/41))
- Faster parsing of long Unicode-heavy lines and outline searches, with lower
  memory use for large documents. Hidden syntax and split panes materialize
  layout as needed. [Performance measurements and remaining limits](https://github.com/ezzy1630/Downright/blob/main/Docs/PERFORMANCE.md)
  distinguish source-edit timing from whole-app rendering and peak memory.

### Fixed

- **Local Markdown links open inside Downright.** Sibling paths, encoded
  filenames, and heading fragments resolve correctly. Back/Forward restores
  the document and reading position, and failed or cancelled opens leave
  history unchanged. ([#43](https://github.com/ezzy1630/Downright/issues/43))
- **Deleting an accidental edit clears the save prompt.** Returning to the
  exact saved text by editing or undo clears the edited state without saving.
  Pending external-file conflicts are still protected.
- Blank document and split-pane rendering on macOS 26, split reopening and
  saved split-state restoration, and reading-position jumps during navigation
  and resizing.
- Find Next keeps moving through matches after the Find bar closes and refreshes
  its results when the text changes.
- Autosave waits for an idle period after the latest edit. Discard keeps implicit
  saves suppressed until a fresh edit, including after a cancelled quit.
- Exact-artifact installation reports staging failures and preserves the previous
  app if the replacement cannot complete.

### Maintenance

- Updated Sparkle to 2.10.0 with matching build and release-tool pins.

## Earlier main-channel notes

These notes were accumulated before 1.0.17 and are retained as historical context
without assigning them retrospective version numbers. Some implementation details
were subsequently replaced by the changes above.

### Added

- **Update Now.** A build published from a push to `main` now reaches a running
  copy in about a minute instead of on the next daily check, and the pill that
  offers it acts instead of opening a window. One press installs and relaunches,
  carrying its own progress in the titlebar; the update panel stays where it was
  for menu checks, errors, and no-update results. Resting on the button unfurls
  a glass panel of the release notes — the appcast already embeds them, so it
  costs no extra request — which you can move into, and which trims to whole
  lines rather than clipping a sentence in half. An update that lands while you
  are in the app gets one accent pass on arrival; one that was already waiting
  when the window opened does not pretend it just arrived.
- The appcast is watched while the app is open: a conditional request roughly
  every 90 seconds in front and every 15 minutes behind, stopped entirely with
  no network and in Low Power Mode while backgrounded, and governed by the same
  "check automatically" setting as Sparkle's own schedule. It is a trigger, not
  a trust path — it learns only that the feed moved and asks Sparkle to look, so
  every signature check and download stays exactly where it was.
- **Two-finger swipe between Document and Source.** Sideways across the
  document switches presentation, and the titlebar's mode rail travels with
  your fingers, reaching the far segment exactly where releasing would commit.
  Release short of that — or flick back the way you came — and it returns
  having changed nothing.

  On most documents the page you are leaving really does travel off while the
  one you are entering follows it in, both tracking your fingers one to one.
  That needs the incoming presentation rendered before a finger moves, which is
  affordable up to roughly twelve hundred lines: measured engagement is 6 ms at
  240 lines and 26 ms at 950, against a budget of three frames. Past that the
  page leans against your fingers instead and the switch happens on release —
  because a gesture that stalls at the moment it catches is worse than one that
  promised less. The choice is made per gesture from a per-line cost the app
  measures on your machine rather than a constant baked in on someone else's.

  Vertical scrolling is untouched: a gesture is only claimed once it is
  decidedly sideways, never from a mouse wheel, and never from a momentum tail.
  Abandoning a swipe costs nothing on either path.
- **Detents on the density rail.** Reading the section stack now taps once per
  mark the pointer takes up, hovering and scrubbing alike, so the rail can be
  counted through by hand instead of only by eye. The taps share one budget
  with the landing punch and are floored at 50 ms apart: a slow read ticks mark
  by mark, a fast sweep thins to a rhythm rather than buzzing, and a jump that
  lands on the mark you just crossed answers once rather than twice. Leaving
  the stack is silent — the rail sits against the window edge, so an exit is
  the one transition that happens without anyone meaning it. Reduce Motion,
  from the system or from a reader profile, silences the rail entirely: its
  springs were already parked under that setting, which left the landing tap
  answering a movement that no longer happens.
- **Share.** File ▸ Share (⌃⌘S) hands the document to the system share sheet —
  Mail, Messages, AirDrop, Notes — and File ▸ Share as PDF sends the same
  rendered page Print and Export PDF produce. Both send a *file*, so an AirDrop
  arrives as a `.md` or a `.pdf` the receiver can open rather than a nameless
  blob of pasted text. A saved, unmodified document shares its own file
  untouched; one with unsaved edits shares a throwaway copy of what is actually
  on screen, byte-faithful to the document's own encoding and line endings,
  because sharing the stale file on disk would be a silent lie and saving on the
  reader's behalf is not Share's decision to make. An Untitled window shares too,
  under a real filename.
- **Insert from iPhone or iPad.** Edit ▸ Insert picks up macOS's Take Photo and
  Scan Documents when a nearby device can serve them. The capture is written as
  a real image file next to the document — `notes-photo.png`, never overwriting
  an earlier one — and a single Markdown reference is inserted at the caret as
  one undoable edit. Nothing else in the document moves: a selection is inserted
  *around*, not replaced, because the shutter is on a phone and whatever was
  highlighted here is long out of sight by the time the photo lands. The name is
  chosen so the written path and the parsed destination are the same string, so
  the image renders with no trust prompt and arrives with no Asset Doctor
  warnings. A document that has never been saved has no folder to write beside,
  so macOS does not offer the capture there at all rather than accepting a photo
  it would then have to put somewhere unportable.
- **Drop files onto the document.** Dragging an image, a Markdown file, or
  anything else onto the page inserts a reference to it at the position under
  the pointer — not at the caret — with a drop caret showing exactly where it
  will land while you are still holding the drag. An image already inside the
  document's folder is referenced where it stands and never duplicated; one from
  outside is copied in beside the document so the reference stays relative,
  portable, and free of a trust prompt. A file that is not an image becomes a
  link, inline, and is never copied: a link is a reference, not an embed. Image
  data with no file behind it — dragged out of a browser or a preview window —
  is written next to the document first. Destinations are chosen so they need no
  percent-encoding, because Downright's renderer resolves a destination as a
  literal path and would go looking for the `%`; a name with a space uses
  CommonMark's `<…>` form instead. Every drop is one undoable edit, and a write
  that fails inserts nothing and takes its own half-written files back out.
- **Force click and Quick Look.** Force-clicking a path token or a link to a
  local file opens a Quick Look preview of it; force-clicking an ordinary word
  still gets macOS's Look Up popover, untouched. File ▸ Quick Look (⌘Y) does the
  same for whatever the caret is on, and an embedded image opens in Downright's
  own lightbox rather than a second image viewer. Space is deliberately *not*
  bound to it in the shortcut table: the document surface always has a caret in
  both of the modes you can reach, and a space that sometimes is not a space is
  worse than a chord you have to learn.

### Changed

- Reparsing a large document is about 13% faster. Every block was searching its
  own text for an angle bracket through Foundation's Unicode-aware comparison
  machinery, which cost 6% of a full parse on documents containing no HTML at
  all; the line scan the parser already performs now answers that question once
  for the whole document. On a 120 KB file the full convergence pipeline drops
  from roughly 31 ms to 27 ms.
- External-effect trust grants are now pinned to the exact URL you approved.
  An "always allow" given to one link or automation inside a folder no longer
  silently authorizes every future URL of that kind in the same folder — a
  different scheme or address asks again. Grants recorded before this change
  fail closed for external effects and are re-recorded with their URL the next
  time you approve them; purely local permissions (reading assets, opening
  paths) keep working untouched.
- The occlusion save now belongs to the autosave setting it always behaved
  like. With autosave off (the default), covering or miniaturizing a dirty
  window no longer writes the file — previously it did, which is exactly the
  unsolicited write the setting exists to prevent when an agent may be editing
  the same file.
- **Document↔Source switching is two to three times faster.** Switching to
  Source used to compute block metrics, heading fonts and list indents for every
  block in the document and then overwrite all of them microseconds later with
  "monospace, everything" — only the colours ever survived. Source mode now
  applies what survives and skips what does not, and the whole-document
  attribute passes were merged so the storage's runs are rewritten once rather
  than three times. On a 2,000-line file the switch went from 273 ms to around
  110 ms, and every route into Source is faster for it: the toolbar rail, ⌘⇧E,
  and the swipe alike.
- `SUScheduledCheckInterval` drops from 24 hours to 1 hour. It is now the
  fallback for an app that was asleep, offline, or in Low Power Mode while a
  build shipped, rather than the mechanism by which updates are noticed.

### Fixed

- **The `down` CLI and Spotlight indexing work on Intel Macs again.** The app
  itself was built universal, but the embedded command-line tool and the
  Spotlight metadata importer were compiled for the build machine's
  architecture alone, so on an Intel Mac both were unusable while the app
  around them ran fine. Both now match the host bundle, and a bundle whose
  nested binaries do not cover every architecture of the app that contains
  them no longer verifies.
- **A file with Windows line endings no longer reports a conflict that isn't
  there.** Reconciling a CRLF file against its version on disk compared one
  character too few, so a document that differed only by its final newline
  read as edited elsewhere and blocked the save behind a conflict bar.
- **Restructuring a heading inside a quote or list no longer eats the next
  line.** Demoting `> ## Deep` used to take the setext-normalization path,
  which consumed the *following* line as an underline — the quoted body
  vanished. Level changes now require a genuinely two-line setext shape, keep
  the container marker in front of the hashes, and Heading to Body Text stops
  stripping `> `/`- ` off nested headings. List continuation on Return keeps
  a nested item's own `*`/`+` bullet instead of falling back to `-`.
- **An external atomic save is not reported as a deletion.** A write observed
  inside the brief unlink→rename window could surface "the file is gone";
  a tentative removal now waits out one short re-probe and reports what the
  path became.
- **A corrupt version-timeline index is left alone.** Recording a new version
  used to overwrite an unreadable history index and let the next prune sweep
  every object it referenced; the store now refuses to touch an index it
  cannot decode.
- **Installers cannot destroy the app they replace.** An interruption during
  the swap used to delete the only copy of the installed app along with its
  staging directory; the previous installation is now restored or preserved
  on every exit path, and the local installer closes Downright refusal-first
  instead of killing it silently.
- `down check` prints conventional `file:line:` diagnostics with real line
  numbers instead of UTF-16 offsets.

- **Indenting and outdenting now renumber ordered lists**, as §6.4 always
  promised: outdenting a nested item into its parent list repairs duplicate
  and stale numbers in the same keystroke, inside the same undo group.

- **A discarded buffer can no longer reach disk.** Choosing Discard in the
  close or quit prompt used to leave the document dirty while queued autosave
  work and window-occlusion saves stayed armed: the write could land while the
  confirmation was still on screen or as the window tore down, committing the
  very edits you had just declined to keep. Every implicit save path now stops
  at the choice, and a closed document refuses writes outright.
- **Closed an export hole that could produce live `javascript:` links.**
  Browsers strip tabs and newlines out of URLs before parsing them, so a
  destination written as `java<TAB>script:` passed the CLI exporter's scheme
  block and came back to life inside the browser — the same trick also let a
  tabbed `http:` image through as a live remote request. Destinations are now
  normalized before analysis and emitted in that same normalized form.
- Fragment metadata (code-block copy ranges, image-load invalidation, table
  geometry) now follows edits made outside the text view's own typing funnel:
  document commands, undo/redo, and absorbed external rewrites shift the
  payload ranges along with the attribute runs they ride on. Copying a code
  block after typing above it no longer grabs the wrong span.
- The repository gate now fails when version consistency or theme contrast
  checks fail, instead of printing their reports and exiting green.
- Update probes on hosts that serve no `ETag` now send `If-Modified-Since`
  from the stored document date, so an unchanged feed answers `304` instead of
  being re-downloaded and hashed every cycle.
- Saves flush the replacement generation to stable storage before the atomic
  swap publishes it, so a crash or power loss right after a save cannot leave
  the document file truncated or empty.
- Agent hook commands single-quote the executable path, so no character in an
  unusual install location can open a shell expansion context inside the
  agent's settings. Hooks installed by earlier builds are recognized and
  migrated to the quoted form in place instead of being duplicated.
- The npm installer verifies the fetched install script against a pinned
  SHA-256 before running it, so a compromised installer endpoint cannot execute
  arbitrary code at user privileges.
- **Opening a path from a document can no longer execute it.** Links and path
  tokens that resolve to an application bundle, a Terminal-run script (`.app`,
  `.command`, `.tool`, …), or an extension-less executable are revealed in
  Finder instead of handed to LaunchServices — "open in your editor" never
  meant "run this". Ordinary documents (PDFs, images, `.sh` files) open as
  before.
- Own-write detection in the file watcher is now state-based rather than
  clock-based: suppression opens when the save starts and closes at the
  acknowledgement, however long the write takes. On a slow or network volume,
  saving no longer risks your own file bouncing back as a phantom "changed on
  disk" conflict; a watchdog fails open if an acknowledgement were ever lost.
  Directory watches (the sibling list) honor the same filter, so writing
  sidecars into the workspace folder no longer wakes pointless rescans.
- The safe-HTML cross-block pairing for README-style `<details>` elements now
  requires the partner tag to be written as a real HTML block. A mention of
  `<details>` inside a code span or a sentence can no longer license hiding a
  stray literal tag in another block; genuine split-element documents pair up
  exactly as before.

- Stopped idle history maintenance from rewriting every unchanged index, made
  long-session pruning half-hourly, and retained the newest history and reading
  state when a document path disappears.
- Bounded external-change undo history and moved path-existence rechecks to a
  background cache warm so long-lived, frequently rewritten documents cannot
  grow memory indefinitely or stall the main thread on filesystem checks.

- **Made saves fail closed around external file activity.** Downright now
  distinguishes unchanged, changed, missing, and unreadable disk state; an
  implicit save can no longer recreate a deleted file, swallow an atomic
  replacement, or overwrite a generation that arrived at the save boundary.
  Recovery offers explicit Save a Copy, Recreate File, Discard, and Cancel
  choices, and preserves byte-level encoding and line-ending fidelity.
- **Made Quick Look reads bounded under replacement races.** Preview and
  fallback paths now enforce their byte ceiling on the read itself even when
  a file grows or is atomically replaced after its metadata was inspected.
- **Kept large external rewrites off the typing path.** Revision-checked
  background parsing and incremental TextKit commits preserve selection and
  scroll anchors while bounded real-window frame gates cover 10k–50k-line
  documents, IME composition, split view, and concurrent scrolling.
- **Repaired browser-rich paste boundaries.** Explicit Paste as Markdown
  converts HTML, WebArchive, RTF, and RTFD into useful paragraph, list, table,
  code, and link structure without changing ordinary Paste's visible text.
- **Fixed a crash on ordinary prose.** Any document containing a one-character
  word before `:digits` — "John 3:16", "meet at 9:30", `` `a:1` `` — fatally
  trapped the path-token scanner during the per-keystroke reparse.
- **Fixed code-fence recovery.** A closing fence may now carry trailing spaces
  or tabs (legal CommonMark) instead of being swallowed into the code content,
  and a same-character run shorter than the opening fence inside an unclosed
  longer fence is content, not a phantom closer.
- **Fixed footnote recovery inside fenced example code.** The source scanner
  no longer ends a fence on an info string (` ```ruby ` inside ` ```` `), which
  used to leak footnote-looking lines out of code blocks.
- **Fixed section moves in mixed-ending files.** `moveSection` now recognizes
  terminators by width and preserves the separator's exact bytes; a CRLF blank
  separator used to be invisible to the walk, gluing the moved sections
  together. Table realigns and list looseness are width-aware for the same
  reason, and re-levelling a setext heading keeps its emphasis and code
  markers instead of the plain-text title.
- **Closed a stored-XSS hole in HTML export.** Wikilink targets now pass the
  same scheme allowlist as ordinary links: `[[javascript:alert(1)//]]` used to
  export as a live `javascript:` URL (the `.html` suffix sits behind a `//`
  comment, so it did not neutralize the payload).
- **Fixed `down export`.** Multi-line paragraphs and code blocks exported as
  one line of visible `\n` garbage; the writer now emits real newlines.
- **Fixed a main-thread freeze in the image lightbox.** Remote (and large
  local) images now decode off the main thread; a slow server no longer hangs
  the app inside the click handler.
- **Fixed watcher events after close.** A file-watcher event already in flight
  when its document closed scheduled one more external-write pass on the
  closed document; and an in-place link hop whose target vanished mid-flight
  now reopens the previous document instead of leaving a window that no longer
  tracks external writes.
- Hardened the release chain: the Apple API key and Developer ID certificate
  materialize under `mktemp`/`RUNNER_TEMP` instead of fixed `/tmp` paths, the
  Sparkle key ceremony no longer runs a binary discovered by globbing `/tmp`,
  the ephemeral signing keychain is deleted on every path, and CI/release
  install a checksum-pinned `xcodegen` (2.46.0) instead of a floating Homebrew
  head, shipping its SettingPresets alongside the binary so the generated
  project keeps `ONLY_ACTIVE_ARCH=YES` (a binary-only install dropped it and
  made the acceptance build fail on universal app extensions).
- **Fixed a workspace-sidebar crash on colliding filenames.** The link graph
  keyed files by a normalized path that folds `a\b.md` into `a/b.md` (and a
  hidden `.x.md` into `x.md`); `uniqueKeysWithValues` trapped on the first
  duplicate. Lookup is now collision-tolerant and prefers the already-normalized
  path deterministically.
- **Fixed "Allow for Folder" over-granting on a directory.** Consenting from a
  directory token stored the directory's *parent*, authorizing every sibling;
  a directory target now grants itself, and revoke targets the same folder.
- **Fixed trust grants silently revoking earlier ones.** A second grant for the
  same path replaced the first instead of extending it, so folder-read and
  editor-launch kept ping-ponging; grants now union their effects.
- **Fixed a hard-wrap reflow overrun on stale documents.** The
  continuation-indent walk indexed the buffer by an unclamped paragraph range
  and could read one character past the end after an external rewrite; it now
  clamps to the buffer length.
- **Fixed agent hook install/uninstall matching the command only.** A foreign
  `PostToolUse` entry that runs `down notify` under another matcher used to
  block a needed install and be deleted by an uninstall; both now match on
  matcher and command together.

### Added

- **Calm, explicit document trust states.** The toolbar stays silent during
  ordinary editing and saving, and communicates only exceptional states:
  Changed externally, File missing, Conflict, and Save failed.
- **Contents / Outline remains an advanced command.** It is available through
  View, the command palette, accessibility, and configurable keybindings
  without occupying the permanent toolbar, overflow menu, or Welcome guide.
- **Universal clipboard flavors.** Copy now publishes lossless private
  Markdown, plain text, RTF, and sanitized semantic HTML so native and browser
  targets retain headings, lists, emphasis, links, tables, and code structure.
- **Safe native rendering for common README HTML.** Presentational paragraphs,
  headings, emphasis, links, local images, line breaks, disclosures, and basic
  tables render in Document mode without executing HTML or changing source;
  unknown and risky markup stays visible and inert.
- **First-run setup panel.** Downright now installs itself. On first launch it
  offers to become the default Markdown app and to install the `down` command
  line tool, and — with no decision to make — registers its Quick Look
  extensions with Launch Services and `pluginkit` and resets Quick Look's
  caches so existing `.md` files pick up real Finder icons. Everything here
  previously lived only in `Scripts/install.sh`, which runs for people building
  from source and for nobody else: the shipping path of download the DMG, drag
  to Applications, double-click performed none of it.
- The panel detects an app still running from a DMG or Downloads — Gatekeeper
  runs those from a randomised read-only mount where no registration can stick
  — and offers to move it into Applications and relaunch.
- **Settings → General → System integration** repeats every setup step, names
  the app currently holding the Markdown association, and opens the Quick Look
  pane of System Settings for the one switch macOS will not let an app throw.
- **Help → Take the Tour**, so the tour outlives the start window's button.
- **Recent files say what they are about.** Each row carries a second line with
  the document's first heading, so `notes.md` reads as "Agent output" and a
  folder of identically-named agent output stops being a column of
  interchangeable rows. The folder is shown behind it, or alone when there is
  no heading; neither is repeated when the two would say the same thing.
- **⌘1–⌘6 open the corresponding recent file**, with the shortcut spelled out
  once in the list header and each row carrying its own ordinal.

### Changed

- The Welcome tour now derives every displayed shortcut from the configurable
  command table, shows an honest Unassigned state, and remains accurate after
  keybinding customization.
- Development app bundles now use an isolated bundle identifier by default,
  including their Quick Look extensions, so acceptance builds cannot displace
  the installed daily-driver registration.
- **Appearance now follows macOS reliably.** Theme selection no longer
  silently disables system following, the View menu exposes separate light
  and dark palettes, and Light/Dark transitions rebuild cached TextKit
  paragraphs so old foreground colours cannot survive over the new page.
- **Find bar and Tasks panel motion pass.** The find pill now opens above the
  document without moving the page, flows outward from the toolbar lens as one
  liquid-glass body before its readable controls resolve, and grows around the
  replace row as it expands. The match count crossfades
  and its tray glides open and closed, and the invalid-regex glyph pops in on
  a small spring instead of hard-appearing. In the Tasks panel, the empty
  state dissolves as a plan's first rows slide in, and the quick-add row
  crossfades its hint into the editing field instead of swapping them.
- The find bar's **previous/next and Replace buttons park themselves** while
  there is nothing to act on — an empty query or a settled "No matches" — and
  re-arm the moment the text changes, so a control that cannot do anything no
  longer offers a click that lands nowhere.
- Right-clicking a Tasks panel **"N completed" pile** offers Show/Collapse
  Completed and Copy Status Report — the same fold the row's click performs,
  plus the report every other section surface already had.
- The floating Tasks panel's empty state was **clipped at the bottom** — the
  card was sized to a fixed minimum taller than its content, and the centered
  "Add task" button rode past the rounded lower edge. The panel now measures
  the empty chrome's full height (state, gap, button, and the bottom margin)
  so the card fits the whole thing.
- The morph flight now lands on the surface's **actual resting frame** instead
  of a freshly re-derived one, which could be a few points off and left the
  travelling glass resting slightly beside the card it was becoming — the
  "oversized grey slab" that read as a second panel behind the glass.
- The start window's headline adapts: returning users get "Pick up where you
  left off" rather than "Open a Markdown file", which restated the button
  directly beneath it and kept instructing people who had long since learned.
- The six identical document glyphs in the recents list are gone. They said
  only "these are files", which the names already said; the slot now carries
  the ⌘-number that is the fastest way out of the window.
- The recents header shows the shortcut range instead of a file count that
  restated six visible rows.
- The start window is 600pt tall rather than 576 to fit the two-line rows, and
  the no-recents placeholder is now derived from the height a full list
  occupies instead of a fixed 150pt that was already 100pt short of it.
- The welcome window's two entry actions now share one readable control well;
  drag-and-drop feedback appears only while a supported file is over the
  window, and an update failure collapses to a quiet, discoverable warning
  instead of competing with the primary actions.
- Update failures now lead with a clear "your files are safe" message, fit the
  panel to the shorter failure state, and keep technical details behind an
  explicit disclosure.
- The rolling DMG now carries a Finder-aligned install window with a hand-drawn
  background and drag-to-Applications arrangement, while retaining a valid
  headless packaging path for CI.

- The start window's **Take the Tour** button now retires: immediately once the
  tour has been opened, and after three launches regardless. It was permanent,
  which is a standing admission that the app needs explaining and a wasted slot
  on the one screen where the user is trying to reach their work.
- Only `.md`, `.markdown`, `.mdown`, and `.mkd` are claimed as defaults.
  `.mdx`, `.qmd`, and `.rmd` belong to toolchains people have already chosen,
  and are left to them; the bundle still declares them so Downright appears
  under Open With.
- Finder thumbnails are drawn as **pages rather than squares**, from a fixed
  sRGB palette, with task progress shown as a bar. Below 72pt they draw ruled
  lines instead of text that would only be a smudge at that size.

### Fixed

- The circular Find control no longer leaks a rounded-square hover plate. The
  Tasks panel again uses a transparent native child compositor, so it refracts
  the document instead of reading as an opaque grey card, and its close target
  now consumes the click before the editor can receive it. Density-map previews
  inherit the exact resolved Light/Dark appearance of their document window.
- Opening Find and local document edits preserve the same pixel viewport after
  AppKit performs its delayed caret and focus scroll repairs.
- Removed the obsolete surrogate morph vessel and inspector-unfurl pipeline;
  the real floating glass surface now owns its animation and resize retargeting.

- Quick Look and the Markdown file association silently broke whenever the app
  was **moved or renamed** — Launch Services and `pluginkit` both record an
  absolute path. Downright records where it last registered and re-registers
  when that changes.
- Finder thumbnails only ever showed **one line of title and one line of body**
  regardless of how much page was left. A paragraph style set to
  `.byTruncatingTail` does not wrap; it lays the whole string on one line and
  clips it.
- Multi-line thumbnail text rendered in **reverse line order**, because
  `NSLayoutManager` lays out top-down and the glyphs were drawn into an
  unflipped context.

## [1.0.0] - 2026-08-07

The initial release of Downright: a local-first Markdown editor for macOS that
treats the file on disk as the single source of truth.

Nothing shipped before this, so the Changed, Removed, and Fixed entries below
record work against the pre-release development builds rather than against a
published version.

### Added

#### Application

- Live editing with **byte-for-byte file fidelity** (§3.1): read → parse →
  write round-trips a document exactly, including CRLF/CR line endings, BOM,
  UTF-16/32, and mixed endings; nothing is normalised that cannot be faithfully
  restored.
- Structural zoom, document outline, reader profiles, and a density rail.
- Inline rendering for math (LaTeX), mermaid diagrams, callouts, tables, task
  lists, wikilinks, and file/path tokens with resolution.
- Themes: built-in light/dark palettes plus VS Code / Shiki theme import, and a
  custom theme store.
- **No-mutation decoration engine**: keystroke → updated render at a budgeted
  p95 of 8 ms on a 5k-line document (§12), measured by `drbench`.
- Local AI assistance (optional, on-device) with sibling-document scanning,
  change tracking, and an external-edit conflict bar.
- Session restore with per-document state (mode, zoom, fold, scroll, sidebar),
  native tabs, jump history, command palette, keybindings, and vim keys.
- Quick Look preview and Finder thumbnails for Markdown documents.
- `down` CLI for rendering and editing from the terminal, plus the reusable
  `MarkdownCore` and `MarkdownRender` packages.
- Front matter editor, table editor, document health checks, tidy pass, smart
  paste, review sidecars, asset doctor, and diagnostics.
- Plain-text fallback: files are opened and rendered; nothing is ever
  evaluated (`.mdx`/`.qmd` executable chunks are rendered as text).
- Regression probes locking the mermaid text orientation against the library's
  known-good render path (`MermaidOrientationProbeTests`, `GeometryProbeTests`).

#### Distribution and release engineering

- **Sparkle 2.9.5 auto-update** with a fully custom UI: update pills in document
  titlebars and the start window, a nonmodal release-notes panel rendered through
  the app's own `MarkdownTextView`, and a fully unit-tested update state machine.
  Dev/ad-hoc bundles omit the Sparkle Info.plist block and ship with the updater
  disabled; only signed production bundles check for updates.
- **Signed + notarized release pipeline** (`.github/workflows/release.yml`):
  Developer ID signing of every nested executable individually (never
  `--deep`), notarization, stapling, Sparkle-signed appcast with delta updates,
  GitHub Release, and GitHub Pages deployment.
- **Manual release path, scripted**: `Scripts/sign-and-notarize.sh` signs,
  notarizes, and staples by hand; `Scripts/make-dmg.sh` packages a drag-install
  DMG. `Scripts/verify-bundle.sh` holds both pipelines to one layout contract.
- **One canonical version source**: `Config/version.env`, verified by
  `Scripts/sync-versions.sh` in `check.sh` and gated in the release workflow.
- **Privacy manifests** (`PrivacyInfo.xcprivacy`) for the app, Quick Look, and
  thumbnail bundles declaring the required-reason APIs in use (UserDefaults,
  file timestamps). No data is collected and nothing tracks.
- **Quick Look and Finder thumbnails now cover `.mdx` / `.mdc` / `.qmd` /
  `.rmd`** — the exported `com.ezzy.downright.markdown` UTI is declared
  in both extension bundles.
- **CI gates the §12 performance budget**: `ci.yml` runs `drbench` in release
  with budgets enforced (`RUN_DRBENCH=1`).

### Changed

- **The Tasks panel comes out of the ring that opens it.** The panel unfurls
  downward from the top edge — scaled from its own top, so it grows *away* from
  the toolbar control rather than out of its middle — and folds back up as the
  pane gives its width to the document, instead of blinking out of existence.
  The ring's press belongs to the circle now: the glyph has its own layer, so it
  compresses and springs back while the plate underneath holds still, and the
  release wave carries further on the same clock the panel unfurls on.
- **The titlebar proxy is a real document proxy.** It wears the file's own icon
  instead of a generic `doc.text` symbol, and dragging it hands the file to
  Finder, Mail, or anything else under the pointer.
- **The inspector header only carries a section switcher when there is
  something to switch to.** A lone panel gets a slim title-plus-close row
  instead of a one-segment tab strip; the Search/Tasks/History/Inspector
  segments appear once a second surface actually opens. Hovering the task
  panel's section bar no longer swaps the tally for the same sentence about a
  section — the meter holds still; a click still scrolls. The Tasks toolbar
  ring presses with its own shape now: the glyph dips, springs back with an
  overshoot, and emits one quiet accent ping as the panel's content rises in.
  (Superseded above: the press now lives on the glyph's own layer.)
  The density rail's marks sit closer together (7–11pt pitch, from 8–13) with
  the stack ceiling raised to match, so a tall window keeps the same cluster
  share.

- **The Tasks panel is rebuilt around the plan, not the checkboxes.** The old
  header (percent figure, count caption, progress bar, All/Open filter) is
  replaced by a section-map progress bar — one segment per heading, sized by
  task count, filled by completion, clickable to jump to a section — with the
  tally riding at the bar's trailing end. The list answers "what's next" by
  ordering, not by a duplicate hero card: it is **open-first**, so the next
  task is simply the first row, and finished work collapses into a per-section
  "N completed" pile instead of a wall of struck-through rows. Completion
  itself is a moment — haptic, drawn check, strike sweep, then the row slides
  into the pile — followed by an **Undo pill**, because a tick that writes the
  file immediately deserves an equally immediate way back. The panel is
  two-way: **quick-add** rows (or ⌘N) insert `- [ ] …` into the right section
  of the source, and **drag reorder** moves a task among its siblings with its
  nested children riding along, both as plain undoable source edits
  (`Restructure.insertTask` / `moveTask`). Section headers carry their
  remaining count and fold; rows get a context menu (Jump to Source, Mark
  Complete, Copy Task, **Copy Status Report** as ready-to-paste Markdown); and
  Space / Return / ←→ work the whole list from the keyboard.

### Removed

- **The Contents / Outline navigator, and the leading sidebar it pinned into.**
  The density rail already expands into the document's outline on hover, and the
  command palette already opens headings and files through its Quick Open
  providers — a third list of the same two things, reachable from a toolbar
  button, two View items and a Navigate item that all ran the same code, was the
  document's structure told three times. `⌘⇧K` is the one way in. The window is
  now document-plus-inspector, and `NavigationPanelView`, `OutlinePanelView`,
  `SiblingSidebarView`, the `.outlinePanel` / `.toggleSidebar` /
  `.outlineQuickOpen` commands and the "Keep the sibling sidebar open"
  preference are gone with it.

### Fixed

- **Closing the find bar crashed the app.** The exit animation removed the pill
  from its superview and *then* called `removeArrangedSubview(_:)`. The first
  call already un-arranges the view, so the second raised out of
  `-[NSStackView _removeView:animated:removeFromViewHierarchy:]` and aborted the
  process — every single time ⌘F's bar was dismissed with motion enabled.
  Retirement is now ordered and idempotent, so a repeated Escape during the
  0.16 s fade is harmless too (regression-pinned).
- **The page teleported out from under the caret while typing.** Any parse
  commit that was not a local edit — a debounced second parse, an external
  change, a theme or measure change — restored the reading position by
  scrolling a source offset to `.top`, which parks that line at the container
  inset no matter where the reader actually had it. Every commit therefore shoved
  the page by the leftover fraction of a line plus the inset, and a queued
  scroll-repair could apply an anchor from several edits earlier. Viewport
  restores now keep the pixel gap between the viewport's top edge and the anchor
  line, a scroll repair can never resurrect a stale anchor, and a frame shrink
  pins the anchor across the clamp (regression-pinned).
- **The caret could land in the empty air above a fenced block.** The fence
  lines are kept in the storage on purpose, but in Document mode their glyphs
  are suppressed — so a click in the block's top padding resolved to a character
  part-way along an invisible ```` ```swift ````, leaving the caret blinking over
  nothing and the next keystroke editing a fence the reader could not see. A
  plain click on either chrome row now aims at the code.
- **The window never remembered its size.** `setFrameAutosaveName` restores the
  saved frame the moment it is assigned, and the default content size ran
  unconditionally straight afterwards and threw it away — including for a window
  left in full screen.
- **A window could come back blank from the Dock or from full screen.** TextKit 2
  lays out against a viewport it is told about, and those transitions change the
  bounds without a scroll gesture. The document surface is now re-primed on
  de-miniaturise, on both full-screen transitions, and on a backing-property
  change.
- **Opening the Tasks panel shrank the whole window.** The fit-to-content
  "card" the panel floated in was sized by a required Auto Layout height
  chain, and AppKit's constraint-driven window sizing
  (`_changeWindowFrameFromConstraintsIfNecessary`) resized the window frame to
  the card's height — the window collapsed to ~490pt and never grew back. The
  inspector is now a docked full-height column like every other panel, and the
  fit-to-content machinery is gone with the card.
- The status bar rendered its format strings literally (`\(prefix)Ln
  \(line), Col \(column)`) — two escaped interpolations left over from a
  refactor now show real values again.
- The History inspector's timestamp caption ran under the Restore button at
  the inspector's minimum width; it now truncates inside the timeline's track.
- **Math rendered only on the machine that built the app.** SwiftMath reached
  its fonts through SwiftPM's generated `Bundle.module`, whose two candidates
  are the bundle *root* (where codesign forbids resources) and an absolute path
  inside the build directory — so a shipped bundle found neither and the
  accessor called `fatalError`, taking the whole Quick Look preview down with
  the first formula. SwiftMath 1.7.3 is now vendored at `Vendor/SwiftMath` with
  a three-line patch that resolves the fonts from the layouts we actually ship
  (`Vendor/SwiftMath/PATCHES.md`). `MathFontBundle` still guards every call as
  defence in depth, and `Scripts/verify-bundle.sh` now asserts the fonts in the
  host app as well as in each `.appex`.
- An implicit save could silently clobber a newer on-disk version after an
  external edit (occlusion autosave, quit, checkbox toggle): saves are now
  refused until the user resolves the conflict, and only an explicit
  "keep mine" decision writes over the file.
- FSEvents retransmissions of the same external write were reported repeatedly
  while an external write racing a save could be swallowed; both cases are now
  handled by the suppression window logic in `FileWatcher`.
- **Clicking the Tasks toolbar button crashed the app.** `TaskWorklist` trusted
  each task's `headingIndex` as a live subscript into `headings`, but the panel
  rebuilds on every keystroke and can pair a task array captured one parse
  earlier than the headings it arrives with — the out-of-range subscript was an
  `Index out of range` trap. An out-of-range heading now degrades to the
  "Document" section instead of taking the app down (regression-pinned).
- **An hourglass sliver haunted the task panel's section-map bar.** A segment
  with nothing done gives its fill layer a zero-width frame, and Core
  Animation still rasterises a capsule corner radius on an empty layer — the
  two semicircles met as a tiny bowtie of accent colour in the gap between
  segments. Empty fills are now hidden outright in both bar implementations.
- **Clicking a link, footnote, task, or heading teleported the camera.** Every
  in-document jump scrolled with `position: .center`, which recentres the page
  even when the target is already on screen — yanking whatever you were reading
  out from under the pointer. Navigation now uses `.visible`: a target already
  in view doesn't move the page at all, and an off-screen target gets the
  minimal scroll that brings it in. Back/Forward keep `.center` because they
  restore a *recorded* reading position.
- **Stray shading blocks beside and below code blocks.** TextKit 2 composites
  each layout fragment as an independent, lazily-rendered surface, and the code
  block's closing fence claimed a tinted surface taller than its own band (to
  make room for its copy control) — a fill that reached past the block's edge
  and wasn't always painted over when the neighbouring fragment didn't redraw in
  the same pass. The band now paints exactly its own frame: header and footer
  round only their *outer* corners, the edges they share with code lines are
  square and butt flush, and the footer's copy control collapses to fit its thin
  band instead of forcing the fill to overhang (geometry regression-pinned).
