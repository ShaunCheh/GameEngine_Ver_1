import simd

/// Character collision system using author-provided `COL_*` proxy boxes.
///
/// Design:
/// - The character's root entity transform (`world.transforms[id]`) is the single source of truth for pose.
/// - Proxies are stored in MODEL space (glTF model space) as 8 corners per box.
/// - Each step integrates velocity, then projects out penetrations against static colliders.
enum CollisionProxyCharacterSystem {
    static func step(world: inout World, entity: EntityId, dt: Float) {
        if dt <= 0 { return }
        guard var comp = world.physics.collisionProxyCharacters[entity] else { return }

        // Root pose (WORLD).
        var t = world.transforms[entity] ?? .identity
        let prevPos = t.position

        // Integrate (gravity + velocity).
        comp.isGrounded = false
        // Use the World's legacy gravity source (same as sphere solver) to avoid coupling to XPBD/ragdoll toggles.
        comp.velocity += world.physics.solver.gravity * dt
        t.position += comp.velocity * dt

        // Project out collisions (iterative).
        let iters = max(1, comp.solverIterations)
        for _ in 0..<iters {
            // Ground plane and AABB colliders.
            for sc in (world.physics.staticCollidersOrdered.isEmpty
                       ? buildStaticCollidersOrdered(world: world)
                       : world.physics.staticCollidersOrdered) {
                switch sc {
                case .groundZ0:
                    resolveCompoundVsGroundZ0(transform: &t, proxiesModel: comp.proxiesModel, grounded: &comp.isGrounded)
                case .aabb(let aabb):
                    resolveCompoundVsAABB(transform: &t, proxiesModel: comp.proxiesModel, aabb: aabb, velocity: &comp.velocity, grounded: &comp.isGrounded)
                }
            }
        }

        // Update velocity from corrected motion.
        comp.velocity = (t.position - prevPos) / dt

        world.transforms[entity] = t
        world.physics.collisionProxyCharacters[entity] = comp
    }

    // MARK: - Contacts

    private static func resolveCompoundVsGroundZ0(
        transform t: inout Transform,
        proxiesModel: [GltfCollisionProxyLoader.BoxProxy],
        grounded: inout Bool
    ) {
        guard !proxiesModel.isEmpty else { return }
        let m = t.matrix

        var minZ = Float.greatestFiniteMagnitude
        for b in proxiesModel {
            guard b.cornersModel.count == 8 else { continue }
            for c in b.cornersModel {
                let v = m * SIMD4<Float>(c.x, c.y, c.z, 1)
                minZ = min(minZ, v.z)
            }
        }

        if minZ < 0 {
            t.position.z += (-minZ)
            grounded = true
        }
    }

    private static func resolveCompoundVsAABB(
        transform t: inout Transform,
        proxiesModel: [GltfCollisionProxyLoader.BoxProxy],
        aabb: PhysicsAABB,
        velocity: inout SIMD3<Float>,
        grounded: inout Bool
    ) {
        guard !proxiesModel.isEmpty else { return }

        // Treat AABB as an OBB with world axes.
        let cB = (aabb.min + aabb.max) * 0.5
        let eB = (aabb.max - aabb.min) * 0.5
        let uB = [SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 1, 0), SIMD3<Float>(0, 0, 1)]

        let m = t.matrix

        for b in proxiesModel {
            guard b.cornersModel.count == 8 else { continue }

            // Build proxy OBB in WORLD from 8 corners.
            var w: [SIMD3<Float>] = []
            w.reserveCapacity(8)
            for c in b.cornersModel {
                let v = m * SIMD4<Float>(c.x, c.y, c.z, 1)
                w.append(SIMD3<Float>(v.x, v.y, v.z))
            }

            // Corner ordering is consistent: 0=c000, 1=c100, 3=c010, 4=c001.
            let cA = (w[0] + w[6]) * 0.5
            let ex = w[1] - w[0]
            let ey = w[3] - w[0]
            let ez = w[4] - w[0]
            let uxLen = simd_length(ex)
            let uyLen = simd_length(ey)
            let uzLen = simd_length(ez)
            if uxLen < 1e-8 || uyLen < 1e-8 || uzLen < 1e-8 { continue }
            let uA = [ex / uxLen, ey / uyLen, ez / uzLen]
            let eA = SIMD3<Float>(uxLen * 0.5, uyLen * 0.5, uzLen * 0.5)

            if let mtv = obbVsObbMTV(cA: cA, uA: uA, eA: eA, cB: cB, uB: uB, eB: eB) {
                t.position += mtv.translation

                // Kill inward velocity along mtv normal.
                let vn = simd_dot(velocity, mtv.normal)
                if vn < 0 { velocity -= mtv.normal * vn }
                if mtv.normal.z > 0.7 { grounded = true }
            }
        }
    }

    private struct MTV {
        var normal: SIMD3<Float>      // unit
        var translation: SIMD3<Float> // normal * penetration (moves A out of B)
    }

    /// Separating Axis Test with minimum translation vector (moves A out of B).
    ///
    /// Axes tested: A0..A2, B0..B2, cross(Ai,Bj) (15 axes).
    private static func obbVsObbMTV(
        cA: SIMD3<Float>, uA: [SIMD3<Float>], eA: SIMD3<Float>,
        cB: SIMD3<Float>, uB: [SIMD3<Float>], eB: SIMD3<Float>
    ) -> MTV? {
        let eps: Float = 1e-6
        let tW = cB - cA

        var bestPen = Float.greatestFiniteMagnitude
        var bestAxis = SIMD3<Float>(0, 0, 1)
        var bestSign: Float = 1

        @inline(__always)
        func considerAxis(_ axis: SIMD3<Float>) -> Bool {
            let len2 = simd_length_squared(axis)
            if len2 < 1e-12 { return true } // skip near-zero axis
            let n = axis / sqrt(len2)

            // Project extents of each box onto axis.
            let ra =
                eA.x * abs(simd_dot(uA[0], n)) +
                eA.y * abs(simd_dot(uA[1], n)) +
                eA.z * abs(simd_dot(uA[2], n))
            let rb =
                eB.x * abs(simd_dot(uB[0], n)) +
                eB.y * abs(simd_dot(uB[1], n)) +
                eB.z * abs(simd_dot(uB[2], n))

            let dist = simd_dot(tW, n)
            let overlap = (ra + rb) - abs(dist)
            if overlap < 0 { return false } // separated

            if overlap < bestPen {
                bestPen = overlap
                bestAxis = n
                bestSign = (dist >= 0) ? 1 : -1
            }
            return true
        }

        // Test face normals.
        if !considerAxis(uA[0]) { return nil }
        if !considerAxis(uA[1]) { return nil }
        if !considerAxis(uA[2]) { return nil }
        if !considerAxis(uB[0]) { return nil }
        if !considerAxis(uB[1]) { return nil }
        if !considerAxis(uB[2]) { return nil }

        // Test edge cross products.
        for i in 0..<3 {
            for j in 0..<3 {
                if !considerAxis(simd_cross(uA[i], uB[j])) { return nil }
            }
        }

        if bestPen == Float.greatestFiniteMagnitude { return nil }
        let pen = max(0, bestPen + eps) // small bias to reduce re-penetration jitter

        // Move A out of B: A -= bestAxis * pen * sign(dist)
        let normal = bestAxis * bestSign
        return MTV(normal: normal, translation: -normal * pen)
    }

    // MARK: - Static colliders helper (duplicated small helper to avoid coupling)

    private static func buildStaticCollidersOrdered(world: World) -> [PhysicsStaticCollider] {
        var out: [PhysicsStaticCollider] = []
        out.reserveCapacity(world.physics.staticColliders.count)
        for id in world.entities {
            guard let c = world.physics.staticColliders[id]?.collider else { continue }
            out.append(c)
        }
        return out
    }
}

