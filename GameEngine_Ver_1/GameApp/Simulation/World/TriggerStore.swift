import simd

/// Trigger volume component (world space).
///
/// Design:
/// - This is intentionally separate from physics colliders so triggers never affect blocking/contacts.
/// - Volumes are world-space AABBs for v1. (We can upgrade to OBB/capsules later.)
struct TriggerVolumeComponent: Equatable {
    var aabbWorld: PhysicsAABB
    /// When the character point-to-AABB distance <= nearDistance AND not inside the volume, we consider it "near".
    var nearDistance: Float
    var nearTextTopHud: String
    var enterTextTopHud: String
    /// Higher priority wins when multiple triggers are active.
    var priority: Int

    init(
        aabbWorld: PhysicsAABB,
        nearDistance: Float = 1.2,
        nearTextTopHud: String,
        enterTextTopHud: String,
        priority: Int = 0
    ) {
        self.aabbWorld = aabbWorld
        self.nearDistance = nearDistance
        self.nearTextTopHud = nearTextTopHud
        self.enterTextTopHud = enterTextTopHud
        self.priority = priority
    }
}

struct TriggerState: Equatable {
    var isNear: Bool
    var isInside: Bool

    init(isNear: Bool = false, isInside: Bool = false) {
        self.isNear = isNear
        self.isInside = isInside
    }
}

/// Trigger component storage + per-frame state.
struct TriggerStore {
    var volumes: [EntityId: TriggerVolumeComponent] = [:]
    var states: [EntityId: TriggerState] = [:]
}

