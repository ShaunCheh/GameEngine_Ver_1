import CoreGraphics
import simd

/// Active camera mode for a camera entity.
enum CameraMode: Equatable {
    case orbit
    case fly
    case thirdPerson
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

