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
