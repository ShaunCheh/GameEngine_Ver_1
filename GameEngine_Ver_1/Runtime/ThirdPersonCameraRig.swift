import simd

/// Third-person camera rig (Scheme 3):
/// - Mouse controls yaw/pitch around a pivot (the entity position + height).
/// - Camera position (`eye`) smoothly follows the desired orbit point using a critically-damped spring.
/// - View matrix is produced via `lookAtRH(eye, pivot, worldUp)`.
///
/// Conventions (match engine):
/// - World is RH, Z-up: worldUp = (0,0,1)
/// - Ground plane is world XY.
/// - Yaw is around `worldUp`.
/// - Pitch is around the yaw-rotated +X axis (right), with clamping.
struct ThirdPersonCameraRig {
    // Orbit parameters
    var yawRad: Float = 0
    /// Pitch is an elevation angle: positive raises the camera above the pivot.
    var pitchRad: Float = 0.3
    var distance: Float = 3.0
    var pivotHeight: Float = 1.2

    // Runtime state (camera position + velocity)
    var eye: SIMD3<Float> = SIMD3<Float>(0, -3, 2)
    var eyeVelocity: SIMD3<Float> = .zero

    // Tuning
    var lookSpeedRadPerPx: Float = 0.003
    var pitchMinRad: Float = -1.2
    var pitchMaxRad: Float = 1.2
    /// Critically-damped spring frequency (rad/s). Larger = tighter follow.
    var springOmega: Float = 12.0

    @inline(__always)
    func pivot(for targetPosition: SIMD3<Float>, worldUp: SIMD3<Float>) -> SIMD3<Float> {
        targetPosition + worldUp * pivotHeight
    }

    mutating func applyMouseLook(dxPx: Float, dyPx: Float) {
        // Keep sign consistent with current Fly mode mapping:
        // - dx>0 (mouse right) -> yaw decreases
        // - dy<0 (mouse up; y down-positive) -> pitch increases (camera goes up, looks down at pivot)
        yawRad += (-dxPx) * lookSpeedRadPerPx
        pitchRad += (-dyPx) * lookSpeedRadPerPx
        pitchRad = min(pitchMaxRad, max(pitchMinRad, pitchRad))
    }

    /// Compute desired eye position for the given pivot.
    func desiredEye(pivot: SIMD3<Float>, worldUp: SIMD3<Float>) -> SIMD3<Float> {
        // Yaw around worldUp.
        let qYaw = simd_quatf(angle: yawRad, axis: simd_normalize(worldUp))
        // Pitch around yaw-rotated right axis.
        let rightAfterYaw = qYaw.act(SIMD3<Float>(1, 0, 0))
        // Note: use -pitch so that positive pitch raises the camera (positive Z).
        let qPitch = simd_quatf(angle: -pitchRad, axis: simd_normalize(rightAfterYaw))
        let q = simd_normalize(qPitch * qYaw)
        return pivot + q.act(SIMD3<Float>(0, -distance, 0))
    }

    /// Advance spring-follow and keep `eye` updated.
    mutating func step(pivot: SIMD3<Float>, dt: Float, worldUp: SIMD3<Float>) {
        _ = worldUp
        if dt <= 0 { return }

        let desired = desiredEye(pivot: pivot, worldUp: worldUp)

        // Critically-damped spring in world space:
        // eye'' + 2*omega*eye' + omega^2*(eye - desired) = 0
        let omega = max(0, springOmega)
        let x = eye - desired
        let a = (-2 * omega) * eyeVelocity + (-omega * omega) * x
        eyeVelocity += a * dt
        eye += eyeVelocity * dt
    }

    func viewMatrix(pivot: SIMD3<Float>, worldUp: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4.lookAtRH(eye: eye, center: pivot, up: worldUp)
    }

    /// Initialize yaw/pitch/distance so that the rig matches a given (eye,pivot) view.
    /// This helps make mode switching visually seamless.
    mutating func syncFromCurrentView(eye newEye: SIMD3<Float>, pivot: SIMD3<Float>, worldUp: SIMD3<Float>) {
        let eps: Float = 1e-10
        eye = newEye
        eyeVelocity = .zero

        var v = newEye - pivot
        let vLen2 = simd_length_squared(v)
        if vLen2 <= eps { return }
        let vLen = sqrt(vLen2)
        distance = vLen

        let up = simd_normalize(worldUp)

        // Direction from pivot to eye (orbit direction).
        let d = v / vLen

        // Base direction at yaw=0,pitch=0 is (0,-1,0).
        let base = SIMD3<Float>(0, -1, 0)

        // 1) Yaw from horizontal projection.
        var dHoriz = d - up * simd_dot(d, up)
        let dHorizLen2 = simd_length_squared(dHoriz)
        if dHorizLen2 > eps {
            dHoriz /= sqrt(dHorizLen2)
            yawRad = atan2(simd_dot(simd_cross(base, dHoriz), up), simd_dot(base, dHoriz))
        }

        // 2) Pitch: signed angle from yaw-rotated base to d, around yaw-rotated right.
        let qYaw = simd_quatf(angle: yawRad, axis: up)
        let baseYaw = qYaw.act(base)
        let rightAfterYaw = simd_normalize(qYaw.act(SIMD3<Float>(1, 0, 0)))

        // Signed angle around right axis.
        let sinTerm = simd_dot(simd_cross(baseYaw, d), rightAfterYaw)
        let cosTerm = simd_dot(baseYaw, d)
        let pitchFromView = atan2(sinTerm, cosTerm)

        // Remember: rig uses qPitch(angle: -pitchRad). So pitchRad is -pitchFromView.
        pitchRad = -pitchFromView
        pitchRad = min(pitchMaxRad, max(pitchMinRad, pitchRad))
    }
}

