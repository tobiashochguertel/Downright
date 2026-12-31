import AppKit
import MarkdownRender

/// Any app-owned surface that can take a resolved theme sheet after creation.
/// Containers such as the inspector host use this to push a live appearance
/// change into every already-created panel rather than waiting for each panel
/// to be opened again.
@MainActor
protocol StyleSheetThemed: AnyObject {
    var styleSheet: StyleSheet { get set }
}

extension InspectorHostView: StyleSheetThemed {}
extension TaskPanelView: StyleSheetThemed {}
extension HistoryInspectorView: StyleSheetThemed {}
extension ReaderProfilePickerView: StyleSheetThemed {}
extension DocumentLensView: StyleSheetThemed {}
extension FrontMatterEditorView: StyleSheetThemed {}
extension SearchInspectorView: StyleSheetThemed {}
extension SearchResultsPanelView: StyleSheetThemed {}
extension AssetDoctorView: StyleSheetThemed {}
extension DocumentHealthView: StyleSheetThemed {}
extension RenderTargetsView: StyleSheetThemed {}
extension LocalAIPanelView: StyleSheetThemed {}
extension VisualDebuggerView: StyleSheetThemed {}
extension ReviewPanelView: StyleSheetThemed {}
extension WorkspaceSidebarView: StyleSheetThemed {}
extension TrustPromptView: StyleSheetThemed {}
extension TableEditorView: StyleSheetThemed {}
extension TidySheetView: StyleSheetThemed {}
extension CommandPaletteView: StyleSheetThemed {}
extension FindBarView: StyleSheetThemed {}
extension PanelEmptyStateView: StyleSheetThemed {}
extension FloatingPanelSurface: StyleSheetThemed {}
