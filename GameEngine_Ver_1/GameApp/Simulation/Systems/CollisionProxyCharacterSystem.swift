import simd

/// Character collision system using author-provided `COL_*` proxy boxes.
///
/// Design:
/// - The character's root entity transform (`world.transforms[id]`) is the single source of truth for pose.
/// - Proxies are stored in MODEL space (glTF model space) as 8 corners per box.
/// - Each step integrates velocity, then projects out penetrations against static colliders.
enum CollisionProxyCharacterSystem {
#if DEBUG
    private static var debugLogEntity: EntityId?
    private static var debugLogStepsRemaining: Int = 0

    /// Arm debug logging for a specific entity for the next `steps` calls to `step(...)`.
    static func debugArm(entity: EntityId, steps: Int = 1) {
        debugLogEntity = entity
        debugLogStepsRemaining = max(debugLogStepsRemaining, max(0, steps))
    }
#endif

    static func step(world: inout World, entity: EntityId, dt: Float) {
        if dt <= 0 { return }
        guard var comp = world.physics.collisionProxyCharacters[entity] else { return }

        #if DEBUG
        let debugThisStep: Bool = {
            guard debugLogStepsRemaining > 0, debugLogEntity == entity else { return false }
            debugLogStepsRemaining -= 1
            if debugLogStepsRemaining <= 0 {
                debugLogEntity = nil
            }
            return true
        }()
        #else
        let debugThisStep: Bool = false
        #endif

        // Root pose (WORLD).
        var t = world.transforms[entity] ?? .identity
        let prevPos = t.position

        // Integrate (gravity + velocity).
        comp.isGrounded = false
        // Use the World's legacy gravity source (same as sphere solver) to avoid coupling to XPBD/ragdoll toggles.
        comp.velocity += world.physics.solver.gravity * dt
        t.position += comp.velocity * dt

#if DEBUG
        if debugThisStep {
            print("[ColProxyJumpDbg] preSolve pos=\(t.position) v=\(comp.velocity)")
        }
#endif

        // Project out collisions (iterative).
        let iters = max(1, comp.solverIterations)
        for _ in 0..<iters {
            // Ground plane and AABB colliders.
            for sc in (world.physics.staticCollidersOrdered.isEmpty
                       ? buildStaticCollidersOrdered(world: world)
                       : world.physics.staticCollidersOrdered) {
                switch sc {
                case .groundZ0:
                    resolveCompoundVsGroundZ0(transform: &t,
                                              proxiesModel: comp.proxiesModel,
                                              grounded: &comp.isGrounded,
                                              debug: debugThisStep)
                case .aabb(let aabb):
                    resolveCompoundVsAABB(transform: &t,
                                          proxiesModel: comp.proxiesModel,
                                          aabb: aabb,
                                          velocity: &comp.velocity,
                                          grounded: &comp.isGrounded,
                                          debug: debugThisStep)
                }
            }
        }

        // Update velocity from corrected motion.
        comp.velocity = (t.position - prevPos) / dt
        // If grounded, don't keep a downward velocity (prevents "micro-falling" that can
        // intermittently clear grounded state and make jump edges feel unresponsive).
        if comp.isGrounded, comp.velocity.z < 0 {
            comp.velocity.z = 0
        }

        world.transforms[entity] = t
        world.physics.collisionProxyCharacters[entity] = comp
    }

    // MARK: - Contacts

    private static func resolveCompoundVsGroundZ0(
        transform t: inout Transform,
        proxiesModel: [GltfCollisionProxyLoader.BoxProxy],
        grounded: inout Bool,
        debug: Bool
    ) {
        guard !proxiesModel.isEmpty else { return }
        let m = t.matrix

        // Tolerance for stable resting contact (prevents grounded flicker).
        let snapEps: Float = 0.004

        var minZ = Float.greatestFiniteMagnitude
        for b in proxiesModel {
            guard b.cornersModel.count == 8 else { continue }
            for c in b.cornersModel {
                let v = m * SIMD4<Float>(c.x, c.y, c.z, 1)
                minZ = min(minZ, v.z)
            }
        }

        // If slightly above ground but within tolerance, snap down and keep grounded.
        if minZ >= 0, minZ < snapEps {
            t.position.z -= minZ
            grounded = true
#if DEBUG
            if debug {
                print("[ColProxyJumpDbg] groundZ0 snap minZ=\(minZ) posZ->\(t.position.z)")
            }
#endif
            return
        }

        if minZ < 0 {
            t.position.z += (-minZ)
            grounded = true
#if DEBUG
            if debug {
                print("[ColProxyJumpDbg] groundZ0 project minZ=\(minZ) posZ->\(t.position.z)")
            }
#endif
        }
    }

    private static func resolveCompoundVsAABB(
        transform t: inout Transform,
        proxiesModel: [GltfCollisionProxyLoader.BoxProxy],
        aabb: PhysicsAABB,
        velocity: inout SIMD3<Float>,
        grounded: inout Bool,
        debug: Bool
    ) {
        guard !proxiesModel.isEmpty else { return }

        // Tolerance for "resting contact" on top faces (prevents missing jumps while moving).
        let snapEps: Float = 0.006
        let xyMargin: Float = 0.002

        // Treat AABB as an OBB with world axes.
        let cB = (aabb.min + aabb.max) * 0.5
        let eB = (aabb.max - aabb.min) * 0.5
        let uB = [SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 1, 0), SIMD3<Float>(0, 0, 1)]

        let m = t.matrix

        // Smallest positive gap from any proxy corner to the AABB top plane within XY bounds.
        var bestTopGap = Float.greatestFiniteMagnitude

        for b in proxiesModel {
            guard b.cornersModel.count == 8 else { continue }

            // Build proxy OBB in WORLD from 8 corners.
            var w: [SIMD3<Float>] = []
            w.reserveCapacity(8)
            for c in b.cornersModel {
                let v = m * SIMD4<Float>(c.x, c.y, c.z, 1)
                let pW = SIMD3<Float>(v.x, v.y, v.z)
                w.append(pW)

                // Candidate support corner: within top face footprint (XY) and above top plane (Z).
                if pW.x >= aabb.min.x - xyMargin, pW.x <= aabb.max.x + xyMargin,
                   pW.y >= aabb.min.y - xyMargin, pW.y <= aabb.max.y + xyMargin
                {
                    let gap = pW.z - aabb.max.z
                    if gap >= 0, gap < bestTopGap {
                        bestTopGap = gap
                    }
                }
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
#if DEBUG
                if debug {
                    // NOTE:
                    // - `mtv.translation` is applied to A (character) to move it OUT of B (collider).
                    // - `mtv.normal` is currently defined by SAT selection and may not match the desired
                    //   "contact normal" convention; we log both it and its negation to diagnose sign issues.
                    let n = mtv.normal
                    let nFlip = -n
                    print("[ColProxyJumpDbg] aabb min=\(aabb.min) max=\(aabb.max)"
                          + " mtvN=\(n) mtvT=\(mtv.translation)"
                          + " n.z=\(n.z) (-n).z=\(nFlip.z)"
                          + " grounded(n)=\((n.z > 0.7) ? 1 : 0) grounded(-n)=\((nFlip.z > 0.7) ? 1 : 0)"
                    )
                }
#endif
                t.position += mtv.translation

                // Treat contact normal as "from collider (B) pointing to character (A)".
                // Our MTV helper returns a normal whose sign is opposite to the translation direction,
                // so use `-mtv.normal` for grounded + kill-inward checks.
                let contactN = -mtv.normal
                let vn = simd_dot(velocity, contactN)
#if DEBUG
                if debug {
                    let vnAlt = simd_dot(velocity, mtv.normal)
                    print("[ColProxyJumpDbg] v=\(velocity) vn(contact)=\((vn)) vn(mtvN)=\((vnAlt)) contactN=\(contactN)")
                }
#endif
                if vn < 0 { velocity -= contactN * vn }
                if contactN.z > 0.7 { grounded = true }
            }
        }

        // If no penetrating contact but we are extremely close above the top plane, snap down and ground.
        if !grounded,
           bestTopGap.isFinite,
           bestTopGap < snapEps,
           velocity.z <= 0
        {
            t.position.z -= bestTopGap
            velocity.z = 0
            grounded = true
#if DEBUG
            if debug {
                print("[ColProxyJumpDbg] snapTop gap=\(bestTopGap) posZ->\(t.position.z)")
            }
#endif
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

