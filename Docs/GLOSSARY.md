# Downright Glossary: Windowing and Sessions

This glossary defines the terms Downright uses for windows, open documents, and
saved sessions. Each definition describes what the code in this checkout does,
names the owning Swift type or file, and cites line numbers for the current
source. Where a word means more than one thing in the codebase, the distinctions
are stated explicitly.

## App instance

The single running Downright process and its `NSApplicationDelegate` object,
`AppDelegate`. An app instance owns the ordered `workspaces` registry, the
`offscreenDocuments` test-only list, the application menu, and the session
autosave lifecycle. `NSApp.delegate as? AppDelegate` is the production lookup
used by `OpenDocumentsModel` for the front workspace's documents.

- Owner: `Sources/DownrightApp/App/AppDelegate.swift:75-81`
  (`AppDelegate`, `workspaces`, `offscreenDocuments`), `:108-110`
  (`documentControllers`), `:120-131` (`activeWorkspace`).
- Startup: `Sources/DownrightApp/App/AppDelegate.swift:173-186` runs launch
  setup, and `:284` optionally calls `restoreSession()` before showing the start
  window.
- `AppDelegate` is created by AppKit for the app process; tests can instantiate
  an isolated `AppDelegate` and register fixtures with `adopt`.

## Session

In current code, **session** normally means the automatic restore state written
to `session.json`: the list of open workspaces (their window frames, full-screen
state, active document, ordered document paths and modes, and window-tab-group
membership), saved on termination and debounced after workspace changes. It is
loaded at launch when `Preferences.shared.values.restoreSession` is enabled.

- Owner: session records are `SessionWorkspace` and `SessionDocument` in
  `Sources/DownrightApp/App/SessionSnapshot.swift:3-22`; the file path is
  `AppPaths.sessionFile` in `Sources/DownrightApp/Support/AppPaths.swift:41-43`.
- Written by `AppDelegate.saveSession()` (`Sources/DownrightApp/App/AppDelegate.swift:763-804`);
  triggered from `applicationWillTerminate` (`:331-347`), the SIGTERM handler
  (`:743-760`), and the debounced `scheduleSessionSave()` (`:816-824`).
- Restored by `restoreSession()` / `restore(_:)`
  (`Sources/DownrightApp/App/AppDelegate.swift:827-912`).

**Session is overloaded.** Do not confuse the autosaved session with:

1. **Per-document state** — `DocumentState` persisted by `DocumentStateStore`
   under `Application Support/Downright/state/<document-key>.json`
   (`Sources/DownrightApp/AI/DocumentStateStore.swift:22-105,118-169`). This
   stores a document's reading position, folds, selection, marks, and related
   state, not the window/document list.
2. **Folder workspace scan/search session** — `WorkspaceSearchSession`
   (`Sources/DownrightApp/Workspace/WorkspaceSearch.swift:189`) and the async
   `WorkspaceIndex` snapshot (`Sources/DownrightApp/Workspace/WorkspaceIndex.swift:145-165`),
   which belong to the optional folder workspace sidebar, not window restore.
3. **Named sessions** — save/load of a user-named YAML session is not
   implemented in this checkout yet; it is tracked as future work (see
   `project-todos.yaml` entries `named-session-yaml-format` and
   `save-load-named-session`). The current `session.json` is an implicit,
   single autosaved session.

## Workspace

A `DocumentWorkspace` object owns one window (`DocumentWindow`), the ordered
list of documents shown in that window, and which document is active. It is the
unit that survives document switches: activating another document installs
that document's content view and toolbar into the same window without moving,
resizing, or exiting full screen. A workspace can be empty (New Window) or hold
many documents.

- Owner: `Sources/DownrightApp/App/DocumentWorkspace.swift:16-40`
  (`DocumentWorkspace`, `documents`, `active`, `hasEverHeldDocument`,
  `ordinal`).
- Window ownership and creation: `DocumentWorkspace.init(frame:)` creates one
  `DocumentWindow` (`Sources/DownrightApp/App/DocumentWorkspace.swift:42-65`),
  using `NSWindow.tabbingMode = .preferred` (`:56`) so whole workspaces can be
  joined into native window tabs.
- Document membership: `add(_:activate:)` (`:85-93`), `activate(_:)`
  (`:96-129`), `closeDocument(_:)` (`:172-208`), `move(_:by:)` / `move(_:to:)`
  (`:213-236`), `closeWorkspace()` (`:262-272`), and teardown in
  `windowWillClose(_:)` (`:298-306`).
- App registration: `AppDelegate.workspaces` and `makeWorkspace`/`newWorkspace`/
  `adopt(_ workspace:)` (`Sources/DownrightApp/App/AppDelegate.swift:77,520-573`).

**Active/front workspace**: `AppDelegate.activeWorkspace`
(`Sources/DownrightApp/App/AppDelegate.swift:120-131`) resolves the workspace
whose window (or child floating panel) is key, else the last visible workspace,
else the last workspace. It is what the open-documents model reads for the tab
surfaces (`Sources/DownrightApp/App/OpenDocumentsModel.swift:23-27`).

**Folder workspace (different feature):** the optional folder scanner, link
graph, sidebar, and search opened by `DocumentWindowController.toggleWorkspaceSidebar()`
(`Sources/DownrightApp/App/DocumentWindowController+Workspace.swift:14-45`) are
not a `DocumentWorkspace`. They scan a document's folder and are attached to one
document controller with associated objects. The class name `WorkspaceIndex`
belongs to that folder feature, not to the window workspace
(`Sources/DownrightApp/Workspace/WorkspaceIndex.swift:145-165`).

## Window

A `DocumentWindow` (`NSWindow` subclass) is the single native window owned by a
`DocumentWorkspace`. The window's content view is swapped between that
workspace's documents; the window itself is not per-document. `DocumentWindow`
adds routing for dismissing a floating panel when the document beneath it is
clicked (`Sources/DownrightApp/App/DocumentWindow.swift:7-96`).

- Created by `DocumentWorkspace.init(frame:)`
  (`Sources/DownrightApp/App/DocumentWorkspace.swift:42-65`).
- A window is one workspace; `DocumentWorkspace.window` is the workspace's
  `NSWindow` (`Sources/DownrightApp/App/DocumentWorkspace.swift:17`), and the
  workspace acts as its `NSWindowDelegate` (`:308-328`).

**Stale terminology to watch for:** `DocumentWindowController` is named
"window controller" and its file comment still says "One window over one
document" (`Sources/DownrightApp/App/DocumentWindowController.swift:34-41`),
but since the workspace refactor it is the per-document controller that
supplies content to a workspace window. Its standalone `init()` path
(`:396-431`) is used by tests/previews and creates its own window for those
fixtures; the app's normal path is `init(workspace:)` (`:375-392`).

## Document

A document is a `DocumentWindowController` object plus its `MarkdownDocument`
(the source buffer, parser, watcher, undo manager, and per-document
`DocumentState`). Documents are held in a workspace's `documents` array and
rendered into that workspace's shared window; a document never owns a separate
window in the app.

- Owner: `Sources/DownrightApp/App/DocumentWindowController.swift:41-57`
  (`DocumentWindowController`, `markdownDocument`, weak `workspace`,
  `hostedContentViewController`, `documentToolbar`, `pendingOpen`, `mode`).
- Construction: `init(workspace:)` (`:375-384`) builds the document chrome;
  `init(workspace:url:mode:)` (`:386-392`) stores a `pendingOpen` tuple instead
  of building views, and `materializeIfNeeded()` (`:438-446`) builds and opens
  it on first activation.
- Opening and closing: `open(_:mode:)` (`:513-595`) parses the file and
  refreshes the tab model; `documentWillClose()` (`:3297-3324`) persists and
  closes it. `DocumentWindowController+Workspace.swift` carries the unrelated
  folder-workspace sidebar extension.

A document may be **pending/lazy** (`pendingOpen != nil`, no TextKit views
built) after session restore, or **materialized** (views and chrome built after
`materializeIfNeeded()`). The workspace's `activate(_:)` calls
`materializeIfNeeded()` before installing the document's view and toolbar
(`Sources/DownrightApp/App/DocumentWorkspace.swift:96-122`).

**Document tabs (UI surfaces)** are not `NSWindow` tabs. The vertical sidebar
(`VerticalTabsSidebarView`, `Sources/DownrightApp/App/VerticalTabsSidebarView.swift:7`)
and horizontal chip strip (`HorizontalTabsBarView`,
`Sources/DownrightApp/App/HorizontalTabsBarView.swift:11`) list the front
workspace's documents through `OpenDocumentsModel`
(`Sources/DownrightApp/App/OpenDocumentsModel.swift:3-49`). Their rows/chips are
keyed by `ObjectIdentifier` of the document controller. Selecting a document
routes through `DocumentActivationService`
(`Sources/DownrightApp/App/DocumentActivationService.swift:10-55,61-84`) to
`DocumentWorkspace.activate`.

## Active Document

The one document currently installed in a workspace's window, held in
`DocumentWorkspace.active`. Activating a different document sets `active`,
swaps the window's content view and toolbar, calls `didBecomeActiveDocument()` on
the new document and `didResignActiveDocument()` on the previous one, and
refreshes `OpenDocumentsModel`.

- Owner: `Sources/DownrightApp/App/DocumentWorkspace.swift:18-19` and
  `:96-129` (`activate` installs the hosted view controller's *view* and the
  `documentToolbar`; `isActiveDocument` in
  `Sources/DownrightApp/App/DocumentWindowController.swift:448-449`).
- Selection through the shared model: `OpenDocumentsModel.refresh()` marks
  `Item.isActive` from `controller.isActiveDocument`
  (`Sources/DownrightApp/App/OpenDocumentsModel.swift:34-49`); activation by
  sidebar/horizontal chip/keyboard is in
  `Sources/DownrightApp/App/DocumentActivationService.swift:26-55,57-84`.
- Persisted in the session as `SessionWorkspace.activeIndex`
  (`Sources/DownrightApp/App/SessionSnapshot.swift:10`), derived from
  `workspace.active?.documentURL?.path` when saving
  (`Sources/DownrightApp/App/AppDelegate.swift:776-792`) and restored by
  activating the saved index or the first document
  (`:859-895`).

## Window Tab Group

A native macOS **window tab group** is AppKit's `NSWindow.tabGroup` over whole
workspace windows. A workspace window sets `tabbingMode = .preferred` so two
workspaces (two `DocumentWorkspace` windows) can be merged by macOS into one
window tab group. Documents inside a workspace are never added to a window tab
group and never each get an `NSWindow`; the app's own tabs are the sidebar rows
and horizontal chips.

- Owner: `DocumentWorkspace` configures the window for native tabbing at
  `Sources/DownrightApp/App/DocumentWorkspace.swift:53-59`; the class comment
  (`:13-15`) states documents never reach the window as tabs.
- Session persistence: `SessionWorkspace.tabGroup: Int?`
  (`Sources/DownrightApp/App/SessionSnapshot.swift:12-14`) records group
  membership. `saveSession()` assigns one number per non-trivial
  `window.tabbedWindows` group (`Sources/DownrightApp/App/AppDelegate.swift:765-775`
  and `:786-792`); `restore(_:)` rejoins matching workspaces with
  `window.addTabbedWindow(_:ordered:.above)` (`:896-907`). Older sessions without
  `tabGroup` reopen as separate windows.

## Document State

The per-document persisted reading/editing state, separate from the window and
session snapshot. `DocumentState` stores the content hash bookkeeping
(`lastSeenHash`, `reviewBaselineHash`), persisted review marks, a semantic
`ScrollAnchor` (heading slug, heading index, fraction through section), zoom,
folded headings, expanded/collapsed code blocks, last-opened date, sidebar
visibility, selection location/length, and split-view flag. `mode` and
`zoomLevel` are decoded leniently for old files but normalized to `.live` and
`.everything` on load; the live presentation mode is transient.

- Owner: `DocumentState` and `ScrollAnchor` in
  `Sources/DownrightApp/AI/DocumentStateStore.swift:11-105`; store and cache in
  `DocumentStateStore` (`:118-169`). Files live under
  `AppPaths.stateDirectory` (`Sources/DownrightApp/Support/AppPaths.swift:24-27`),
  one `<document-key>.json` per document (`:146-167`).
- Live attachment: `MarkdownDocument.state`
  (`Sources/DownrightApp/AI/MarkdownDocument.swift:211-212`); persisted in
  `MarkdownDocument.persistState()` (`:821-836`) called from `close()` (`:800-818`).
  The controller also writes selection/split state on close
  (`Sources/DownrightApp/App/DocumentWindowController.swift:3297-3324`) and
  normalizes stale selection (`:597-611`).
- Anchor conversion between a document offset and a stored `ScrollAnchor` is in
  `ScrollAnchoring`: `anchor(for:in:)` and
  `offset(for:in:)` (`Sources/DownrightApp/AI/DocumentStateStore.swift:253-309`).
  (The heading anchors are semantic: inserting text above a saved position does
  not simply move the reader by the same byte offset.)

**Snapshot (disambiguation):** "snapshot" has two unrelated meanings in this
repo. `SessionSnapshot.swift` holds the session file's workspace/document
records (described above), while `SnapshotStore` is the content-addressed
time-travel store for file contents under `history/objects` and
`history/index` (`Sources/DownrightApp/AI/SnapshotStore.swift:1-45`). The latter
is file-version snapshot data, not window/session restore.

## Session Snapshot / Restore

**Session snapshot**: the JSON array of `SessionWorkspace` values written to
`Application Support/Downright/session.json`. Each record contains the window
frame as a string, optional full-screen flag, optional active document index,
the ordered `SessionDocument` list (path and mode), and optional `tabGroup`
number. It deliberately does not store rendered text, scroll positions, or
window tab UI state; per-document reading state stays in `DocumentStateStore`.

**Session restore**: `AppDelegate.restoreSession()` reads `session.json` and
rebuilds each `DocumentWorkspace` window and its documents at launch. It is
designed to be lazy and bounded: restored `DocumentWindowController`s are created
with `init(workspace:url:mode:)` and a `pendingOpen` tuple, not a built view
hierarchy; only the selected (or first) document is activated and materialized.
Missing files are skipped and reported once rather than failing the whole
session, and a very large session is logged with `large=true` past
`largeSessionDocumentCount` (50 documents).

- Records/migration: `Sources/DownrightApp/App/SessionSnapshot.swift:3-53`
  (`SessionWorkspace`, `SessionDocument`, `LegacySessionWindow` and
  `migrated(from:)`).
- Save/restore logic: `Sources/DownrightApp/App/AppDelegate.swift:763-804`
  (`saveSession`), `:816-824` (`scheduleSessionSave`), `:827-912`
  (`restoreSession`, `restore(_:)`, tab-group rejoin). Launch restore call:
  `:284`.
- Lazy materialization: `pendingOpen` and `materializeIfNeeded()` in
  `Sources/DownrightApp/App/DocumentWindowController.swift:51-54,386-392,438-446`;
  `DocumentWorkspace.activate` materializes before installing the view
  (`Sources/DownrightApp/App/DocumentWorkspace.swift:96-105`).
- Per-document state restoration: `DocumentState` load/save in
  `Sources/DownrightApp/AI/DocumentStateStore.swift:139-169`; the controller
  applies zoom, folds, selection, split view and reading offset when materialized
  (`Sources/DownrightApp/App/DocumentWindowController.swift:542-595`).

### Live object relationships

```mermaid
flowchart TB
    App["App instance: AppDelegate<br/>one per process"]
    WS["DocumentWorkspace<br/>owns one window + ordered documents"]
    Win["DocumentWindow (NSWindow)<br/>contentView is swapped"]
    D1["DocumentWindowController<br/>+ MarkdownDocument"]
    D2["DocumentWindowController<br/>+ MarkdownDocument"]
    State["DocumentState<br/>scroll anchor, folds, selection"]
    Store["DocumentStateStore<br/>state/<document-key>.json"]
    Model["OpenDocumentsModel<br/>front workspace's documents"]
    Sidebar["VerticalTabsSidebarView /<br/>HorizontalTabsBarView"]

    App -->|"workspaces: [DocumentWorkspace]"| WS
    WS -->|"window"| Win
    WS -->|"documents (ordered)"| D1
    WS -->|"documents (ordered)"| D2
    WS -->|"active: one document"| D1
    D1 --> State
    D2 --> State
    State -->|"save/load"| Store
    App -->|"activeWorkspace"| Model
    Model --> Sidebar
    Sidebar -->|"DocumentActivationService.activate"| WS
```

### Native window tabs contain whole workspaces

```mermaid
flowchart LR
    subgraph Group["Native NSWindow tabGroup (macOS window tabs)"]
        WA["DocumentWindow of Workspace A"]
        WB["DocumentWindow of Workspace B"]
    end
    WA --> DA["Workspace A documents<br/>DocumentWindowController list"]
    WB --> DB["Workspace B documents<br/>DocumentWindowController list"]
    DA -. "documents are never window-tab members" .-> Group
    Group -. "SessionWorkspace.tabGroup + addTabbedWindow" .-> Restore["Restored joined group"]
```

### Session snapshot and lazy restore

```mermaid
sequenceDiagram
    participant App as AppDelegate
    participant File as session.json
    participant DS as DocumentStateStore
    participant WS as DocumentWorkspace
    participant Doc as DocumentWindowController

    Note over App: quit / SIGTERM / debounced change
    App->>File: saveSession(): [SessionWorkspace]<br/>frame, fullScreen, activeIndex, documents, tabGroup
    Note over App: launch with restoreSession enabled
    App->>File: restoreSession()
    File-->>App: [SessionWorkspace] (or legacy migration)
    loop each saved workspace
        App->>WS: makeWorkspace(frame)
        loop each SessionDocument
            App->>Doc: init(workspace:url:mode:)<br/>sets pendingOpen, builds no TextKit views
            App->>WS: add(controller, activate: false)
        end
        App->>WS: activate(saved active ?? first)
        WS->>Doc: materializeIfNeeded()
        Doc->>DS: load DocumentState
        DS-->>Doc: anchor, folds, zoom, selection
    end
    App->>WS: rejoin tabGroup members with addTabbedWindow
```

## Discovered Terms Worth Knowing

- **Offscreen document** — a `DocumentWindowController` held in
  `AppDelegate.offscreenDocuments` by `adopt(_ document:)`
  (`Sources/DownrightApp/App/AppDelegate.swift:79-81,113-118`). The app never
  adds to this list; it is a test seam for app-level document lookups and is
  tracked for removal as `remove-test-seams` in `project-todos.yaml`.
- **Front workspace / active workspace** — see Workspace above:
  `AppDelegate.activeWorkspace`
  (`Sources/DownrightApp/App/AppDelegate.swift:120-131`).
- **Document tab surface** — the UI list of a workspace's documents, either
  `VerticalTabsSidebarView` or `HorizontalTabsBarView`, driven by
  `OpenDocumentsModel` (`Sources/DownrightApp/App/OpenDocumentsModel.swift:3-49`)
  and `DocumentActivationService`
  (`Sources/DownrightApp/App/DocumentActivationService.swift:10-55`). These are
  not native `NSWindow.tabGroup` tabs.
- **Legacy session window** — the pre-workspace `session.json` shape
  (`LegacySessionWindow` in
  `Sources/DownrightApp/App/SessionSnapshot.swift:24-34`), where each document
  was its own window entry with a tab group/order. It is read-only migration
  input: `SessionWorkspace.migrated(from:)` groups legacy entries into the
  current workspace model (`:36-52`), and `AppDelegate.restore(legacy:)`
  delegates to it (`Sources/DownrightApp/App/AppDelegate.swift:914-918`).
- **Named session (future)** — a user-named YAML file capturing all open
  workspaces, distinct from the implicit autosaved `session.json`; not yet
  implemented, tracked in `project-todos.yaml` as
  `named-session-yaml-format` and `save-load-named-session`.
