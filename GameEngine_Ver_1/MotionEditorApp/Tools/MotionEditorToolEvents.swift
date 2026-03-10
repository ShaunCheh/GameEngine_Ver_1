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
    /// Clear the FBX import log buffer shown in the left panel.
    case fbxImportClearLog
    /// Commit the current FBX preview scale from `MotionEditorToolState` to Runtime cache.
    case fbxPreviewScaleCommit
    /// Commit the current FBX preview skinned-rendering toggle from `MotionEditorToolState` to Runtime cache.
    case fbxPreviewSkinnedEnabledCommit
    /// Commit the current FBX preview test-pose toggle from `MotionEditorToolState` to Runtime cache.
    case fbxPreviewAutoTestPoseEnabledCommit
    /// Commit the current FBX preview shading mode from `MotionEditorToolState` to Runtime cache.
    case fbxPreviewShadingModeCommit
    /// Commit the current FBX preview lighting preset from `MotionEditorToolState` to Runtime cache.
    case fbxPreviewLightingPresetCommit
    /// Commit the current FBX preview backface-culling toggle from `MotionEditorToolState` to Runtime cache.
    case fbxPreviewBackfaceCullingCommit

    /// Select a mesh entry in the FBX preview list by index.
    case fbxPreviewSelectMesh(index: Int)

    // GLB preview panel (pre-phase shell UI).
    /// Clear the GLB preview log buffer shown in the left panel.
    case glbPreviewClearLog
    /// Select a mesh entry in the GLB preview list by stable mesh identity.
    case glbPreviewSelectMesh(resource: RenderMeshResource)
}

