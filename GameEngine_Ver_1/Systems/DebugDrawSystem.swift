import simd

/// Generates renderer-ready debug line batches from World debug-draw components.
enum DebugDrawSystem {
    static func step(world: inout World) {
        var out: [RenderLineBatch] = []

        // Deterministic order: gather by entity creation order.
        for id in world.entities {
            if let grid = world.debugDraw.grids[id], grid.enabled {
                if let batch = makeWorldXYGridBatch(grid: grid) {
                    out.append(batch)
                }
            }
        }

        world.debugDraw.lineBatches = out
    }

    private static func makeWorldXYGridBatch(grid: GridComponent) -> RenderLineBatch? {
        let halfExtent = grid.halfExtent
        let spacing = grid.spacing
        if halfExtent <= 0 || spacing <= 0 { return nil }

        let steps = Int((halfExtent / spacing).rounded(.down))

        // 2 sets (X-parallel + Y-parallel) for each step, inclusive ends.
        let lineCount = (steps * 2 + 1) * 2
        var verts: [RenderLineVertex] = []
        verts.reserveCapacity(lineCount * 2)

        @inline(__always)
        func addLine(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
            verts.append(RenderLineVertex(positionWorld: a, color: c))
            verts.append(RenderLineVertex(positionWorld: b, color: c))
        }

        let z = grid.zOffset
        for i in (-steps)...steps {
            let v = Float(i) * spacing
            let isMajor = (grid.majorEvery > 0) && (i % grid.majorEvery == 0)
            let c = isMajor ? grid.majorColor : grid.minorColor

            // Lines parallel to X axis (vary Y).
            addLine(SIMD3<Float>(-halfExtent, v, z), SIMD3<Float>(halfExtent, v, z), c)
            // Lines parallel to Y axis (vary X).
            addLine(SIMD3<Float>(v, -halfExtent, z), SIMD3<Float>(v, halfExtent, z), c)
        }

        return RenderLineBatch(vertices: verts, depthMode: grid.depthMode)
    }
}

