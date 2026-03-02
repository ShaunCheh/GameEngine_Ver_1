import CoreGraphics
import simd

/// Top-level camera controller system.
///
/// Stage B intent:
/// - Centralize orbit input mapping (zoom/rotate/pan/roll) and write pointer-capture intent.
/// - Keep existing Fly/ThirdPerson behavior intact (those modes are still updated by the scene today).
enum CameraControllerSystem {
    static func step(
        world: inout World,
        input: InputSystem.InputSnapshot,
        viewportRectPxTopLeft: CGRect,
        orbitConfig: OrbitCameraControllerConfig
    ) {
        guard let cam = world.cameras.active else { return }
        let mode = world.cameras.modes[cam] ?? .orbit

        // System output: pointer capture intent.
        world.cameras.pointerCaptureWantsLockedCenter[cam] = (mode == .fly || mode == .thirdPerson)

        // Orbit controls (shared across scenes).
        guard mode == .orbit else { return }

        var rig = world.cameras.orbitRigs[cam] ?? OrbitCameraRig(target: SIMD3<Float>(0, 0, 0), distance: 3)
        var orbitInput = world.cameras.orbitInput[cam] ?? OrbitCameraInputState()
        let lens = world.cameras.lenses[cam] ?? PerspectiveLens()

        OrbitCameraControllerSystem.step(
            rig: &rig,
            lens: lens,
            inputState: &orbitInput,
            input: input,
            viewportRectPxTopLeft: viewportRectPxTopLeft,
            config: orbitConfig
        )

        world.cameras.orbitRigs[cam] = rig
        world.cameras.orbitInput[cam] = orbitInput
    }
}

