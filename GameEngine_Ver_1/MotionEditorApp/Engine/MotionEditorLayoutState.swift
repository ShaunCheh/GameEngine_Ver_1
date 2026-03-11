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
    let toolbarWidth: CGFloat = 60
    let sidebarPanelDefaultWidth: CGFloat = 360
    let sidebarPanelMinWidth: CGFloat = 300
    let sidebarPanelMaxWidthRatio: CGFloat = 0.60

    private(set) var activeSidebarTool: MotionEditorSidebarTool? = nil
    private(set) var isSidebarPanelVisible: Bool = false
    private(set) var sidebarPanelWidth: CGFloat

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
}
