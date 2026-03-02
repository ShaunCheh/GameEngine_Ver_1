import simd

/// XPBD ball-socket joint between two bodies.
///
/// Constraint: worldPointA == worldPointB
///
/// Phase 2 goal:
/// - Provide the minimal joint primitive needed for ragdoll (later extended with swing/twist limits).
struct XPBDBallSocketJointComponent: Equatable {
    var bodyA: EntityId
    var bodyB: EntityId

    /// Local-space anchor offsets (in each body's local frame).
    var anchorALocal: SIMD3<Float>
    var anchorBLocal: SIMD3<Float>

    /// Compliance (0 = rigid). Units: meters / Newton (conceptually).
    /// XPBD uses alpha = compliance / dt^2.
    var compliance: Float

    /// Accumulated Lagrange multipliers for the 3 scalar constraints (x,y,z).
    /// Reset each substep (we do not warm-start yet).
    var lambda: SIMD3<Float>

    init(
        bodyA: EntityId,
        bodyB: EntityId,
        anchorALocal: SIMD3<Float>,
        anchorBLocal: SIMD3<Float>,
        compliance: Float = 0
    ) {
        self.bodyA = bodyA
        self.bodyB = bodyB
        self.anchorALocal = anchorALocal
        self.anchorBLocal = anchorBLocal
        self.compliance = compliance
        self.lambda = .zero
    }
}

