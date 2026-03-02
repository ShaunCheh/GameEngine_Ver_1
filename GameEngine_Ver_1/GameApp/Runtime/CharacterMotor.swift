import simd

/// Minimal character / entity motor for Scheme 3 (third-person style movement).
///
/// Responsibilities:
/// - Convert a 2D move input (x=right, y=forward) into a world-space velocity on a ground plane.
/// - Apply acceleration (towards desired velocity) and friction (when no input).
/// - Integrate position.
///
/// Notes:
/// - Ground plane is assumed to be world XY (Z-up), so callers should supply basis vectors
///   already projected onto that plane.
struct CharacterMotor {
    var position: SIMD3<Float> = .zero
    var velocity: SIMD3<Float> = .zero

    /// Maximum movement speed.
    var maxSpeedUnitsPerSec: Float = 2.5
    /// Acceleration magnitude when input is present.
    var accelUnitsPerSec2: Float = 12.0
    /// Deceleration magnitude when no input (simple Coulomb-like friction).
    var frictionUnitsPerSec2: Float = 10.0

    mutating func reset(to newPosition: SIMD3<Float>, zeroVelocity: Bool = true) {
        position = newPosition
        if zeroVelocity { velocity = .zero }
    }

    mutating func step(
        moveInput: SIMD2<Float>,
        basisRight: SIMD3<Float>,
        basisForward: SIMD3<Float>,
        dt: Float
    ) {
        let eps: Float = 1e-10
        if dt <= 0 { return }

        // 1) Desired direction from input.
        var desiredDir = basisRight * moveInput.x + basisForward * moveInput.y

        // Ensure planar motion (caller should already provide planar basis, but be defensive).
        desiredDir.z = 0

        let desiredLen2 = simd_length_squared(desiredDir)
        let hasInput = desiredLen2 > eps

        if hasInput {
            desiredDir /= sqrt(desiredLen2)
            let desiredVel = desiredDir * maxSpeedUnitsPerSec

            // Accelerate towards desired velocity, capped by accel * dt (constant-magnitude acceleration).
            let dv = desiredVel - velocity
            let dvLen2 = simd_length_squared(dv)
            if dvLen2 > eps {
                let dvLen = sqrt(dvLen2)
                let maxDv = accelUnitsPerSec2 * dt
                if dvLen <= maxDv {
                    velocity = desiredVel
                } else {
                    velocity += (dv / dvLen) * maxDv
                }
            }
        } else {
            // 2) No input: friction reduces speed towards 0.
            let vLen2 = simd_length_squared(velocity)
            if vLen2 > eps {
                let vLen = sqrt(vLen2)
                let drop = frictionUnitsPerSec2 * dt
                let newLen = max(0, vLen - drop)
                if newLen <= eps {
                    velocity = .zero
                } else {
                    velocity *= (newLen / vLen)
                }
            }
        }

        // 3) Integrate.
        position += velocity * dt
    }
}

