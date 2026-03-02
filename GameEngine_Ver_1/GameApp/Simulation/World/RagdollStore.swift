import Foundation
import simd

/// Ragdoll state for an entity (typically a character).
enum RagdollState: Equatable {
    case animated
    case ragdoll
}

/// Ragdoll component attached to an "owner" entity (e.g., character).
///
/// Phase 3 scope:
/// - Only stores the mapping from glTF joints to physics body entities and the joint-constraint entities.
/// - Skinned-mesh binding (jointMatrices generation) is Phase 4.
struct RagdollComponent: Equatable {
    /// GLB resource name (without extension), e.g. "fbx-nier".
    var glbResourceName: String
    var state: RagdollState

    /// Mapping: glTF joint index -> physics body entity.
    /// Convention used by `RagdollBuildSystem`:
    /// - root joints map to a "root body" (often pinned/kinematic)
    /// - non-root joints map to the capsule body representing the bone from parent->joint
    var jointToBody: [Int: EntityId]

    /// Mapping: glTF joint index -> (parent->joint) bone half-length in WORLD space.
    ///
    /// Why:
    /// - For very short bones, our ragdoll capsule geometry may clamp radius to `minRadius`,
    ///   making `halfHeight + radius` larger than the true bone half-length.
    /// - When converting capsule pose back into joint positions for skinning, we must use the true bone length
    ///   (from the skeleton), not the capsule's geometric endcap distance, otherwise joints can shift by ~minRadius.
    ///
    /// Only meaningful for non-root joints.
    var jointToBoneHalfLengthWorld: [Int: Float]

    /// All body entities created for this ragdoll (capsules).
    var bodyEntities: [EntityId]

    /// All constraint entities created for this ragdoll (ball-socket joints).
    var constraintEntities: [EntityId]

    init(
        glbResourceName: String,
        state: RagdollState = .ragdoll,
        jointToBody: [Int: EntityId],
        jointToBoneHalfLengthWorld: [Int: Float] = [:],
        bodyEntities: [EntityId],
        constraintEntities: [EntityId]
    ) {
        self.glbResourceName = glbResourceName
        self.state = state
        self.jointToBody = jointToBody
        self.jointToBoneHalfLengthWorld = jointToBoneHalfLengthWorld
        self.bodyEntities = bodyEntities
        self.constraintEntities = constraintEntities
    }
}

/// Storage for ragdoll components in the World.
struct RagdollStore {
    var ragdolls: [EntityId: RagdollComponent] = [:]

    // Phase 4 (ragdoll drives skin): per-owner computed joint matrices (MODEL space).
    //
    // Renderer consumes `jointMatrix[j] = jointGlobalModel[j] * inverseBind[j]`.
    var jointMatricesModel: [EntityId: [simd_float4x4]] = [:]

    // Caches to avoid re-parsing GLB each frame.
    var cachedSkeletonLines: [String: GltfSkeletonLoader.SkeletonLines] = [:]
    var cachedSkinningData: [String: GltfSkinningLoader.SkinningData] = [:]
}

