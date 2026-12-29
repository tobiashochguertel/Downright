import Foundation

/// One project root found by walking a document's ancestors.
///
/// Identity is the canonical root path, so two checkouts with the same folder
/// name stay distinct sections. The display name is the folder's own name.
struct GitProjectRoot: Hashable, Sendable {
    let path: String
    let name: String

    init(path: String, name: String) {
        self.path = path
        self.name = name
    }
}

/// Finds the nearest ancestor directory containing a `.git` marker.
///
/// Purely local: paths are canonicalized, the walk is lexical, and neither a
/// network request nor a `git` subprocess is involved. `.git` is accepted as a
/// file as well as a directory, which is what worktrees and submodules use.
struct GitProjectResolver: Sendable {
    func projectRoot(forDocumentAt url: URL) -> GitProjectRoot? {
        guard url.isFileURL else { return nil }
        let fileManager = FileManager.default
        let document = url.standardizedFileURL.resolvingSymlinksInPath()
        // A deleted document has no directory worth attributing; the ADR puts
        // missing and temporary paths in Non-project rather than guessing.
        guard fileManager.fileExists(atPath: document.path) else { return nil }

        var directory = document.deletingLastPathComponent()
        while directory.path != "/", !directory.path.isEmpty {
            if fileManager.fileExists(atPath: directory.appendingPathComponent(".git").path) {
                return GitProjectRoot(path: directory.path, name: directory.lastPathComponent)
            }
            let parent = directory.deletingLastPathComponent()
            guard parent.path != directory.path else { break }
            directory = parent
        }
        return nil
    }
}

/// Order of the project sections in the vertical sidebar.
enum ProjectSortOrder: String, Codable, CaseIterable, Equatable, Sendable {
    /// First in, first out by the first open document of each project.
    case openedFirst
    /// Alphabetical by project name, ignoring case.
    case alphabetical

    var title: String {
        switch self {
        case .openedFirst: return "First opened"
        case .alphabetical: return "Alphabetical"
        }
    }
}

/// Order of the documents inside a sidebar section.
enum DocumentSortOrder: String, Codable, CaseIterable, Equatable, Sendable {
    /// The workspace's own order (the default; reordering tabs changes it).
    case workspace
    /// The stable opening ordinal, ascending.
    case openOrder
    /// The stable opening ordinal, descending.
    case openOrderDescending
    /// Locale-aware display title.
    case title

    var localizedTitle: String {
        switch self {
        case .workspace: return L10n.tr("Workspace order")
        case .openOrder: return L10n.tr("Opening order")
        case .openOrderDescending: return L10n.tr("Opening order (reversed)")
        case .title: return L10n.tr("Name")
        }
    }
}

/// Where the sidebar's action strip (Refresh) sits.
enum SidebarActionPosition: String, Codable, CaseIterable, Equatable, Sendable {
    case top
    case bottom

    var title: String {
        switch self {
        case .top: return "Top"
        case .bottom: return "Bottom"
        }
    }
}

/// One section of the vertical sidebar: a Git project, the Non-project bucket,
/// or the single flat list when grouping is off.
struct VerticalSidebarSection: Equatable {
    static let nonProjectID = "downright.non-project"

    /// Canonical project root path, or `nonProjectID`.
    let id: String
    let title: String
    let isProject: Bool
    var items: [OpenDocumentsModel.Item]
}

/// Builds the sidebar sections from the flat open-document list.
///
/// Child order always follows the flat list (open order). Only the section
/// order changes with `sortOrder`; Non-project is always last. A project with a
/// single document keeps its header.
enum VerticalSidebarTree {
    static func sections(
        items: [OpenDocumentsModel.Item],
        resolver: GitProjectResolver = GitProjectResolver(),
        sortOrder: ProjectSortOrder = .openedFirst,
        documentSort: DocumentSortOrder = .workspace,
        grouping: Bool = true
    ) -> [VerticalSidebarSection] {
        guard grouping else {
            return [VerticalSidebarSection(
                id: VerticalSidebarSection.nonProjectID,
                title: "Documents",
                isProject: false,
                items: sorted(items, by: documentSort)
            )]
        }

        var projects: [String: VerticalSidebarSection] = [:]
        var projectOrder: [String] = []
        var nonProject: [OpenDocumentsModel.Item] = []
        for item in items {
            if let url = item.url, let root = resolver.projectRoot(forDocumentAt: url) {
                if projects[root.path] == nil {
                    projects[root.path] = VerticalSidebarSection(
                        id: root.path, title: root.name, isProject: true, items: []
                    )
                    projectOrder.append(root.path)
                }
                projects[root.path]?.items.append(item)
            } else {
                nonProject.append(item)
            }
        }

        var sections = projectOrder.compactMap { projects[$0] }
        sections = sections.map { section in
            var section = section
            section.items = sorted(section.items, by: documentSort)
            return section
        }
        if sortOrder == .alphabetical {
            sections.sort { lhs, rhs in
                let comparison = lhs.title.localizedStandardCompare(rhs.title)
                // Same display name (two checkouts of one repo): keep the
                // order deterministic instead of depending on sort stability.
                return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
            }
        }
        if !nonProject.isEmpty {
            sections.append(VerticalSidebarSection(
                id: VerticalSidebarSection.nonProjectID,
                title: "Non-project",
                isProject: false,
                items: nonProject
            ))
        }
        return sections
    }

    /// Stable within equal keys: the original index breaks ties so a fixture
    /// with the default ordinal never shuffles between refreshes.
    private static func sorted(
        _ items: [OpenDocumentsModel.Item], by order: DocumentSortOrder
    ) -> [OpenDocumentsModel.Item] {
        guard order != .workspace else { return items }
        let indexed = Array(items.enumerated())
        let sorted: [(offset: Int, element: OpenDocumentsModel.Item)]
        switch order {
        case .workspace:
            return items
        case .openOrder:
            sorted = indexed.sorted {
                ($0.element.openOrder, $0.offset) < ($1.element.openOrder, $1.offset)
            }
        case .openOrderDescending:
            sorted = indexed.sorted {
                ($1.element.openOrder, $0.offset) < ($0.element.openOrder, $1.offset)
            }
        case .title:
            sorted = indexed.sorted {
                let comparison = $0.element.title.localizedStandardCompare($1.element.title)
                return comparison == .orderedSame ? $0.offset < $1.offset : comparison == .orderedAscending
            }
        }
        return sorted.map(\.element)
    }
}

/// One nested folder row in a project section.
struct SidebarFolderRow: Equatable {
    let id: String
    let title: String
    let relativePath: String
    let depth: Int
    let documentCount: Int
    let isCollapsed: Bool
    let isHiddenByFold: Bool
}

/// A display entry in a project section, either a nested folder header or a
/// document row with its folder depth and whether an ancestor folder is folded.
enum SidebarOutlineEntry: Equatable {
    case folder(SidebarFolderRow)
    case document(id: ObjectIdentifier, depth: Int, isHiddenByFold: Bool)
}

extension VerticalSidebarTree {
    static func folderID(sectionID: String, relativePath: String) -> String {
        sectionID + "::" + relativePath
    }

    /// Builds the nested folder outline for one project section from each
    /// document's path relative to the project root. Folders sort before
    /// documents at each level; child folders and documents keep the section's
    /// document sort. Non-project sections and flat mode stay flat in the view.
    static func outline(
        section: VerticalSidebarSection,
        collapsedFolders: Set<String> = []
    ) -> [SidebarOutlineEntry] {
        final class FolderBuilder {
            let name: String
            let path: String
            var children: [String: FolderBuilder] = [:]
            var items: [OpenDocumentsModel.Item] = []
            init(name: String, path: String) {
                self.name = name
                self.path = path
            }
        }

        let root = FolderBuilder(name: "", path: "")
        let rootPath = URL(fileURLWithPath: section.id, isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

        for item in section.items {
            let components: [String]
            if let url = item.url, url.isFileURL {
                let docPath = url.standardizedFileURL.resolvingSymlinksInPath().path
                if docPath.hasPrefix(prefix) {
                    let relative = String(docPath.dropFirst(prefix.count))
                    let parts = relative.split(separator: "/").map(String.init)
                    components = parts.count > 1 ? Array(parts.dropLast()) : []
                } else {
                    components = []
                }
            } else {
                components = []
            }
            var node = root
            var pathParts: [String] = []
            for component in components {
                pathParts.append(component)
                let path = pathParts.joined(separator: "/")
                if let child = node.children[component] {
                    node = child
                } else {
                    let child = FolderBuilder(name: component, path: path)
                    node.children[component] = child
                    node = child
                }
            }
            node.items.append(item)
        }

        func documentCount(_ node: FolderBuilder) -> Int {
            node.items.count + node.children.values.reduce(0) { $0 + documentCount($1) }
        }

        func visit(
            _ node: FolderBuilder,
            depth: Int,
            hiddenAncestor: Bool,
            into entries: inout [SidebarOutlineEntry]
        ) {
            let folders = node.children.values.sorted { lhs, rhs in
                let comparison = lhs.name.localizedStandardCompare(rhs.name)
                return comparison == .orderedSame
                    ? lhs.path < rhs.path
                    : comparison == .orderedAscending
            }
            for folder in folders {
                let id = folderID(sectionID: section.id, relativePath: folder.path)
                let collapsed = collapsedFolders.contains(id)
                entries.append(.folder(SidebarFolderRow(
                    id: id,
                    title: folder.name,
                    relativePath: folder.path,
                    depth: depth,
                    documentCount: documentCount(folder),
                    isCollapsed: collapsed,
                    isHiddenByFold: hiddenAncestor
                )))
                visit(
                    folder,
                    depth: depth + 1,
                    hiddenAncestor: hiddenAncestor || collapsed,
                    into: &entries
                )
            }
            for item in node.items {
                entries.append(.document(
                    id: item.id,
                    depth: depth,
                    isHiddenByFold: hiddenAncestor
                ))
            }
        }

        var entries: [SidebarOutlineEntry] = []
        visit(root, depth: 0, hiddenAncestor: false, into: &entries)
        return entries
    }
}
