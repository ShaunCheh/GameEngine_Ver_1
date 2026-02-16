import simd

/// Third-person character controller:
/// - Maps WASD move input to horizontal velocity on world XY, using a camera heading basis.\n
/// - Maps Space edge to an upward jump impulse (when grounded).\n
/// - Uses simple acceleration + friction (no forces, no mass).
struct ThirdPersonCharacterController {
    var maxSpeedUnitsPerSec: Float = 2.5
    var accelUnitsPerSec2: Float = 12.0
    var frictionUnitsPerSec2: Float = 10.0

    var jumpSpeedUnitsPerSec: Float = 5.0

    /// Optional: air control scaling (0..1). 1 = same as ground.
    var airControl: Float = 0.35

    mutating func step(
        body: inout PhysicsSphereBody,
        moveInput: SIMD2<Float>,
        basisRightXY: SIMD3<Float>,
        basisForwardXY: SIMD3<Float>,
        jumpPressedEdge: Bool,
        dt: Float
    ) {
        let eps: Float = 1e-10
        if dt <= 0 { return }

        // Jump (edge-trigger, only when grounded).
        if jumpPressedEdge, body.isGrounded {
            body.velocity.z = jumpSpeedUnitsPerSec
            body.isGrounded = false
        }

        // Horizontal movement target direction.
        var desiredDir = basisRightXY * moveInput.x + basisForwardXY * moveInput.y
        desiredDir.z = 0
        let desiredLen2 = simd_length_squared(desiredDir)
        let hasInput = desiredLen2 > eps

        // Current horizontal velocity.
        var v = body.velocity
        let vHoriz = SIMD3<Float>(v.x, v.y, 0)

        if hasInput {
            desiredDir /= sqrt(desiredLen2)
            let desiredVel = desiredDir * maxSpeedUnitsPerSec

            // Accelerate towards desiredVel (cap by accel*dt).
            let dv = desiredVel - vHoriz
            let dvLen2 = simd_length_squared(dv)
            if dvLen2 > eps {
                let dvLen = sqrt(dvLen2)
                let ctrl = body.isGrounded ? 1.0 as Float : airControl
                let maxDv = accelUnitsPerSec2 * ctrl * dt
                let applied = (dvLen <= maxDv) ? dv : (dv / dvLen) * maxDv
                v.x += applied.x
                v.y += applied.y
            }
        } else {
            // No input: friction on horizontal only (grounded) to reduce sliding.
            if body.isGrounded {
                let speed2 = simd_length_squared(vHoriz)
                if speed2 > eps {
                    let speed = sqrt(speed2)
                    let drop = frictionUnitsPerSec2 * dt
                    let newSpeed = max(0, speed - drop)
                    if newSpeed <= eps {
                        v.x = 0
                        v.y = 0
                    } else {
                        let scale = newSpeed / speed
                        v.x *= scale
                        v.y *= scale
                    }
                }
            }
        }

        body.velocity = v
    }
}

