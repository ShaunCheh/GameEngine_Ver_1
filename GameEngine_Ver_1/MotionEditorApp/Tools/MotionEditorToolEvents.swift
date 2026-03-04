import Foundation

enum MotionEditorGizmoAxis: String, Equatable {
    case x
    case y
    case z
}

/// How MotionEditor should perform skeleton bone picking.
///
/// - rayCappedCylinderA1: True intersection against the debug `rods3D` shape (cylinder sides + optional caps).
/// - triangleMeshReserved / gpuPickReserved: Reserved for future implementations (not implemented yet).
enum MotionEditorBonePickingStrategy: String, Equatable, CaseIterable {
    case rayCappedCylinderA1 = "A1"
    case triangleMeshReserved = "B"
    case gpuPickReserved = "C"
}

enum MotionEditorToolEvent: Equatable {
    case gizmoSliderBegan(axis: MotionEditorGizmoAxis)
    case gizmoSliderChanged(axis: MotionEditorGizmoAxis, valueDeg: Float)
    case gizmoSliderEnded(axis: MotionEditorGizmoAxis)

    // Pose asset actions (Scheme D).
    case poseRefreshList
    case poseSave(name: String)
    case poseLoad(id: String)
    case poseDelete(id: String)
}

