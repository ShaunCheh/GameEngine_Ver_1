import simd

/// Minimal controller for `CollisionProxyCharacterComponent` (COL proxy collision body).
///
/// This intentionally mirrors the feel of the existing third-person controller at a high level:
/// - WASD sets a desired planar velocity in world space
/// - Jump applies an instantaneous vertical velocity when grounded
enum ProxyCharacterControllerSystem {
    struct Config: Equatable {
        var moveSpeed: Float = 2.4
        var accel: Float = 28.0
        var airAccel: Float = 8.0
        var dampingNoInput: Float = 18.0
        var jumpSpeed: Float = 4.6
    }

    static func step(
        world: inout World,
        entity: EntityId,
        moveInput: SIMD2<Float>,
        basisRightXY: SIMD3<Float>,
        basisForwardXY: SIMD3<Float>,
        jumpPressedEdge: Bool,
        dt: Float,
        config: Config = .init()
    ) {
        if dt <= 0 { return }
        guard var comp = world.physics.collisionProxyCharacters[entity] else { return }

        // Desired planar velocity.
        var wishDir = basisRightXY * moveInput.x + basisForwardXY * moveInput.y
        let wishLen2 = simd_length_squared(wishDir)
        if wishLen2 > 1e-10 {
            wishDir /= sqrt(wishLen2)
        } else {
            wishDir = .zero
        }

        let wishVelXY = wishDir * config.moveSpeed

        var v = comp.velocity
        let vXY = SIMD2<Float>(v.x, v.y)
        let wishXY = SIMD2<Float>(wishVelXY.x, wishVelXY.y)

        let a = comp.isGrounded ? config.accel : config.airAccel
        let maxDelta = a * dt
        let dv = wishXY - vXY
        let dvLen = simd_length(dv)
        let dvClamped = (dvLen > maxDelta && dvLen > 1e-10) ? (dv * (maxDelta / dvLen)) : dv

        v.x += dvClamped.x
        v.y += dvClamped.y

        // Extra damping when no input (helps come to rest).
        if wishLen2 <= 1e-10 {
            let damp = max(0, 1.0 - config.dampingNoInput * dt)
            v.x *= damp
            v.y *= damp
        }

        // Jump.
        if jumpPressedEdge && comp.isGrounded {
            v.z = config.jumpSpeed
            comp.isGrounded = false
        }

        comp.velocity = v
        world.physics.collisionProxyCharacters[entity] = comp
    }
}

