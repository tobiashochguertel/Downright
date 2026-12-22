import Foundation

/// One window and the documents it showed, as written to `session.json`.
///
/// Documents are not windows, so the window's geometry and its document list
/// are saved together: one record per workspace, in front-to-back order.
struct SessionWorkspace: Codable, Equatable {
    var frame: String
    var fullScreen: Bool?
    var activeIndex: Int?
    var documents: [SessionDocument]
    /// Workspaces that were one native macOS tab group. Nil for a window on
    /// its own, and for every session written before window tabs were joined.
    var tabGroup: Int?
}

/// One document inside a workspace. Reading state (scroll position, mode, zoom,
/// folds) lives in `DocumentStateStore`; only the file and the mode here.
struct SessionDocument: Codable, Equatable {
    var path: String
    var mode: String
    /// Stable opening order. Optional so sessions written before it existed
    /// still decode; restore then falls back to the document list order.
    var openOrder: Int?
}

/// Written before documents lived inside a workspace, when every document was
/// its own window and tab groups were the document list. Read only.
struct LegacySessionWindow: Codable {
    var path: String
    var frame: String
    var mode: String
    var tabGroup: Int?
    var tabOrder: Int?
    var selectedTab: Bool?
    var fullScreen: Bool?
}

extension SessionWorkspace {
    /// Each former tab group becomes the document list of one workspace, so an
    /// upgrade reopens the reader's documents in the window they belong to.
    static func migrated(from legacy: [LegacySessionWindow]) -> [SessionWorkspace] {
        var grouped: [Int: [LegacySessionWindow]] = [:]
        for entry in legacy { grouped[entry.tabGroup ?? -1, default: []].append(entry) }
        return grouped.keys.sorted().map { key in
            let ordered = (grouped[key] ?? []).sorted { ($0.tabOrder ?? 0) < ($1.tabOrder ?? 0) }
            return SessionWorkspace(
                frame: ordered.first?.frame ?? "",
                fullScreen: ordered.first?.fullScreen,
                activeIndex: ordered.firstIndex { $0.selectedTab == true },
                documents: ordered.map { SessionDocument(path: $0.path, mode: $0.mode) },
                tabGroup: nil
            )
        }
    }
}
