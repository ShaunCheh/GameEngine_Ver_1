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

    // FBX import (Phase 0 pipeline validation).
    /// Trigger parsing an FBX from Bundle source assets (e.g. `SharedHost/Assets/Models/Raw/A2/2A.fbx`).
    case fbxImportRunA2_2A
    /// Commit the current FBX preview scale from `MotionEditorToolState` to Runtime cache.
    case fbxPreviewScaleCommit
    /// Commit the current FBX preview skinned-rendering toggle from `MotionEditorToolState` to Runtime cache.
    case fbxPreviewSkinnedEnabledCommit
    /// Commit the current FBX preview skeleton-edit toggle from `MotionEditorToolState` to Runtime cache.
    case fbxPreviewSkeletonEditableEnabledCommit
    /// Commit the current FBX preview test-pose toggle from `MotionEditorToolState` to Runtime cache.
    case fbxPreviewAutoTestPoseEnabledCommit
    /// Commit the current preview display state for a specific source to Runtime cache.
    case previewDisplayStateCommit(source: MotionEditorToolState.PreviewSource)
    /// Commit the current FBX preview shading mode from `MotionEditorToolState` to Runtime cache.
    case fbxPreviewShadingModeCommit
    /// Commit the current FBX preview lighting preset from `MotionEditorToolState` to Runtime cache.
    case fbxPreviewLightingPresetCommit
    /// Commit the current FBX preview backface-culling toggle from `MotionEditorToolState` to Runtime cache.
    case fbxPreviewBackfaceCullingCommit

    // Shared preview panel interactions.
    /// Clear the active preview log buffer, regardless of whether the source is `FBX` or `GLB`.
    case previewClearLog
    /// Select a mesh entry in the active preview by stable runtime mesh identity.
    case previewSelectMesh(resource: RenderMeshResource)
}

