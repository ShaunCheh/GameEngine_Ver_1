import CoreGraphics
import simd

/// Orbit camera rig (target + distance + orientation).
///
/// Conventions (match existing camera UX):
/// - Camera local axes:
///   - +X: right
///   - +Y: forward (into the scene)
///   - +Z: up
/// - `orientation` maps local -> world.
/// - In view space, objects in front have negative z.
/// - Camera world position is computed as:
///   `eye = target - forward * distance`
///
/// Rotation API:
/// - `yawRadians`: rotate around the camera's CURRENT up axis.
/// - `pitchRadians`: rotate around the camera's CURRENT right axis.
/// - `rollRadians`: rotate around the camera's CURRENT forward axis.
struct OrbitCameraRig {
    var target: SIMD3<Float>
    var distance: Float

    /// Local -> world rotation.
    private(set) var orientation: simd_quatf

    /// Default orientation: identity (camera local axes match world axes).
    static let defaultOrientation: simd_quatf =
        simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))

    init(
        target: SIMD3<Float> = SIMD3<Float>(0, 0, 0),
        distance: Float = 3,
        orientation: simd_quatf = OrbitCameraRig.defaultOrientation
    ) {
        self.target = target
        self.distance = distance
        self.orientation = simd_normalize(orientation)
    }

    // MARK: - Basis (world space)

    var right: SIMD3<Float> { orientation.act(SIMD3<Float>(1, 0, 0)) }
    var up: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, 1)) }
    var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 1, 0)) } // into the scene

    // MARK: - Derived transforms

    var eye: SIMD3<Float> { target - forward * distance }

    var viewMatrix: simd_float4x4 {
        simd_float4x4.lookAtRH(eye: eye, center: target, up: up)
    }

    // MARK: - Rotation

    mutating func rotate(yawRadians: Float, pitchRadians: Float, rollRadians: Float = 0) {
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
    mutating func setOrientation(_ q: simd_quatf) {
        orientation = simd_normalize(q)
    }
}

/// Per-camera input state for orbit controls (touch tracking in px).
struct OrbitCameraInputState {
    var touchPositionsPx: [Int: CGPoint] = [:]
}

