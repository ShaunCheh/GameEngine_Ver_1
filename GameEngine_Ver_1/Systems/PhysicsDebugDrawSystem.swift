import simd

/// Debug-draw helpers for physics colliders stored in World.
///
/// Phase 2 goal:
/// - Make static colliders visible (AABB wireframes) using the existing debug line pipeline.
enum PhysicsDebugDrawSystem {
    struct Config: Equatable {
        var enabled: Bool = true
        var aabbColor: SIMD3<Float> = SIMD3<Float>(0.85, 0.25, 0.25)
        var depthMode: RenderLineDepthMode = .depthTest
    }

    static func step(world: inout World, config: Config = .init()) {
        guard config.enabled else { return }

        var verts: [RenderLineVertex] = []
        // 12 edges * 2 vertices per edge per AABB (upper bound).
        verts.reserveCapacity(world.physics.staticColliders.count * 24)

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
}

