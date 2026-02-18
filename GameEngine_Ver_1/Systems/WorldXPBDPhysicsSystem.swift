import simd

/// World XPBD physics system (Phase 1: rigid bodies prototype).
///
/// Current scope:
/// - Linear-only capsule bodies (Z-up capsules): gravity + integrate + positional projection contacts
/// - Contacts against static colliders: groundZ0 + AABB
/// - Writes back `world.transforms[entity].position`
///
/// Notes:
/// - Phase 2 adds: angular integration + ball-socket joint constraints (XPBD).
enum WorldXPBDPhysicsSystem {
    static func step(world: inout World, dt: Float) {
        if dt <= 0 { return }

        // Fast-path: if gravity is zero and everything is already at rest, skip expensive joint solving.
        // This is especially important when ragdoll is enabled but gravity is intentionally disabled for debugging.
        do {
            let g2 = simd_length_squared(world.physics.xpbdGravity)
            if g2 < 1e-10, !world.physics.capsuleBodies.isEmpty {
                var anyMoving = false
                for (_, comp) in world.physics.capsuleBodies {
                    let b = comp.body
                    if b.invMass <= 0 && b.invInertia <= 0 { continue }
                    let v2 = simd_length_squared(b.velocity) + simd_length_squared(b.angularVelocity)
                    if v2 > 1e-10 {
                        anyMoving = true
                        break
                    }
                }
                if !anyMoving {
                    world.physics.xpbdAccumulator = 0
                    return
                }
            }
        }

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
            if b.invMass > 0 {
                b.velocity += world.physics.xpbdGravity * dt
            }

            let prevPos = b.position
            b.position += b.velocity * dt

            let prevRot = b.rotation
            b.rotation = integrateOrientation(b.rotation, omega: b.angularVelocity, dt: dt)

            // Solve contacts by positional projection.
            if b.invMass > 0 {
                solveStaticContacts(body: &b, colliders: world.physics.staticCollidersOrdered.isEmpty
                                    ? buildStaticCollidersOrdered(world: world)
                                    : world.physics.staticCollidersOrdered)
            }

            // Update velocity from position delta (post-projection).
            b.velocity = (b.position - prevPos) / dt
            b.angularVelocity = angularVelocity(from: prevRot, to: b.rotation, dt: dt)

            comp.body = b
            world.physics.capsuleBodies[id] = comp

            // Write back to transform.
            var t = world.transforms[id] ?? .identity
            t.position = b.position
            t.rotation = b.rotation
            world.transforms[id] = t
        }

        // Phase 2: solve joints (XPBD ball-socket) with a few iterations.
        solveBallSocketJoints(world: &world, dt: dt, iterations: world.physics.xpbdJointIterations)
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

    // MARK: - Joints (Phase 2)

    private static func solveBallSocketJoints(world: inout World, dt: Float, iterations: Int) {
        let iters = max(0, iterations)
        if iters == 0 || world.physics.xpbdBallSocketJoints.isEmpty { return }

        // Reset lambdas each substep (no warm-start yet).
        for (jid, var j) in world.physics.xpbdBallSocketJoints {
            j.lambda = .zero
            world.physics.xpbdBallSocketJoints[jid] = j
        }

        // Stable order: sort joint entity ids once per substep.
        let keys = world.physics.xpbdBallSocketJoints.keys.sorted { $0.raw < $1.raw }
        for _ in 0..<iters {
            for jid in keys {
                guard var joint = world.physics.xpbdBallSocketJoints[jid] else { continue }
                applyBallSocket(joint: &joint, world: &world, dt: dt)
                world.physics.xpbdBallSocketJoints[jid] = joint
            }
        }
    }

    private static func applyBallSocket(joint: inout XPBDBallSocketJointComponent, world: inout World, dt: Float) {
        let eps: Float = 1e-10
        guard var a = world.physics.capsuleBodies[joint.bodyA]?.body else { return }
        guard var b = world.physics.capsuleBodies[joint.bodyB]?.body else { return }

        // If both bodies are effectively kinematic, constraint can't change anything.
        if a.invMass <= 0, a.invInertia <= 0, b.invMass <= 0, b.invInertia <= 0 {
            return
        }

        // World anchors.
        let rA = a.rotation.act(joint.anchorALocal)
        let rB = b.rotation.act(joint.anchorBLocal)
        let pA = a.position + rA
        let pB = b.position + rB
        let C = pB - pA // want zero

        // XPBD alpha.
        let alpha = max(0, joint.compliance) / (dt * dt)

        // Solve 3 scalar constraints sequentially (x,y,z).
        let axes = [SIMD3<Float>(1,0,0), SIMD3<Float>(0,1,0), SIMD3<Float>(0,0,1)]
        var lambda = joint.lambda
        for k in 0..<3 {
            let n = axes[k]
            let c = simd_dot(C, n)
            if abs(c) <= eps { continue }

            let rAxn = simd_cross(rA, n)
            let rBxn = simd_cross(rB, n)

            let w = a.invMass + b.invMass
                + a.invInertia * simd_length_squared(rAxn)
                + b.invInertia * simd_length_squared(rBxn)

            if w <= eps { continue }

            let dl = (-c - alpha * lambda[k]) / (w + alpha)
            lambda[k] += dl

            // Position corrections.
            a.position += (-a.invMass) * dl * n
            b.position += ( b.invMass) * dl * n

            // Angular corrections (isotropic inertia approximation).
            let dThetaA = (-a.invInertia) * dl * rAxn
            let dThetaB = ( b.invInertia) * dl * rBxn
            a.rotation = applyDeltaTheta(a.rotation, dThetaA)
            b.rotation = applyDeltaTheta(b.rotation, dThetaB)
        }

        joint.lambda = lambda

        // Write back bodies + transforms (positions/rotations were adjusted).
        world.physics.capsuleBodies[joint.bodyA]?.body = a
        world.physics.capsuleBodies[joint.bodyB]?.body = b

        var ta = world.transforms[joint.bodyA] ?? .identity
        ta.position = a.position
        ta.rotation = a.rotation
        world.transforms[joint.bodyA] = ta

        var tb = world.transforms[joint.bodyB] ?? .identity
        tb.position = b.position
        tb.rotation = b.rotation
        world.transforms[joint.bodyB] = tb
    }

    private static func applyDeltaTheta(_ q: simd_quatf, _ dTheta: SIMD3<Float>) -> simd_quatf {
        // Small-angle quaternion: dq ≈ [0.5*dTheta, 1]
        let dq = simd_quatf(ix: 0.5 * dTheta.x, iy: 0.5 * dTheta.y, iz: 0.5 * dTheta.z, r: 1.0)
        return simd_normalize(dq * q)
    }

    private static func integrateOrientation(_ q: simd_quatf, omega: SIMD3<Float>, dt: Float) -> simd_quatf {
        let w2 = simd_length_squared(omega)
        if w2 < 1e-12 { return q }
        let w = sqrt(w2)
        let axis = omega / w
        let dq = simd_quatf(angle: w * dt, axis: axis)
        return simd_normalize(dq * q)
    }

    private static func angularVelocity(from q0: simd_quatf, to q1: simd_quatf, dt: Float) -> SIMD3<Float> {
        if dt <= 0 { return .zero }
        let dq = simd_normalize(q1 * simd_inverse(q0))
        let v = SIMD3<Float>(dq.imag.x, dq.imag.y, dq.imag.z)
        let sinHalf = simd_length(v)
        if sinHalf < 1e-8 { return .zero }
        let axis = v / sinHalf
        let angle = 2.0 * atan2(sinHalf, dq.real)
        return axis * (angle / dt)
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

