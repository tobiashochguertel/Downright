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
        grouping: Bool = true
    ) -> [VerticalSidebarSection] {
        guard grouping else {
            return [VerticalSidebarSection(
                id: VerticalSidebarSection.nonProjectID,
                title: "Documents",
                isProject: false,
                items: items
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
}
