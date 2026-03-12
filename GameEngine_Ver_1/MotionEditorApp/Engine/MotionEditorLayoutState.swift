import CoreGraphics

enum MotionEditorSidebarTool: String, Equatable {
    case gizmo
    case glb
    case fbx
    case mesh
}

/// Shell-owned editor layout state.
///
/// This is intentionally separate from `MotionEditorToolState`:
/// - `MotionEditorToolState` bridges native UI widgets with runtime-facing tool parameters/events.
/// - `MotionEditorLayoutState` stores host-only chrome/layout decisions such as sidebar visibility/width.
final class MotionEditorLayoutState {
    struct PreviewPanelLayoutState: Equatable {
        var isMeshSectionExpanded: Bool
        var isLogSectionExpanded: Bool
        var expandedTopRatio: CGFloat

        static let `default` = PreviewPanelLayoutState(
            isMeshSectionExpanded: true,
            isLogSectionExpanded: true,
            expandedTopRatio: 0.40
        )
    }

    let toolbarWidth: CGFloat = 60
    let sidebarPanelDefaultWidth: CGFloat = 360
    let sidebarPanelMinWidth: CGFloat = 300
    let sidebarPanelMaxWidthRatio: CGFloat = 0.60

    private(set) var activeSidebarTool: MotionEditorSidebarTool? = nil
    private(set) var isSidebarPanelVisible: Bool = false
    private(set) var sidebarPanelWidth: CGFloat
    private var previewPanelLayoutBySource: [MotionEditorToolState.PreviewSource: PreviewPanelLayoutState] = [
        .glb: .default,
        .fbx: .default,
    ]

    init() {
        self.sidebarPanelWidth = sidebarPanelDefaultWidth
    }

    func activateSidebarTool(_ tool: MotionEditorSidebarTool) {
        activeSidebarTool = tool
        isSidebarPanelVisible = true
    }

    func closeSidebarPanel() {
        activeSidebarTool = nil
        isSidebarPanelVisible = false
    }

    func setSidebarPanelWidth(_ width: CGFloat) {
        let next = width.isFinite ? width : sidebarPanelWidth
        sidebarPanelWidth = max(sidebarPanelMinWidth, next)
    }

    func getPreviewPanelLayout(source: MotionEditorToolState.PreviewSource) -> PreviewPanelLayoutState {
        previewPanelLayoutBySource[source] ?? .default
    }

    func setPreviewPanelLayout(
        _ state: PreviewPanelLayoutState,
        source: MotionEditorToolState.PreviewSource
    ) {
        let fallback = previewPanelLayoutBySource[source] ?? .default
        previewPanelLayoutBySource[source] = sanitizedPreviewPanelLayout(
            state,
            fallback: fallback
        )
    }

    private func sanitizedPreviewPanelLayout(
        _ state: PreviewPanelLayoutState,
        fallback: PreviewPanelLayoutState
    ) -> PreviewPanelLayoutState {
        let resolvedRatio = clampedPreviewPanelTopRatio(
            state.expandedTopRatio,
            fallback: fallback.expandedTopRatio
        )

        if state.isMeshSectionExpanded || state.isLogSectionExpanded {
            return PreviewPanelLayoutState(
                isMeshSectionExpanded: state.isMeshSectionExpanded,
                isLogSectionExpanded: state.isLogSectionExpanded,
                expandedTopRatio: resolvedRatio
            )
        }

        return PreviewPanelLayoutState(
            isMeshSectionExpanded: fallback.isMeshSectionExpanded,
            isLogSectionExpanded: fallback.isLogSectionExpanded,
            expandedTopRatio: resolvedRatio
        )
    }

    private func clampedPreviewPanelTopRatio(
        _ ratio: CGFloat,
        fallback: CGFloat
    ) -> CGFloat {
        let resolved = ratio.isFinite ? ratio : fallback
        return min(0.95, max(0.05, resolved))
    }
}
