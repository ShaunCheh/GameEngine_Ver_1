import CoreGraphics

/// Shell-owned editor layout state.
///
/// This is intentionally separate from `MotionEditorToolState`:
/// - `MotionEditorToolState` bridges native UI widgets with runtime-facing tool parameters/events.
/// - `MotionEditorLayoutState` stores host-only chrome/layout decisions such as sidebar visibility/width.
final class MotionEditorLayoutState {
    let fbxPanelDefaultWidth: CGFloat = 360
    let fbxPanelMinWidth: CGFloat = 300
    let fbxPanelMaxWidthRatio: CGFloat = 0.60

    private(set) var isFbxPanelVisible: Bool = false
    private(set) var fbxPanelWidth: CGFloat

    init() {
        self.fbxPanelWidth = fbxPanelDefaultWidth
    }

    func setFbxPanelVisible(_ visible: Bool) {
        isFbxPanelVisible = visible
    }

    func setFbxPanelWidth(_ width: CGFloat) {
        let next = width.isFinite ? width : fbxPanelWidth
        fbxPanelWidth = max(fbxPanelMinWidth, next)
    }
}
