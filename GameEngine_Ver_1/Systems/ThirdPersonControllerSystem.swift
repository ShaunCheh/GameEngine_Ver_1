import simd

/// Third-person controller system: input intent -> body velocity (jump edge included).
///
/// Phase 4 goal:
/// - Reuse `ThirdPersonCharacterController.step(...)`
/// - Keep edge-triggered input state in World (`ThirdPersonControllerComponent.prevPressedKeys`)
/// - Only modifies `SphereBodyComponent.body.velocity` (and grounded jump impulse via the controller)
enum ThirdPersonControllerSystem {
    struct Intent: Equatable {
        var moveInput: SIMD2<Float> = .zero
        var jumpPressedEdge: Bool = false
    }

    /// Compute per-frame intent from `InputSnapshot`, with jump edge detection stored in World.
    static func computeIntent(world: inout World, input: InputSystem.InputSnapshot, entity: EntityId) -> Intent {
        var c = world.physics.thirdPersonControllers[entity] ?? ThirdPersonControllerComponent()
        defer { world.physics.thirdPersonControllers[entity] = c }

        guard c.enabled else {
            // Still update input history so re-enabling does not trigger a spurious edge.
            c.prevPressedKeys = input.pressedKeys
            return .init()
        }

        var move = SIMD2<Float>(0, 0)
        var jumpEdge = false

        // Engine key codes:
        // - We intentionally keep these aligned with typical macOS hardware key codes for convenience.
        // - VirtualControlsSystem (iOS) also synthesizes these codes.
        let kA = 0, kS = 1, kD = 2, kW = 13
        if input.pressedKeys.contains(kD) { move.x += 1 }
        if input.pressedKeys.contains(kA) { move.x -= 1 }
        if input.pressedKeys.contains(kW) { move.y += 1 }
        if input.pressedKeys.contains(kS) { move.y -= 1 }

        let kSpace = 49
        jumpEdge = input.pressedKeys.contains(kSpace) && !c.prevPressedKeys.contains(kSpace)

        // Update history after computing edges.
        c.prevPressedKeys = input.pressedKeys

        return Intent(moveInput: move, jumpPressedEdge: jumpEdge)
    }

    /// Apply controller step to a single character body component.
    ///
    /// - Important: Callers typically run this in a fixed-step loop, and pass `jumpPressedEdge`
    ///   only once (first sub-step) to match edge-triggered semantics.
    static func step(
        world: inout World,
        entity: EntityId,
        moveInput: SIMD2<Float>,
        basisRightXY: SIMD3<Float>,
        basisForwardXY: SIMD3<Float>,
        jumpPressedEdge: Bool,
        dt: Float
    ) {
        if dt <= 0 { return }

        guard var c = world.physics.thirdPersonControllers[entity], c.enabled else { return }
        guard var sb = world.physics.sphereBodies[entity] else { return }

        c.controller.step(
            body: &sb.body,
            moveInput: moveInput,
            basisRightXY: basisRightXY,
            basisForwardXY: basisForwardXY,
            jumpPressedEdge: jumpPressedEdge,
            dt: dt
        )

        world.physics.thirdPersonControllers[entity] = c
        world.physics.sphereBodies[entity] = sb
    }

    /// Sync input history to avoid spurious edges on mode switches.
    static func syncPrevPressedKeys(world: inout World, entity: EntityId, pressedKeys: Set<InputSystem.KeyCode>) {
        var c = world.physics.thirdPersonControllers[entity] ?? ThirdPersonControllerComponent()
        c.prevPressedKeys = pressedKeys
        world.physics.thirdPersonControllers[entity] = c
    }
}

