# ADR 0001: Group open documents by Git project in the vertical sidebar

- **Status:** Accepted (2026-12-20) — the owner answered every open question
- **Date:** 2026-12-19 (answers 2026-12-20)
- **Scope:** Vertical tabs placement only. The horizontal document tab bar is
  intentionally out of scope and will get its own design later.

## Context

Downright is used with AI agent hooks (`down notify`) that open every Markdown
document an agent edits. In a large project this produces a long, flat list in
the vertical sidebar. Long filenames are already hard to read because the
sidebar width is fixed; a separate todo tracks making that width adjustable.

The vertical sidebar currently renders `OpenDocumentsModel.Item` values in a
single flat order. There is no notion of a document's project directory. The
reader wants an **opt-in** nested view that groups documents belonging to the
same Git project under a parent labelled with the project name, while documents
that cannot be associated with a project remain visible and can later move into
a project when its directory gains a Git marker.

Related glossary terms: **Document**, **Workspace**, **Window**, **Active
Document**, **Document Tab Surfaces**.

## Decision (proposed)

When the new opt-in setting is enabled, the vertical sidebar builds a tree of
sections from the open documents:

1. **Project detection:** for each document with an absolute file path, walk
   upward from the document's directory looking for a Git project root: a
   directory containing `.git` as a directory or as a file (worktrees and
   submodules use a `.git` file). The nearest such directory is the project
   root; the section title is the root directory's last path component (the
   project name). Documents in `down` temporary/unbacked buffers or with no
   detectable root are placed in a single **Non-project** section, which stays
   last.
2. **Opt-in configuration:** grouping is off by default. Enabling it affects
   only the vertical sidebar; horizontal tabs, window-menu cycling, and session
   ordering keep the existing flat document order. The switch lives in
   Settings → **General**, beside options such as *Watch files for external
   changes*.
3. **Live model + refresh:** opening/closing documents updates the tree
   dynamically. Project detection can be re-run by a **Refresh** action, and
   optionally on **window focus** and **after a timer**; both automatic modes
   are opt-in and expose their own further options when enabled. The Refresh
   button's position (top by default, or bottom) is configurable in General.
   This lets a document that was previously Non-project move under a newly
   created `.git` project without reopening it.
4. **Nested rendering and ordering:** project headers are section rows
   (expand/collapse); document rows are indented children. A project with a
   single document still shows its header. Child order preserves the current
   flat document order (stable). Section order is **first in, first out** by
   default: a project sorts by the time its first document was opened.
   Alphabetical and other orders remain selectable in configuration.
   Non-project stays last. Selecting, closing, and hovering a child keep the
   existing row behaviour.
5. **Width feature dependency:** resizable vertical sidebar width
   (`resizable-vertical-sidebar-width`) has landed; group rows inherit the
   sidebar width and truncate/wrap using the existing label layout.

## Current structure

### Mermaid — current flat vertical sidebar

```mermaid
flowchart TD
    App[Downright App] --> W[DocumentWorkspace / NSWindow]
    W --> D[Active DocumentWindowController]
    D --> Root[DocumentRootView]
    Root --> Row[contentRow NSStackView]
    Row --> Sidebar[VerticalTabsSidebarView]
    Row --> Area[Document Area]
    Sidebar --> Scroll[NSScrollView]
    Scroll --> DocView[FlippedSidebarContainer]
    DocView --> Stack[NSStackView vertical]
    Stack --> R1[VerticalTabRowView: doc A]
    Stack --> R2[VerticalTabRowView: doc B]
    Stack --> R3[VerticalTabRowView: doc C]
    Model[OpenDocumentsModel flat items] --> Sidebar
    W --> Docs[workspace.documents flat list]
    Docs --> Model
```

### Mermaid — target opt-in project groups

```mermaid
flowchart TD
    Sidebar[VerticalTabsSidebarView] --> Header[Sidebar action strip: Refresh]
    Sidebar --> Scroll[NSScrollView]
    Scroll --> Tree[ProjectGroupsStack]
    Tree --> P1[ProjectSection: Project A]
    Tree --> P2[ProjectSection: Project B]
    Tree --> NP[Non-projectSection]
    P1 --> H1[Project header row: name, collapse control]
    P1 --> C1[Document row: A/README.md]
    P1 --> C2[Document row: A/src/plan.md]
    P2 --> H2[Project header row]
    P2 --> C3[Document row: B/docs/spec.md]
    NP --> H3[Non-project header row]
    NP --> C4[Document row: scratch.md]
    Model[ProjectTreeModel] --> Tree
    Resolver[GitProjectResolver] --> Model
    Items[OpenDocumentsModel flat items] --> Model
    Refresh[Refresh action] --> Resolver
```

### PlantUML — current component view

```plantuml
@startuml
package "DownrightApp" {
  [DocumentWindowController] as DWC
  [VerticalTabsSidebarView] as Sidebar
  [VerticalTabRowView] as Row
  [OpenDocumentsModel] as Model
  [DocumentWorkspace] as Workspace
  DWC --> Sidebar : builds contentRow
  Workspace --> DWC : hosts active document
  Model --> Sidebar : flat [OpenDocumentsModel.Item]
  Sidebar --> Row : one row per item
  Sidebar --> Model : onSelect / onReorder / onClose
}
@enduml
```

### PlantUML — target component and sequence

```plantuml
@startuml
package "DownrightApp" {
  [VerticalTabsSidebarView] as Sidebar
  [ProjectSectionView] as Section
  [VerticalTabRowView] as Row
  [ProjectTreeModel] as Tree
  [GitProjectResolver] as Resolver
  [PreferencesStore] as Prefs
  [OpenDocumentsModel] as Model
  Sidebar --> Tree : renders nested model
  Sidebar --> Section : collapsible headers
  Section --> Row : indented child rows
  Tree --> Resolver : projectRoot(for: documentURL)
  Tree --> Model : flat items + order
  Sidebar --> Prefs : groupVerticalTabsByProject (opt-in)
  Sidebar --> Resolver : Refresh action re-scans
}
@enduml
```

```plantuml
@startuml
actor Reader
participant "VerticalTabsSidebarView" as Sidebar
participant "ProjectTreeModel" as Tree
participant "GitProjectResolver" as Resolver
participant "OpenDocumentsModel" as Model
Reader -> Sidebar : click Refresh
Sidebar -> Tree : rebuild()
Tree -> Model : current items
loop each document with absolute path
  Tree -> Resolver : projectRoot(for: path)
  Resolver --> Tree : nearest directory containing .git / nil
end
Tree -> Tree : sort sections and stable child order
Tree --> Sidebar : sections (projects + Non-project)
Sidebar -> Sidebar : update rows preserving active/selection
```

### C4 model — context, container and component

#### C4 Context (Mermaid)

```mermaid
C4Context
    title Vertical sidebar project grouping — system context
    Person(reader, "Reader", "Uses Downright to read and edit Markdown with AI agents")
    System(downright, "Downright", "Native macOS Markdown editor and reader")
    System_Ext(agents, "AI agent tools", "Edit files and invoke the down hook")
    System_Ext(git, "Git repositories", "Projects on the local filesystem")
    Rel(reader, downright, "Reads, resizes and refreshes the sidebar")
    Rel(agents, downright, "Opens edited Markdown through down notify")
    Rel(downright, git, "Reads .git markers while walking parent directories")
```

#### C4 Container (Mermaid)

```mermaid
C4Container
    title Downright — containers involved
    Person(reader, "Reader")
    Container_Boundary(app, "Downright.app") {
      Container(window, "Document window", "AppKit / Swift", "Hosts the active document and shared chrome")
      Container(sidebar, "VerticalTabsSidebarView", "AppKit / Swift", "Lists open documents in the vertical placement")
      Container(tree, "ProjectTreeModel", "Swift (new)", "Groups flat open documents into project sections")
      Container(resolver, "GitProjectResolver", "Swift (new)", "Determines nearest Git project root for a path")
      Container(prefs, "Preferences", "JSON in Application Support", "Stores opt-in grouping setting")
    }
    Rel(reader, sidebar, "Clicks rows, collapses groups, presses Refresh")
    Rel(sidebar, tree, "Renders sections and child rows")
    Rel(tree, resolver, "Resolves project roots")
    Rel(sidebar, prefs, "Reads grouping flag")
    Rel(window, sidebar, "Installs sidebar beside document")
```

#### C4 Component (Mermaid)

```mermaid
C4Component
    title VerticalTabsSidebarView — components after change
    Container_Boundary(sidebar, "VerticalTabsSidebarView") {
      Component(header, "SidebarActionStrip", "AppKit", "Refresh button (top or bottom of sidebar)")
      Component(list, "SidebarList", "NSStackView + NSScrollView", "Renders project sections and rows")
      Component(section, "ProjectSectionView", "AppKit", "Header with project name, collapse state and child rows")
      Component(row, "VerticalTabRowView", "AppKit", "Existing document row: icon, title, path, close")
      Component(model, "VerticalSidebarModel", "Swift", "Flat mode or grouped ProjectTreeModel")
    }
    Component(flat, "OpenDocumentsModel", "Existing singleton", "Flat open-document list and ordering")
    Component(resolver, "GitProjectResolver", "Swift (new)", "Ancestor walk for .git directory/file")
    Component(prefs, "Preferences", "Existing settings store", "groupVerticalTabsByProject opt-in flag")
    Rel(sidebar, header, "Publishes refresh action")
    Rel(sidebar, list, "Hosts")
    Rel(list, section, "One per project / Non-project")
    Rel(section, row, "Child documents")
    Rel(sidebar, model, "Reads display model")
    Rel(model, flat, "Reads items")
    Rel(model, resolver, "Resolves path to project root")
    Rel(model, prefs, "Checks opt-in flag")
```

## Project detection rules

- Input is the document's canonical absolute path. Directories are inspected
  lexically; **no network** and no `git` subprocess is required.
- Start at the file's parent directory and walk to the filesystem root. The
  first ancestor containing `.git` (file or directory) is the project root.
  `FileManager.fileExists(atPath:)` cannot distinguish a file from a directory
  for `.git`, so accept both; worktrees/submodules are valid projects.
- The project display name is `projectRoot.lastPathComponent`. Identity is the
  canonical root path, so two projects with the same basename remain distinct
  sections.
- A document with no absolute path or no `.git` ancestor is **Non-project**.
  A single document in a project still gets its project section when grouping
  is enabled.
- Detection is recomputed on the Refresh action, on window focus and on a timer
  when those optional modes are enabled; directory/`.git` changes made after
  opening are picked up there. (A later enhancement could watch `.git`
  creation, but explicit refresh is the first contract.)

## Non-goals

- No change to horizontal document tabs.
- No change to session snapshot semantics or document ordering in
  `DocumentWorkspace`; grouping is a sidebar presentation over the existing
  ordered documents.
- No cross-project document moves or drag-reorder semantics beyond what
  already exists; if group reorder is desired it needs its own rule.
- No use of Git remotes, branch names, or network metadata initially.

## Consequences

- Positive: large agent-driven sessions become scannable by project; the flat
  workspace order and all existing activation/close paths remain intact.
- Positive: opt-in and default-off means existing readers see no change until
  they enable it; a Refresh button makes filesystem state changes explicit.
- Trade-off: project sections add vertical chrome; resizable sidebar width and
  collapse states matter for usability.
- Trade-off: sidebar must reconcile stable row views when items move between
  sections on refresh; selection/active row identity must be preserved.

## Resolved questions (owner answers, 2026-12-20)

1. Should documents with no Git root be grouped under a visible **Non-project**
   section, or left as a flat list below project sections?

	**Answer:** Yes, grouped into `Non-project` section.

2. Should a project with a single document show its project header, or stay a
   flat row?

	**Answer:** Yes, project with a single document show their project header.

3. Section ordering: alphabetical by project name vs. most-recently-active
   project first?

	**Answer:** First in, First out by default (so by the date which we opened a document of a project). But we want to be able to sort the Project headers in the Sidebar by alphabetical, opening date, ... .

4. Should refresh also happen automatically on window focus / after a timer,
   or only on the manual Refresh button?

	**Answer:** Refresh should be happen `automatically on window focus`, `after a timer` and `manual Refresh button`. We want to be able to configure if we want to refresh by `automatically on window focus` and `after a timer` via opt-in enable options in the configuration. When one or both are `enabled` then we are also able to configure further options for these refresh variants.

5. Where in Settings should the opt-in toggle live: General, Appearance, or
   View/Tab placement section?

	**Answer:** In `General`, that fits because there we have already options like `Watch files for external changes`, ... .

6. Should Refresh be a top or bottom sidebar button?

	**Answer:** Let is make it configureable in the Config, `General`, by default it is `top`.

## Implementation breakdown

Tracked in `project-todos.yaml`:

- `resizable-vertical-sidebar-width` — prerequisite sidebar width control (done).
- `project-grouping-preference` — opt-in persisted setting in General.
- `vertical-sidebar-git-project-detector` — path → project root resolver.
- `vertical-sidebar-project-tree-model` — grouping model, sort order and reconciliation.
- `vertical-sidebar-project-groups-ui` — nested project section rendering.
- `vertical-sidebar-refresh-project-groups` — Refresh button, position and optional focus/timer refresh.
- `project-grouped-sidebar-verification` — tests, accessibility, docs/changelog.
