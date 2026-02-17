import simd

/// Static collider component (world space).
///
/// Phase 1 goal:
/// - Move scene-local `PhysicsStaticCollider` lists into World data.
struct StaticColliderComponent: Equatable {
    var collider: PhysicsStaticCollider

    init(_ collider: PhysicsStaticCollider) {
        self.collider = collider
    }
}

/// Dynamic sphere body component.
///
/// Phase 1 goal:
/// - Define the data shape in World (stepping + transform write-back comes in later phases).
struct SphereBodyComponent: Equatable {
    var body: PhysicsSphereBody

    init(_ body: PhysicsSphereBody) {
        self.body = body
    }
}

/// Physics component storage + system outputs.
struct PhysicsStore {
    // Components
    var staticColliders: [EntityId: StaticColliderComponent] = [:]
    var sphereBodies: [EntityId: SphereBodyComponent] = [:]

    // System output: stable ordered list of static colliders (world.entities order).
    var staticCollidersOrdered: [PhysicsStaticCollider] = []
}

