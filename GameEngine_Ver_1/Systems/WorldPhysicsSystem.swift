/// World physics system (Phase 1 stub).
///
/// Phase 1 goal:
/// - Build `PhysicsWorld.staticColliders` list deterministically from World components.
/// - Keep the existing solver (`PhysicsWorld.step`) unchanged.
enum WorldPhysicsSystem {
    /// Rebuild ordered static collider list from `world.physics.staticColliders`.
    ///
    /// Ordering:
    /// - Stable by `world.entities` creation order.
    static func step(world: inout World) {
        var out: [PhysicsStaticCollider] = []
        out.reserveCapacity(world.physics.staticColliders.count)

        for id in world.entities {
            guard let c = world.physics.staticColliders[id]?.collider else { continue }
            out.append(c)
        }

        world.physics.staticCollidersOrdered = out
    }
}

