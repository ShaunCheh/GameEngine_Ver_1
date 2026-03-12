#if os(macOS)
import AppKit

final class MotionEditorGlbPanelView_macOS: MotionEditorSearchablePreviewPanelBase_macOS {
    init(tools: MotionEditorToolState, layoutState: MotionEditorLayoutState) {
        super.init(tools: tools, layoutState: layoutState, previewSource: .glb)
        installCommonUI(
            title: "GLB",
            initialStatusText: "GLB character overview."
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

#endif
