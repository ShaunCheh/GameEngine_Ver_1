import simd

/// Trigger evaluation system (v1).
///
/// Rules:
/// - "Inside" (enter) has higher precedence than "Near".
/// - If multiple triggers are active, higher `priority` wins; ties break by stable `world.entities` order.
enum TriggerSystem {
    static func step(world: inout World, characterEntity: EntityId) -> String? {
        guard let t = world.transforms[characterEntity] else { return nil }
        let p = t.position

        var bestEnter: (priority: Int, order: Int, text: String)? = nil
        var bestNear: (priority: Int, order: Int, text: String)? = nil

        for (order, id) in world.entities.enumerated() {
            guard let vol = world.triggers.volumes[id] else { continue }

            let aabb = vol.aabbWorld
            let inside = isPointInsideAABB(p, aabb)
            let near: Bool = {
                if inside { return false }
                let dist2 = pointAABBDistanceSquared(p, aabb)
                let r = max(0, vol.nearDistance)
                return dist2 <= (r * r)
            }()

            world.triggers.states[id] = TriggerState(isNear: near, isInside: inside)

            if inside {
                let cand = (priority: vol.priority, order: order, text: vol.enterTextTopHud)
                if isBetter(cand, bestEnter) { bestEnter = cand }
            } else if near {
                let cand = (priority: vol.priority, order: order, text: vol.nearTextTopHud)
                if isBetter(cand, bestNear) { bestNear = cand }
            }
        }

        if let e = bestEnter, !e.text.isEmpty { return e.text }
        if let n = bestNear, !n.text.isEmpty { return n.text }
        return nil
    }

    private static func isBetter(_ cand: (priority: Int, order: Int, text: String),
                                 _ best: (priority: Int, order: Int, text: String)?) -> Bool {
        guard let best else { return true }
        if cand.priority != best.priority { return cand.priority > best.priority }
        return cand.order < best.order
    }

    @inline(__always)
    private static func isPointInsideAABB(_ p: SIMD3<Float>, _ aabb: PhysicsAABB) -> Bool {
        (p.x >= aabb.min.x && p.x <= aabb.max.x)
        && (p.y >= aabb.min.y && p.y <= aabb.max.y)
        && (p.z >= aabb.min.z && p.z <= aabb.max.z)
    }

    /// Squared distance from a point to the surface/volume of an AABB (0 when inside).
    @inline(__always)
    private static func pointAABBDistanceSquared(_ p: SIMD3<Float>, _ aabb: PhysicsAABB) -> Float {
        let dx = max(max(aabb.min.x - p.x, 0), p.x - aabb.max.x)
        let dy = max(max(aabb.min.y - p.y, 0), p.y - aabb.max.y)
        let dz = max(max(aabb.min.z - p.z, 0), p.z - aabb.max.z)
        return dx * dx + dy * dy + dz * dz
    }
}

