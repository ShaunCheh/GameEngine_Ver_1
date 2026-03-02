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

    /// Step all dynamic sphere bodies in `world.physics.sphereBodies` and write back positions to `world.transforms`.
    ///
    /// Notes:
    /// - This keeps the existing solver (`PhysicsWorld.step`) unchanged.
    /// - Callers typically run this in a fixed-step loop (e.g. 120 Hz) for stable feel.
    static func stepDynamicSphereBodies(world: inout World, dt: Float) {
        if dt <= 0 { return }

        // Phase 5: clear per-step events.
        world.physics.groundedEvents.removeAll(keepingCapacity: true)

        // Use the World's solver as the single source of truth to avoid overlapping `inout` accesses.
        // (Passing both `&world` and `&world.physics.solver` into the same call violates Swift's exclusivity rules.)
        var physicsWorld = world.physics.solver

        // Ensure the solver has the latest static colliders.
        if world.physics.staticCollidersOrdered.isEmpty, !world.physics.staticColliders.isEmpty {
            step(world: &world)
        }
        if !world.physics.staticCollidersOrdered.isEmpty {
            physicsWorld.staticColliders = world.physics.staticCollidersOrdered
        }

        for id in world.entities {
            guard var comp = world.physics.sphereBodies[id] else { continue }

            let prevGrounded = world.physics.groundedPrev[id] ?? comp.body.isGrounded

            physicsWorld.step(body: &comp.body, dt: dt)

            // Write back component.
            world.physics.sphereBodies[id] = comp

            // Write back transform position (single source of truth for rendering).
            var t = world.transforms[id] ?? .identity
            t.position = comp.body.position
            world.transforms[id] = t

            // Phase 5: emit grounded state transitions.
            if comp.body.isGrounded != prevGrounded {
                world.physics.groundedEvents.append(.init(entity: id, isGrounded: comp.body.isGrounded))
            }
            world.physics.groundedPrev[id] = comp.body.isGrounded
        }

        // Write back solver state.
        world.physics.solver = physicsWorld
    }
}

