import simd

/// Debug-draw helpers for physics colliders stored in World.
///
/// Phase 2 goal:
/// - Make static colliders visible (AABB wireframes) using the existing debug line pipeline.
enum PhysicsDebugDrawSystem {
    struct Config: Equatable {
        var enabled: Bool = true
        var aabbColor: SIMD3<Float> = SIMD3<Float>(0.85, 0.25, 0.25)
        var dynamicSphereEnabled: Bool = true
        var dynamicCapsuleEnabled: Bool = true
        var jointsEnabled: Bool = true
        /// Color for joint anchor debug.
        var jointColor: SIMD3<Float> = SIMD3<Float>(0.95, 0.35, 0.15)
        /// World-space size for joint markers.
        var jointMarkerSize: Float = 0.05
        var capsuleColorGrounded: SIMD3<Float> = SIMD3<Float>(0.25, 0.85, 0.85)
        var capsuleColorAir: SIMD3<Float> = SIMD3<Float>(0.85, 0.35, 0.85)
        var sphereColorGrounded: SIMD3<Float> = SIMD3<Float>(0.2, 0.85, 0.2)
        var sphereColorAir: SIMD3<Float> = SIMD3<Float>(0.9, 0.75, 0.2)
        var velocityEnabled: Bool = true
        var velocityColor: SIMD3<Float> = SIMD3<Float>(0.2, 0.6, 1.0)
        /// World units per (unit velocity) for drawing vectors.
        var velocityScale: Float = 0.15
        /// Segments per great-circle when drawing sphere wireframes.
        var sphereSegments: Int = 24
        var depthMode: RenderLineDepthMode = .depthTest
    }

    static func step(world: inout World, config: Config = .init()) {
        guard config.enabled else { return }

        var verts: [RenderLineVertex] = []
        // Reserve roughly:
        // - AABB: 12 edges * 2 verts
        // - Sphere: 3 circles * segments * 2 verts
        verts.reserveCapacity(world.physics.staticColliders.count * 24
                              + world.physics.sphereBodies.count * max(0, config.sphereSegments) * 6
                              + world.physics.capsuleBodies.count * max(0, config.sphereSegments) * 10)

        for id in world.entities {
            guard let sc = world.physics.staticColliders[id]?.collider else { continue }
            switch sc {
            case .groundZ0:
                // Ground is already implied by the world XY grid; skip drawing a separate plane here.
                continue
            case .aabb(let aabb):
                appendAABBWireframe(aabb: aabb, color: config.aabbColor, out: &verts)
            }
        }

        if config.dynamicSphereEnabled {
            for id in world.entities {
                guard let sb = world.physics.sphereBodies[id]?.body else { continue }
                let c = sb.isGrounded ? config.sphereColorGrounded : config.sphereColorAir
                appendSphereWireframe(center: sb.position,
                                      radius: sb.radius,
                                      color: c,
                                      segments: config.sphereSegments,
                                      out: &verts)

                if config.velocityEnabled {
                    let v = sb.velocity
                    let end = sb.position + v * config.velocityScale
                    verts.append(RenderLineVertex(positionWorld: sb.position, color: config.velocityColor))
                    verts.append(RenderLineVertex(positionWorld: end, color: config.velocityColor))
                }
            }
        }

        if config.dynamicCapsuleEnabled {
            for id in world.entities {
                guard let cb = world.physics.capsuleBodies[id]?.body else { continue }
                let c = cb.isGrounded ? config.capsuleColorGrounded : config.capsuleColorAir
                appendCapsuleWireframe(center: cb.position,
                                       rotation: cb.rotation,
                                       radius: cb.radius,
                                       halfHeight: cb.halfHeight,
                                       color: c,
                                       segments: config.sphereSegments,
                                       out: &verts)

                if config.velocityEnabled {
                    let v = cb.velocity
                    let end = cb.position + v * config.velocityScale
                    verts.append(RenderLineVertex(positionWorld: cb.position, color: config.velocityColor))
                    verts.append(RenderLineVertex(positionWorld: end, color: config.velocityColor))
                }
            }
        }

        if config.jointsEnabled, !world.physics.xpbdBallSocketJoints.isEmpty {
            for (_, j) in world.physics.xpbdBallSocketJoints {
                guard let a = world.physics.capsuleBodies[j.bodyA]?.body else { continue }
                guard let b = world.physics.capsuleBodies[j.bodyB]?.body else { continue }
                let pA = a.position + a.rotation.act(j.anchorALocal)
                let pB = b.position + b.rotation.act(j.anchorBLocal)

                // Line between anchors (should be ~0 length when satisfied).
                verts.append(RenderLineVertex(positionWorld: pA, color: config.jointColor))
                verts.append(RenderLineVertex(positionWorld: pB, color: config.jointColor))

                // Small cross at the midpoint for visibility.
                let mid = (pA + pB) * 0.5
                appendCross(center: mid, size: config.jointMarkerSize, color: config.jointColor, out: &verts)
            }
        }

        guard !verts.isEmpty else { return }
        world.debugDraw.lineBatches.append(RenderLineBatch(vertices: verts, depthMode: config.depthMode))
    }

    private static func appendAABBWireframe(
        aabb: PhysicsAABB,
        color: SIMD3<Float>,
        out: inout [RenderLineVertex]
    ) {
        let mn = aabb.min
        let mx = aabb.max

        // 8 corners
        let p000 = SIMD3<Float>(mn.x, mn.y, mn.z)
        let p100 = SIMD3<Float>(mx.x, mn.y, mn.z)
        let p110 = SIMD3<Float>(mx.x, mx.y, mn.z)
        let p010 = SIMD3<Float>(mn.x, mx.y, mn.z)

        let p001 = SIMD3<Float>(mn.x, mn.y, mx.z)
        let p101 = SIMD3<Float>(mx.x, mn.y, mx.z)
        let p111 = SIMD3<Float>(mx.x, mx.y, mx.z)
        let p011 = SIMD3<Float>(mn.x, mx.y, mx.z)

        @inline(__always)
        func addLine(_ a: SIMD3<Float>, _ b: SIMD3<Float>) {
            out.append(RenderLineVertex(positionWorld: a, color: color))
            out.append(RenderLineVertex(positionWorld: b, color: color))
        }

        // Bottom face (z=min)
        addLine(p000, p100)
        addLine(p100, p110)
        addLine(p110, p010)
        addLine(p010, p000)

        // Top face (z=max)
        addLine(p001, p101)
        addLine(p101, p111)
        addLine(p111, p011)
        addLine(p011, p001)

        // Vertical edges
        addLine(p000, p001)
        addLine(p100, p101)
        addLine(p110, p111)
        addLine(p010, p011)
    }

    private static func appendSphereWireframe(
        center: SIMD3<Float>,
        radius: Float,
        color: SIMD3<Float>,
        segments: Int,
        out: inout [RenderLineVertex]
    ) {
        let n = max(6, segments)
        let r = max(0, radius)
        if r <= 0 { return }

        func addCircle(axisA: SIMD3<Float>, axisB: SIMD3<Float>) {
            var prev = center + axisA * r
            for i in 1...n {
                let t = Float(i) / Float(n) * (2 * .pi)
                let p = center + (cos(t) * axisA + sin(t) * axisB) * r
                out.append(RenderLineVertex(positionWorld: prev, color: color))
                out.append(RenderLineVertex(positionWorld: p, color: color))
                prev = p
            }
        }

        // 3 great circles: XY, XZ, YZ
        addCircle(axisA: SIMD3<Float>(1, 0, 0), axisB: SIMD3<Float>(0, 1, 0))
        addCircle(axisA: SIMD3<Float>(1, 0, 0), axisB: SIMD3<Float>(0, 0, 1))
        addCircle(axisA: SIMD3<Float>(0, 1, 0), axisB: SIMD3<Float>(0, 0, 1))
    }

    private static func appendCapsuleWireframe(
        center: SIMD3<Float>,
        rotation: simd_quatf,
        radius: Float,
        halfHeight: Float,
        color: SIMD3<Float>,
        segments: Int,
        out: inout [RenderLineVertex]
    ) {
        let r = max(0, radius)
        let hh = max(0, halfHeight)
        if r <= 0 { return }

        // End-sphere centers (oriented capsule; local +Z is capsule axis).
        let axis = simd_normalize(rotation.act(SIMD3<Float>(0, 0, 1)))
        let bot = center - axis * hh
        let top = center + axis * hh

        // Draw end spheres as wireframes (3 circles each).
        appendSphereWireframe(center: bot, radius: r, color: color, segments: segments, out: &out)
        appendSphereWireframe(center: top, radius: r, color: color, segments: segments, out: &out)

        // Connect with 4 lines around the hull (choose an orthonormal basis around axis).
        let fallback = abs(axis.z) < 0.99 ? SIMD3<Float>(0, 0, 1) : SIMD3<Float>(1, 0, 0)
        let u = simd_normalize(simd_cross(fallback, axis))
        let v = simd_normalize(simd_cross(axis, u))

        let p1 = bot + u * r
        let p2 = top + u * r
        let p3 = bot - u * r
        let p4 = top - u * r
        let p5 = bot + v * r
        let p6 = top + v * r
        let p7 = bot - v * r
        let p8 = top - v * r

        out.append(RenderLineVertex(positionWorld: p1, color: color))
        out.append(RenderLineVertex(positionWorld: p2, color: color))
        out.append(RenderLineVertex(positionWorld: p3, color: color))
        out.append(RenderLineVertex(positionWorld: p4, color: color))
        out.append(RenderLineVertex(positionWorld: p5, color: color))
        out.append(RenderLineVertex(positionWorld: p6, color: color))
        out.append(RenderLineVertex(positionWorld: p7, color: color))
        out.append(RenderLineVertex(positionWorld: p8, color: color))
    }

    private static func appendCross(
        center: SIMD3<Float>,
        size: Float,
        color: SIMD3<Float>,
        out: inout [RenderLineVertex]
    ) {
        let s = max(0, size)
        if s <= 0 { return }
        let ax = SIMD3<Float>(s, 0, 0)
        let ay = SIMD3<Float>(0, s, 0)
        let az = SIMD3<Float>(0, 0, s)

        out.append(RenderLineVertex(positionWorld: center - ax, color: color))
        out.append(RenderLineVertex(positionWorld: center + ax, color: color))
        out.append(RenderLineVertex(positionWorld: center - ay, color: color))
        out.append(RenderLineVertex(positionWorld: center + ay, color: color))
        out.append(RenderLineVertex(positionWorld: center - az, color: color))
        out.append(RenderLineVertex(positionWorld: center + az, color: color))
    }
}

