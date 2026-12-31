# Named sessions: YAML file format and storage

This document specifies the on-disk format for saved named sessions. It is a
separate file from the automatic `session.json` snapshot described in
[GLOSSARY.md](GLOSSARY.md) and [ARCHITECTURE.md](ARCHITECTURE.md). A named
session captures the current **workspaces** (windows), their **documents** and
window arrangement so they can be restored later. It never replaces or edits
the automatic `session.json` autosave.

Terminology follows [GLOSSARY.md](GLOSSARY.md): **Session**, **Workspace**,
**Window**, **Window Tab Group**, **Document**, **Active Document**.

## Storage location and naming

- Default directory: `~/Library/Application Support/Downright/Sessions/`
  (`AppPaths.sessionsDirectory`). The directory is prepared with the app's
  support folders (and created lazily before a CLI save), and is listed in
  `AppPaths.Purpose` so a preparation failure names the feature.
- File extension: `.yaml` (lowercase). Encoding is UTF-8 without BOM, LF line
  endings.
- File name: a human-readable name chosen by the reader plus `.yaml`; default
  suggestion is `Session.yaml` or `<date>-session.yaml`. Names may contain
  spaces; path separators are supplied by the save panel, not by the format.
- The **Save Session…** command opens a native save panel rooted at the
  Sessions directory; **Load Session…** and **Merge Session…** open a native
  file panel there. The reader may choose another `.yaml` path; arbitrary paths
  are allowed but Downright never scans outside the directory it was given.
- `name` in the file is the session's display name (the save panel's file stem
  by default; it may differ from the file path if the file was renamed by
  hand). Loading uses the YAML `name`, not the filename.
- Files are written atomically (temporary file + rename), so a cancelled or
  failed write never leaves a partial named session.

## Versioning and compatibility

- The format is identified solely by the top-level `version` integer. This
  specification defines **version 1**; `version: 1` is required.
- Missing or non-integer `version`, or any other version number, is rejected
  with a readable error naming the file and the unsupported version.
- **Unknown fields are ignored** at every mapping level (top level, workspace,
  document) for forward compatibility. A future version that changes the
  meaning of a field must increment `version`.
- Duplicate keys at the same mapping level, malformed indentation, tabs in
  indentation, and wrong scalar types for known fields are errors, not partial
  loads. A rejected file must leave the current live session untouched.
- The parser supports a deliberate YAML 1.2 subset sufficient for this schema:
  block mappings, block sequences, quoted/plain scalars, booleans, integers,
  `null`/`~`, and `#` comments. Anchors, aliases, tags, flow mappings,
  multi-document streams (`---`), and block scalars are not part of version 1
  and are rejected when they would affect a known field. Emitters always write
  double-quoted strings, lowercase booleans, and `[]` for empty sequences.

## Schema (version 1)

Top-level mapping:

| Key | Type | Required | Default | Meaning |
| --- | --- | --- | --- | --- |
| `version` | integer | yes | — | Format version; must be `1`. |
| `name` | string | yes | — | Display name of the saved session; non-empty after trimming. |
| `savedAt` | string (ISO 8601 date-time) | yes | — | UTC timestamp when the session was written, e.g. `2026-12-19T12:34:56Z`. |
| `workspaces` | sequence of workspace mappings | yes | — | Workspaces in front-to-back order; at least one entry. |

Workspace mapping:

| Key | Type | Required | Default | Meaning |
| --- | --- | --- | --- | --- |
| `frame` | string | yes | — | Window frame as a Cocoa rect string, e.g. `"{{100, 100}, {900, 620}}"`. |
| `fullScreen` | boolean | no | `false` | Whether the workspace window was in full-screen mode. |
| `activeIndex` | integer (>= 0) or `null` | no | `null` | Zero-based index into `documents` of the **Active Document**; omitted/`null` or out-of-range falls back to the first existing document (or none for an empty workspace). |
| `tabGroup` | integer (>= 0) or `null` | no | `null` | Non-negative **Window Tab Group** number. Workspaces sharing a value are joined into one native tab group on load when at least two members are present; `null`/omitted means a standalone window. |
| `documents` | sequence of document mappings | yes | — | Ordered documents in the workspace; may be `[]` for an empty workspace. |

Document mapping:

| Key | Type | Required | Default | Meaning |
| --- | --- | --- | --- | --- |
| `path` | string | yes | — | Absolute POSIX path to the Markdown file. Must start with `/`; relative paths are rejected as malformed. The string is stored verbatim (JSON-style escapes may be used for unusual characters). |
| `mode` | string enum | no | `live` | One of `live`, `source`, or legacy `read`. `read` is accepted and normalized to `live` when opened (the app only presents Document/Source). An unknown mode is a malformed file error. |

The automatic reading state (scroll anchor, selection, folds, split state,
zoom is transient) stays in `DocumentStateStore`, keyed by document path; the
named session does **not** duplicate it.

## Example file

```yaml
version: 1
name: "Agent review"
savedAt: "2026-12-19T12:34:56Z"
workspaces:
  - frame: "{{100, 100}, {900, 620}}"
    fullScreen: false
    activeIndex: 1
    tabGroup: 1
    documents:
      - path: "/Users/tobiashochgurtel/work/project-a/README.md"
        mode: "live"
      - path: "/Users/tobiashochgurtel/work/project-a/docs/plan.md"
        mode: "live"
  - frame: "{{220, 140}, {1020, 728}}"
    fullScreen: false
    activeIndex: 0
    tabGroup: 1
    documents:
      - path: "/Users/tobiashochgurtel/work/project-b/notes.md"
        mode: "source"
  - frame: "{{300, 180}, {900, 620}}"
    fullScreen: false
    activeIndex: null
    documents: []
```

## Save and Load behaviour

### Save Session…

1. Captures every live workspace that is not closing, in workspace order: its
   window frame, full-screen bit, document list (paths and modes), active
   document index, and native tab-group membership. Empty workspaces are
   included. This is the same snapshot shape as the automatic session, but
   written to the named YAML file.
2. Requires at least one live workspace; with none the command reports that
   there is nothing to save and does not create a file.
3. Writes version 1 YAML atomically. Saving a named session does not replace or
   delete `session.json`, and the automatic session save continues in parallel.

### Load Session…

1. Loads and validates the chosen YAML file completely before touching the
   current live session. Malformed YAML, wrong version, missing required
   fields, relative document paths, or empty `workspaces` show a readable error
   and leave the current session unchanged.
2. **Replaces the live session inside the running app.** It does not start a
   new app instance and does not merge loaded workspaces with existing ones.
   Before closing current windows, the same unsaved-changes prompt used for
   quitting/closing runs per dirty document; Cancel aborts the whole load and
   keeps the current session and windows untouched.
3. Creates the loaded workspaces in file order, opening each existing document
   lazily as a restored document (the same lazy restore path as `session.json`):
   only the active document of each workspace is materialized until shown.
   Document order, active index (clamped to the existing documents), modes and
   window tab groups are preserved; empty workspaces reopen empty.
4. **Missing document files** are reported once after loading with a warning in
   the same pattern as automatic session restore: name up to six missing files
   and count the remainder; existing files still open. A workspace whose
   documents are all missing still opens as an empty workspace.
5. **Frames and Spaces:** each saved frame is passed through
   `AppDelegate.reachableFrame`; an unreachable or invalid frame is centred on
   the main screen's visible area with the saved size clamped to the visible
   frame. A missing/short frame falls back to the default `1020 × 780` window.
   Full-screen windows toggle full screen after the window is shown.
6. After a successful load, the automatic `session.json` may be updated by the
   normal debounced session save to reflect the newly loaded live workspaces;
   the named YAML file itself is read-only to Load.

### Merge Session…

1. Loads and validates the chosen YAML file completely before touching the
   current live session. Malformed YAML, wrong version, missing required
   fields, relative document paths, or empty `workspaces` show a readable error
   and leave the current session unchanged.
2. **Adds the documents from every workspace in the file to the current live
   workspace** in file/document order. Existing documents are kept, the active
   document stays active, and no window is closed; no unsaved-change prompt is
   needed because nothing is replaced or discarded.
3. Documents already open anywhere in the app are skipped (matched by file
   identity, not only spelling). New documents are registered lazily with their
   saved mode, exactly like a restore, and duplicates within the named file are
   skipped.
4. If there is no live workspace, one is created using the first named
   workspace's frame and the merged documents are shown in it.
5. Missing files are reported once with a warning listing the missing names;
   the remaining documents are still merged. The named YAML file is never
   modified. The automatic `session.json` snapshot is updated after a merge
   that adds documents.

## CLI contract (`down`)

`down` uses the same `downright-cli:` owner-only handoff mechanism as `open`,
so no path or command travels in a URL:

- `down session save [--name NAME] [-o PATH]` asks the running Downright (or
  launches it) to save its current workspaces as a named session. `--name`
  defaults to the destination file stem; `-o`/`--output` defaults to
  `Sessions/<slugged name>.yaml`. The command reports the destination path.
- `down session load PATH` asks Downright to load the named session file using
  the Load behaviour above; missing/unreadable/malformed files exit non-zero
  with a readable error before replacing the current session.
- `down session merge PATH` asks Downright to merge the named session file using
  the Merge behaviour above; missing/unreadable/malformed files exit non-zero
  with a readable error before touching the current session.

All CLI forms are local-only and never modify Markdown source files.

## Acceptance checks for implementation

- Serializer + parser round-trip preserves workspace order, frames, full-screen,
  active index, tab groups, document order, paths and modes.
- Hand-written example parses; unknown fields are ignored; malformed/unsupported
  files fail with line-oriented readable errors and do not mutate live state.
- Save/Load/Merge commands are in the File menu and `Command` table, have
  accessible titles and localization entries, and round-trip
  windows/documents/tab groups.
- Load handles missing paths with one warning, clamps frames/full-screen as
  above, preserves unsaved-change cancellation, and never edits named files or
  `session.json` other than the normal automatic snapshot.
- Merge adds only missing documents to the active workspace, preserves the
  active document and existing entries, skips duplicates by file identity,
  creates a workspace when none exists, reports missing paths once, and leaves
  state untouched for malformed files.
- `down session save`, `down session load`, and `down session merge` follow the
  CLI contract and have parser tests.
