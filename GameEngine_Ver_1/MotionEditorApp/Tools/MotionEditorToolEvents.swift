import Foundation

enum MotionEditorGizmoAxis: String, Equatable {
    case x
    case y
    case z
}

enum MotionEditorToolEvent: Equatable {
    case gizmoSliderBegan(axis: MotionEditorGizmoAxis)
    case gizmoSliderChanged(axis: MotionEditorGizmoAxis, valueDeg: Float)
    case gizmoSliderEnded(axis: MotionEditorGizmoAxis)
}

