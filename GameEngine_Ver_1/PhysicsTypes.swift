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

/// A minimal dynamic body represented as a vertical capsule (Z-up).
///
/// Phase 1 (XPBD ragdoll plan) scope:
/// - Linear-only (no angular velocity / inertia yet).
/// - Capsule axis is aligned with worldUp (+Z). (Rotation comes in later phases.)
/// - `position` is the capsule center (midpoint of the segment between hemispheres).
struct PhysicsCapsuleBody: Equatable {
    var position: SIMD3<Float>
    var velocity: SIMD3<Float>
    var radius: Float
    /// Half height of the cylindrical section (excluding hemispheres).
    var halfHeight: Float
    /// Derived each step by collision solver.
    var isGrounded: Bool

    init(
        position: SIMD3<Float>,
        velocity: SIMD3<Float> = .zero,
        radius: Float = 0.25,
        halfHeight: Float = 0.35
    ) {
        self.position = position
        self.velocity = velocity
        self.radius = radius
        self.halfHeight = halfHeight
        self.isGrounded = false
    }

    /// Bottom-most point along +Z axis (center minus halfHeight).
    var bottomCenter: SIMD3<Float> {
        SIMD3<Float>(position.x, position.y, position.z - halfHeight)
    }

    /// Top-most point along +Z axis (center plus halfHeight).
    var topCenter: SIMD3<Float> {
        SIMD3<Float>(position.x, position.y, position.z + halfHeight)
    }
}

