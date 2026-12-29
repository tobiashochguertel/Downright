import AppKit

/// How a collapsed vertical sidebar presents itself. New UX variants can be
/// added as another strategy without branching the sidebar views on each state.
@MainActor
protocol SidebarCollapseStrategy {
    var id: String { get }
    var collapsedWidth: CGFloat { get }
    var showsDocuments: Bool { get }
    var showsProjectGrouping: Bool { get }
    var showsActionStrip: Bool { get }
    var showsWidgets: Bool { get }
    var showsResizeHandle: Bool { get }
    var showsSeparator: Bool { get }
    var hidesSidebarWhenCollapsed: Bool { get }
}

/// The default: collapsing removes the sidebar from the window completely.
/// Projects, documents, widgets and the action strip are hidden until the
/// reader expands it again from the header toggle.
@MainActor
struct HiddenSidebarCollapseStrategy: SidebarCollapseStrategy {
    let id = "hidden"
    let collapsedWidth: CGFloat = 0
    let showsDocuments = false
    let showsProjectGrouping = false
    let showsActionStrip = false
    let showsWidgets = false
    let showsResizeHandle = false
    let showsSeparator = false
    let hidesSidebarWhenCollapsed = true
}

/// The previous collapsed presentation: a 46 pt icon rail with a flat list of
/// open documents (or compact widget icons). Kept as a selectable strategy.
@MainActor
struct IconRailSidebarCollapseStrategy: SidebarCollapseStrategy {
    let id = "icon-rail"
    var collapsedWidth: CGFloat { VerticalTabsSidebarView.railWidth }
    let showsDocuments = true
    let showsProjectGrouping = false
    let showsActionStrip = false
    let showsWidgets = true
    let showsResizeHandle = false
    let showsSeparator = true
    let hidesSidebarWhenCollapsed = false
}

@MainActor
enum SidebarCollapseStrategies {
    static let hidden: any SidebarCollapseStrategy = HiddenSidebarCollapseStrategy()
    static let iconRail: any SidebarCollapseStrategy = IconRailSidebarCollapseStrategy()
}
