import simd

/// Stable entity identifier for ECS-lite.
struct EntityId: Hashable, Equatable, Codable, CustomStringConvertible {
    let raw: Int

    var description: String { "EntityId(\(raw))" }
}

/// World transform (TRS) stored as components.
///
/// Convention:
/// - `matrix` is column-major and intended for `RenderItem.modelMatrix`.
/// - Composition order is \(T * R * S\) so vertices are scaled, then rotated, then translated.
struct Transform: Equatable {
    var position: SIMD3<Float>
    var rotation: simd_quatf
    var scale: SIMD3<Float>

    init(
        position: SIMD3<Float> = .zero,
        rotation: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1)),
        scale: SIMD3<Float> = SIMD3<Float>(1, 1, 1)
    ) {
        self.position = position
        self.rotation = simd_normalize(rotation)
        self.scale = scale
    }

    static let identity = Transform()

    var matrix: simd_float4x4 {
        simd_float4x4.translation(position)
        * simd_float4x4.rotation(rotation)
        * simd_float4x4.scale(scale)
    }
}

extension simd_float4x4 {
    /// Scale matrix (column-major).
    static func scale(_ s: SIMD3<Float>) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.0.x = s.x
        m.columns.1.y = s.y
        m.columns.2.z = s.z
        return m
    }
}

/// Render component for ECS-lite.
///
/// Mirrors the current `RenderItem` fields so `RenderGatherSystem` can bridge World -> Renderer.
struct RenderableComponent: Equatable {
    var mesh: RenderMeshResource
    var shading: MeshShadingMode
    var skinningMode: RenderSkinningMode
    var debugDrawAxes: Bool
    var debugDrawSkeleton: Bool
    var debugSkeletonStyle: RenderDebugSkeletonStyle
    var debugSkeletonDepthMode: RenderLineDepthMode
    /// When true, this item's debug skeleton geometry participates in GPU picking.
    var debugSkeletonPickable: Bool
    /// Selected bone index (joint index). Used for debug highlight + gizmo.
    var debugSelectedSkeletonBone: Int?
    /// Gizmo target joint index (may differ from `debugSelectedSkeletonBone`).
    ///
    /// Notes:
    /// - Skeleton "bone segment" picking uses the CHILD joint index (i) for a segment (parent->child).
    /// - For editing UX, we may want to drive the gizmo from the PARENT joint of that segment (e.g. upper-arm segment edits the shoulder joint).
    /// - Scene computes and writes this each frame; Renderer uses it as the gizmo anchor joint.
    var debugSkeletonGizmoJointIndex: Int?
    /// Gizmo facing mode (screen billboard vs joint-local axes).
    var debugSkeletonGizmoFacingMode: RenderGizmoFacingMode
    /// When true and `debugSelectedSkeletonBone != nil`, draw a rotation gizmo overlay for that bone.
    var debugShowSkeletonRotationGizmo: Bool
    /// Gizmo axis currently hovered by the pointer (for highlighting).
    var debugGizmoHotAxis: RenderGizmoAxis?
    /// Gizmo axis currently being dragged (for highlighting/locking).
    var debugGizmoActiveAxis: RenderGizmoAxis?

    init(
        mesh: RenderMeshResource,
        shading: MeshShadingMode,
        skinningMode: RenderSkinningMode = .none,
        debugDrawAxes: Bool = false,
        debugDrawSkeleton: Bool = false,
        debugSkeletonStyle: RenderDebugSkeletonStyle = .lines,
        debugSkeletonDepthMode: RenderLineDepthMode = .overlay,
        debugSkeletonPickable: Bool = false,
        debugSelectedSkeletonBone: Int? = nil,
        debugSkeletonGizmoJointIndex: Int? = nil,
        debugSkeletonGizmoFacingMode: RenderGizmoFacingMode = .local,
        debugShowSkeletonRotationGizmo: Bool = false,
        debugGizmoHotAxis: RenderGizmoAxis? = nil,
        debugGizmoActiveAxis: RenderGizmoAxis? = nil
    ) {
        self.mesh = mesh
        self.shading = shading
        self.skinningMode = skinningMode
        self.debugDrawAxes = debugDrawAxes
        self.debugDrawSkeleton = debugDrawSkeleton
        self.debugSkeletonStyle = debugSkeletonStyle
        self.debugSkeletonDepthMode = debugSkeletonDepthMode
        self.debugSkeletonPickable = debugSkeletonPickable
        self.debugSelectedSkeletonBone = debugSelectedSkeletonBone
        self.debugSkeletonGizmoJointIndex = debugSkeletonGizmoJointIndex
        self.debugSkeletonGizmoFacingMode = debugSkeletonGizmoFacingMode
        self.debugShowSkeletonRotationGizmo = debugShowSkeletonRotationGizmo
        self.debugGizmoHotAxis = debugGizmoHotAxis
        self.debugGizmoActiveAxis = debugGizmoActiveAxis
    }
}

/// Minimal ECS-lite world.
///
/// Design goals:
/// - Keep it tiny and explicit (no archetype/sparse-set complexity yet).
/// - Stable entity ordering (creation order) for deterministic rendering.
struct World {
    private var nextEntityRaw: Int = 1
    private(set) var entities: [EntityId] = []

    var transforms: [EntityId: Transform] = [:]
    var renderables: [EntityId: RenderableComponent] = [:]
    var cameras: CameraStore = .init()
    var lighting: LightingStore = .init()
    var debugDraw: DebugDrawStore = .init()
    var physics: PhysicsStore = .init()
    var triggers: TriggerStore = .init()
    var animations: AnimationStore = .init()
    var ragdolls: RagdollStore = .init()

    mutating func createEntity() -> EntityId {
        let id = EntityId(raw: nextEntityRaw)
        nextEntityRaw += 1
        entities.append(id)
        return id
    }

    mutating func destroyEntity(_ id: EntityId) {
        transforms[id] = nil
        renderables[id] = nil
        animations.locomotionAnimators[id] = nil
        ragdolls.ragdolls[id] = nil

        // Physics components (best-effort cleanup).
        physics.staticColliders[id] = nil
        physics.sphereBodies[id] = nil
        physics.capsuleBodies[id] = nil
        physics.collisionProxyCharacters[id] = nil
        physics.thirdPersonControllers[id] = nil
        physics.groundedPrev[id] = nil

        // Trigger components (best-effort cleanup).
        triggers.volumes[id] = nil
        triggers.states[id] = nil

        // Constraints are keyed by their own entity ids, so remove if this entity *is* a constraint.
        physics.xpbdBallSocketJoints[id] = nil

        if let idx = entities.firstIndex(of: id) {
            entities.remove(at: idx)
        }
    }
}

