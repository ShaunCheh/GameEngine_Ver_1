import simd

/// World XPBD physics system (Phase 1: rigid bodies prototype).
///
/// Current scope:
/// - Linear-only capsule bodies (Z-up capsules): gravity + integrate + positional projection contacts
/// - Contacts against static colliders: groundZ0 + AABB
/// - Writes back `world.transforms[entity].position`
///
/// Notes:
/// - This is an XPBD-shaped stepping loop (fixed-step + projection), but does not yet implement
///   angular dynamics, inertia, or joint constraints (Phase 2+).
enum WorldXPBDPhysicsSystem {
    static func step(world: inout World, dt: Float) {
        if dt <= 0 { return }

        world.physics.xpbdAccumulator += dt
        let fixedDt = world.physics.xpbdFixedDt
        let maxSteps = world.physics.xpbdMaxSteps

        var steps = 0
        while world.physics.xpbdAccumulator >= fixedDt, steps < maxSteps {
            substep(world: &world, dt: fixedDt)
            world.physics.xpbdAccumulator -= fixedDt
            steps += 1
        }
        if steps == maxSteps {
            world.physics.xpbdAccumulator = 0
        }
    }

    static func substep(world: inout World, dt: Float) {
        if dt <= 0 { return }

        // Integrate (semi-implicit Euler).
        for id in world.entities {
            guard var comp = world.physics.capsuleBodies[id] else { continue }
            var b = comp.body

            b.isGrounded = false
            b.velocity += world.physics.xpbdGravity * dt

            let prevPos = b.position
            b.position += b.velocity * dt

            // Solve contacts by positional projection.
            solveStaticContacts(body: &b, colliders: world.physics.staticCollidersOrdered.isEmpty
                                ? buildStaticCollidersOrdered(world: world)
                                : world.physics.staticCollidersOrdered)

            // Update velocity from position delta (post-projection).
            b.velocity = (b.position - prevPos) / dt

            comp.body = b
            world.physics.capsuleBodies[id] = comp

            // Write back to transform (position only for now).
            var t = world.transforms[id] ?? .identity
            t.position = b.position
            world.transforms[id] = t
        }
    }

    // MARK: - Contacts

    private static func solveStaticContacts(body: inout PhysicsCapsuleBody, colliders: [PhysicsStaticCollider]) {
        for c in colliders {
            switch c {
            case .groundZ0:
                resolveCapsuleVsGroundZ0(body: &body)
            case .aabb(let aabb):
                resolveCapsuleVsAABB(body: &body, aabb: aabb)
            }
        }
    }

    private static func resolveCapsuleVsGroundZ0(body: inout PhysicsCapsuleBody) {
        // Capsule bottom hemisphere center is at bottomCenter; bottom-most point is bottomCenter.z - radius.
        let minZ = body.radius
        let bottomZ = body.bottomCenter.z
        if bottomZ < minZ {
            let dz = (minZ - bottomZ)
            body.position.z += dz
            if body.velocity.z < 0 { body.velocity.z = 0 }
            body.isGrounded = true
        }
    }

    private static func resolveCapsuleVsAABB(body: inout PhysicsCapsuleBody, aabb: PhysicsAABB) {
        // Phase 1 approximation: sample 3 spheres along capsule axis (bottom/mid/top) and apply the deepest correction.
        let samples = [
            body.bottomCenter,
            body.position,
            body.topCenter
        ]

        var bestPen: Float = 0
        var bestN = SIMD3<Float>(0, 0, 1)

        for c in samples {
            if let hit = sphereVsAABB(center: c, radius: body.radius, aabb: aabb) {
                if hit.penetration > bestPen {
                    bestPen = hit.penetration
                    bestN = hit.normal
                }
            }
        }

        if bestPen > 0 {
            body.position += bestN * bestPen
            // Kill inward component along normal (simple).
            let vn = simd_dot(body.velocity, bestN)
            if vn < 0 { body.velocity -= bestN * vn }
            if bestN.z > 0.7 { body.isGrounded = true }
        }
    }

    private struct PenHit {
        var normal: SIMD3<Float>
        var penetration: Float
    }

    private static func sphereVsAABB(center p: SIMD3<Float>, radius r: Float, aabb: PhysicsAABB) -> PenHit? {
        let eps: Float = 1e-10
        let q = clamp(p, aabb.min, aabb.max)
        let d = p - q
        let dist2 = simd_length_squared(d)
        let rr = r * r
        if dist2 >= rr { return nil }

        if dist2 > eps {
            let dist = sqrt(dist2)
            let n = d / dist
            return PenHit(normal: n, penetration: (r - dist))
        } else {
            // Inside: pick nearest face normal.
            let n = aabbOutNormal(pointInside: p, aabb: aabb)
            return PenHit(normal: n, penetration: r)
        }
    }

    private static func aabbOutNormal(pointInside p: SIMD3<Float>, aabb: PhysicsAABB) -> SIMD3<Float> {
        let dxMin = p.x - aabb.min.x
        let dxMax = aabb.max.x - p.x
        let dyMin = p.y - aabb.min.y
        let dyMax = aabb.max.y - p.y
        let dzMin = p.z - aabb.min.z
        let dzMax = aabb.max.z - p.z

        var best = dxMin
        var n = SIMD3<Float>(-1, 0, 0)
        func consider(_ d: Float, _ nn: SIMD3<Float>) {
            if d < best { best = d; n = nn }
        }
        consider(dxMax, SIMD3<Float>( 1, 0, 0))
        consider(dyMin, SIMD3<Float>( 0,-1, 0))
        consider(dyMax, SIMD3<Float>( 0, 1, 0))
        consider(dzMin, SIMD3<Float>( 0, 0,-1))
        consider(dzMax, SIMD3<Float>( 0, 0, 1))
        return simd_normalize(n)
    }

    // MARK: - Static colliders helper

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

@inline(__always)
private func clamp(_ v: SIMD3<Float>, _ lo: SIMD3<Float>, _ hi: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3<Float>(
        max(lo.x, min(hi.x, v.x)),
        max(lo.y, min(hi.y, v.y)),
        max(lo.z, min(hi.z, v.z))
    )
}

