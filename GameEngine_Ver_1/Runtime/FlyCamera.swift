import simd

/// Free-fly / FPS-style camera (position + orientation).
///
/// Conventions (match `OrbitCamera`):
/// - Local axes:
///   - +X: right
///   - +Y: up
///   - +Z: out of screen (towards viewer)
/// - `orientation` maps local -> world.
/// - `forward` points towards screen (world-space): local (0,0,-1).
struct FlyCamera {
    var position: SIMD3<Float>
    /// Local -> world rotation.
    var orientation: simd_quatf

    init(position: SIMD3<Float> = SIMD3<Float>(0, 0, 3),
         orientation: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))) {
        self.position = position
        self.orientation = simd_normalize(orientation)
    }

    // MARK: - Basis (world space)

    var right: SIMD3<Float> { orientation.act(SIMD3<Float>(1, 0, 0)) }
    var up: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 1, 0)) }
    var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, -1)) }

    // MARK: - Derived transforms

    var viewMatrix: simd_float4x4 {
        simd_float4x4.lookAtRH(eye: position, center: position + forward, up: up)
    }

    // MARK: - Look control

    /// Apply a mouse-look style rotation.
    ///
    /// - yaw: rotates around a fixed worldUp axis (e.g. (0,1,0)).
    /// - pitch: rotates around the camera's current right axis (after yaw).
    mutating func look(yawDeltaRadians: Float, pitchDeltaRadians: Float, worldUp: SIMD3<Float>) {
        if yawDeltaRadians != 0 {
            let axis = simd_normalize(worldUp)
            orientation = simd_normalize(simd_quatf(angle: yawDeltaRadians, axis: axis) * orientation)
        }
        if pitchDeltaRadians != 0 {
            let axis = simd_normalize(right)
            orientation = simd_normalize(simd_quatf(angle: pitchDeltaRadians, axis: axis) * orientation)
        }
    }
}

