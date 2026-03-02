import simd

/// Static collider component (world space).
///
/// Phase 1 goal:
/// - Move scene-local `PhysicsStaticCollider` lists into World data.
struct StaticColliderComponent: Equatable {
    var collider: PhysicsStaticCollider

    init(_ collider: PhysicsStaticCollider) {
        self.collider = collider
    }
}

/// Dynamic sphere body component.
///
/// Phase 1 goal:
/// - Define the data shape in World (stepping + transform write-back comes in later phases).
struct SphereBodyComponent: Equatable {
    var body: PhysicsSphereBody

    init(_ body: PhysicsSphereBody) {
        self.body = body
    }
}

/// Dynamic capsule body component (Phase 1: XPBD rigid bodies).
struct CapsuleBodyComponent: Equatable {
    var body: PhysicsCapsuleBody

    init(_ body: PhysicsCapsuleBody) {
        self.body = body
    }
}

/// Dynamic character body represented as a compound of author-provided OBB boxes (`COL_*` proxies).
///
/// Intended use:
/// - Collision proxies are defined in the character's GLB as nodes/meshes with a name prefix (e.g. `COL_foot`).
/// - The character root entity owns the motion state (position/rotation) in `world.transforms[entity]`.
/// - This component stores velocity + grounded state + the proxy geometry (in MODEL space).
struct CollisionProxyCharacterComponent: Equatable {
    /// Proxies in MODEL space (before applying the character's `Transform.matrix`).
    var proxiesModel: [GltfCollisionProxyLoader.BoxProxy]
    /// Character linear velocity in WORLD space.
    var velocity: SIMD3<Float>
    /// Derived each step by collision solver.
    var isGrounded: Bool
    /// Number of solver iterations for collision projection.
    var solverIterations: Int

    init(
        proxiesModel: [GltfCollisionProxyLoader.BoxProxy],
        velocity: SIMD3<Float> = .zero,
        isGrounded: Bool = false,
        solverIterations: Int = 6
    ) {
        self.proxiesModel = proxiesModel
        self.velocity = velocity
        self.isGrounded = isGrounded
        self.solverIterations = solverIterations
    }
}

/// Minimal physics events (Phase 5).
struct PhysicsGroundedEvent: Equatable {
    var entity: EntityId
    var isGrounded: Bool
}

/// Physics component storage + system outputs.
struct PhysicsStore {
    // Components
    var staticColliders: [EntityId: StaticColliderComponent] = [:]
    var sphereBodies: [EntityId: SphereBodyComponent] = [:]
    var capsuleBodies: [EntityId: CapsuleBodyComponent] = [:]
    var collisionProxyCharacters: [EntityId: CollisionProxyCharacterComponent] = [:]
    var thirdPersonControllers: [EntityId: ThirdPersonControllerComponent] = [:]

    // System output: stable ordered list of static colliders (world.entities order).
    var staticCollidersOrdered: [PhysicsStaticCollider] = []

    // Phase 4: simulation runtime state (moved out of `Nier2BScene`).
    var solver: PhysicsWorld = .init()
    var simAccumulator: Float = 0
    var simFixedDt: Float = 1.0 / 120.0
    var simMaxSteps: Int = 32

    // Phase 5: events
    var groundedPrev: [EntityId: Bool] = [:]
    var groundedEvents: [PhysicsGroundedEvent] = []

    // Phase 1 (XPBD rigid bodies): runtime config/state.
    var xpbdGravity: SIMD3<Float> = SIMD3<Float>(0, 0, -9.8)
    var xpbdAccumulator: Float = 0
    var xpbdFixedDt: Float = 1.0 / 120.0
    var xpbdMaxSteps: Int = 32

    // Phase 2 (XPBD joints): solver parameters + constraints.
    var xpbdJointIterations: Int = 12
    var xpbdBallSocketJoints: [EntityId: XPBDBallSocketJointComponent] = [:]
}

