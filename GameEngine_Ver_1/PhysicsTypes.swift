import simd

/// Physics types for a minimal third-person physics implementation.
/// World conventions:
/// - Right-handed, Z-up (worldUp = (0,0,1))
/// - Ground plane: z = 0

/// Axis-aligned bounding box in world space.
struct PhysicsAABB: Equatable {
    var min: SIMD3<Float>
    var max: SIMD3<Float>
}

/// Static colliders (world space).
enum PhysicsStaticCollider: Equatable {
    case groundZ0
    case aabb(PhysicsAABB)
}

/// A minimal dynamic character body represented as a sphere.
/// This is enough to support: gravity, jumping, grounding, and basic obstacle blocking.
struct PhysicsSphereBody: Equatable {
    var position: SIMD3<Float>
    var velocity: SIMD3<Float>
    var radius: Float

    /// Derived each step by collision solver.
    var isGrounded: Bool

    init(position: SIMD3<Float>, velocity: SIMD3<Float> = .zero, radius: Float = 0.25) {
        self.position = position
        self.velocity = velocity
        self.radius = radius
        self.isGrounded = false
    }
}

