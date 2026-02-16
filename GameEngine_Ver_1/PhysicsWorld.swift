import simd

/// Minimal physics world:
/// - gravity
/// - integrate
/// - collide with ground z=0 and static AABBs
///
/// This intentionally stays simple (no broadphase, no rotation, no friction cones).
struct PhysicsWorld {
    var gravity: SIMD3<Float> = SIMD3<Float>(0, 0, -9.8)
    var staticColliders: [PhysicsStaticCollider] = [.groundZ0]

    mutating func step(body: inout PhysicsSphereBody, dt: Float) {
        if dt <= 0 { return }

        // Reset grounded; collisions will set it.
        body.isGrounded = false

        // 1) Gravity
        body.velocity += gravity * dt

        // 2) Integrate
        body.position += body.velocity * dt

        // 3) Solve collisions (position projection + kill inward velocity component)
        solveCollisions(body: &body)
    }

    // MARK: - Collision

    private mutating func solveCollisions(body: inout PhysicsSphereBody) {
        for c in staticColliders {
            switch c {
            case .groundZ0:
                resolveGroundZ0(body: &body)
            case .aabb(let aabb):
                resolveSphereVsAABB(body: &body, aabb: aabb)
            }
        }
    }

    private mutating func resolveGroundZ0(body: inout PhysicsSphereBody) {
        // Ground plane is z=0; sphere contacts when center.z == radius.
        let minZ = body.radius
        if body.position.z < minZ {
            body.position.z = minZ
            if body.velocity.z < 0 { body.velocity.z = 0 }
            body.isGrounded = true
        }
    }

    private mutating func resolveSphereVsAABB(body: inout PhysicsSphereBody, aabb: PhysicsAABB) {
        let eps: Float = 1e-10

        // Closest point on AABB to sphere center.
        let p = body.position
        let q = clamp(p, aabb.min, aabb.max)
        var d = p - q
        var dist2 = simd_length_squared(d)

        if dist2 <= eps {
            // Degenerate: sphere center inside AABB or exactly on closest point.
            // Push out along the axis of minimum penetration (stable).
            let center = (aabb.min + aabb.max) * 0.5
            let rel = p - center

            // Distances to faces (positive means inside range).
            let dxMin = p.x - aabb.min.x
            let dxMax = aabb.max.x - p.x
            let dyMin = p.y - aabb.min.y
            let dyMax = aabb.max.y - p.y
            let dzMin = p.z - aabb.min.z
            let dzMax = aabb.max.z - p.z

            // Pick the smallest distance to exit.
            var bestAxis = SIMD3<Float>(0, 0, 1)
            var bestDist: Float = dxMin
            bestAxis = SIMD3<Float>(-1, 0, 0)

            func consider(_ dist: Float, _ axis: SIMD3<Float>) {
                if dist < bestDist {
                    bestDist = dist
                    bestAxis = axis
                }
            }

            consider(dxMax, SIMD3<Float>(1, 0, 0))
            consider(dyMin, SIMD3<Float>(0, -1, 0))
            consider(dyMax, SIMD3<Float>(0, 1, 0))
            consider(dzMin, SIMD3<Float>(0, 0, -1))
            consider(dzMax, SIMD3<Float>(0, 0, 1))

            // Direction should generally point outwards from the AABB.
            if simd_dot(bestAxis, rel) < 0 { bestAxis = -bestAxis }

            // Project sphere out by radius (minimum to clear).
            let n = simd_normalize(bestAxis)
            body.position += n * body.radius
            killInwardVelocity(body: &body, normal: n)
            if n.z > 0.7 { body.isGrounded = true }
            return
        }

        let r = body.radius
        if dist2 < r * r {
            let dist = sqrt(dist2)
            let n = d / dist
            let penetration = r - dist
            body.position += n * penetration
            killInwardVelocity(body: &body, normal: n)
            if n.z > 0.7 { body.isGrounded = true }
        }
    }

    private mutating func killInwardVelocity(body: inout PhysicsSphereBody, normal n: SIMD3<Float>) {
        let vn = simd_dot(body.velocity, n)
        if vn < 0 {
            // Remove inward component along the collision normal.
            body.velocity -= n * vn
        }
    }
}

// MARK: - Helpers

@inline(__always)
private func clamp(_ v: SIMD3<Float>, _ lo: SIMD3<Float>, _ hi: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3<Float>(
        max(lo.x, min(hi.x, v.x)),
        max(lo.y, min(hi.y, v.y)),
        max(lo.z, min(hi.z, v.z))
    )
}

