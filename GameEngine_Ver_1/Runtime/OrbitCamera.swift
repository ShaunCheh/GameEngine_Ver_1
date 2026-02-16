import simd

/// Orbit camera (target + distance + orientation).
///
/// Conventions:
/// - Camera local axes:
///   - +X: right
///   - +Y: up
///   - +Z: out of screen (towards viewer)
/// - `orientation` maps local -> world.
/// - In view space, objects in front have negative z.
/// - Camera world position is computed as:
///   `eye = target + orientation.act((0,0,distance))`
///
/// Rotation API:
/// - `yawRadians`: rotate around the camera's CURRENT up axis.
/// - `pitchRadians`: rotate around the camera's CURRENT right axis.
/// This matches "yaw/pitch use camera.up and camera.right".
final class OrbitCamera {
    var target: SIMD3<Float>
    var distance: Float

    /// Local -> world rotation.
    private(set) var orientation: simd_quatf

    /// Default orientation: Z-up world, camera is on world -Y side (so -Y points to the camera).
    ///
    /// Concretely (when targeting the origin):
    /// - camera.up      -> world +Z
    /// - camera.forward -> world +Y
    /// - camera.eye     -> world -Y side (because local +Z maps to world -Y)
    static let defaultOrientation: simd_quatf =
        simd_quatf(angle: Float.pi * 0.5, axis: SIMD3<Float>(1, 0, 0))

    init(
        target: SIMD3<Float> = SIMD3<Float>(0, 0, 0),
        distance: Float = 3,
        orientation: simd_quatf = OrbitCamera.defaultOrientation
    ) {
        self.target = target
        self.distance = distance
        self.orientation = simd_normalize(orientation)
    }

    // MARK: - Basis (world space)

    var right: SIMD3<Float> { orientation.act(SIMD3<Float>(1, 0, 0)) }
    var up: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 1, 0)) }
    var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, -1)) } // towards screen

    // MARK: - Derived transforms

    var eye: SIMD3<Float> { target + orientation.act(SIMD3<Float>(0, 0, distance)) }

    var viewMatrix: simd_float4x4 {
        simd_float4x4.lookAtRH(eye: eye, center: target, up: up)
    }

    // MARK: - Rotation

    func rotate(yawRadians: Float, pitchRadians: Float, rollRadians: Float = 0) {
        if yawRadians != 0 {
            // World-space rotation around camera current up.
            let axis = simd_normalize(up)
            orientation = simd_normalize(simd_quatf(angle: yawRadians, axis: axis) * orientation)
        }

        if pitchRadians != 0 {
            // World-space rotation around camera current right (after yaw).
            let axis = simd_normalize(right)
            orientation = simd_normalize(simd_quatf(angle: pitchRadians, axis: axis) * orientation)
        }

        if rollRadians != 0 {
            // World-space rotation around camera current forward (after yaw/pitch).
            let axis = simd_normalize(forward)
            orientation = simd_normalize(simd_quatf(angle: rollRadians, axis: axis) * orientation)
        }
    }

    /// Set camera orientation directly (local -> world).
    /// Useful for syncing other camera modes (e.g. FlyCamera) back into orbit camera.
    func setOrientation(_ q: simd_quatf) {
        orientation = simd_normalize(q)
    }
}

