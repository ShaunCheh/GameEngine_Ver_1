import simd

/// Third-person controller component.
///
/// Phase 4 goal:
/// - Move third-person controller state out of `Nier2BScene` into World.
/// - Own input edge state (jump pressed edge) in component storage, so scenes don't track `prevPressedKeys` for gameplay.
struct ThirdPersonControllerComponent {
    /// The actual controller logic/config (accel, friction, jump speed, etc.).
    var controller: ThirdPersonCharacterController = .init()

    /// Previous frame pressed keys (for edge-triggered actions like jump).
    ///
    /// Stored as Int to avoid coupling World stores to `InputSystem` types.
    var prevPressedKeys: Set<Int> = []

    var enabled: Bool = true

    init(
        controller: ThirdPersonCharacterController = .init(),
        prevPressedKeys: Set<Int> = [],
        enabled: Bool = true
    ) {
        self.controller = controller
        self.prevPressedKeys = prevPressedKeys
        self.enabled = enabled
    }
}

