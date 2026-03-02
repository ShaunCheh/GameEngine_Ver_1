import CoreGraphics
import simd

/// Active camera mode for a camera entity.
enum CameraMode: Equatable {
    case orbit
    case fly
    case thirdPerson
}

/// Orbit camera rig (target + distance + orientation).
///
/// Conventions (match `OrbitCamera` / `FlyCamera`):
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

/// Per-camera headlight configuration (camera-attached light).
///
/// Note: In the current renderer contract, headlights are expressed in VIEW space
/// (e.g. a point light at the view-space origin).
struct HeadlightComponent: Equatable {
    var enabled: Bool
    var config: HeadlightConfig

    static func point(
        enabled: Bool = true,
        color: SIMD3<Float> = SIMD3<Float>(1, 1, 1),
        intensity: Float = 1.8,
        range: Float = 12.0
    ) -> HeadlightComponent {
        HeadlightComponent(enabled: enabled, config: .point(color: color, intensity: intensity, range: range))
    }

    static func directional(
        enabled: Bool = true,
        color: SIMD3<Float> = SIMD3<Float>(1, 1, 1),
        intensity: Float = 1.0,
        directionVS: SIMD3<Float> = SIMD3<Float>(0, 0, 1)
    ) -> HeadlightComponent {
        HeadlightComponent(enabled: enabled, config: .directional(color: color, intensity: intensity, directionVS: directionVS))
    }
}

/// Camera-related components stored on entities in `World`.
struct CameraStore {
    /// Optional "active" camera entity for the scene/world.
    var active: EntityId? = nil

    /// Camera mode (orbit/fly/third-person).
    var modes: [EntityId: CameraMode] = [:]

    /// System output: whether the active camera wants pointer capture (locked-to-center).
    ///
    /// Written by camera controller systems; consumed by `EngineRuntime` / presentation layer.
    var pointerCaptureWantsLockedCenter: [EntityId: Bool] = [:]

    /// Camera lens parameters.
    var lenses: [EntityId: PerspectiveLens] = [:]

    /// Camera-attached headlight.
    var headlights: [EntityId: HeadlightComponent] = [:]

    /// Orbit rig state.
    var orbitRigs: [EntityId: OrbitCameraRig] = [:]
    var orbitInput: [EntityId: OrbitCameraInputState] = [:]

    /// Fly / free-look camera state.
    var flyCameras: [EntityId: FlyCamera] = [:]

    /// Third-person camera rig state.
    var thirdPersonRigs: [EntityId: ThirdPersonCameraRig] = [:]
}

