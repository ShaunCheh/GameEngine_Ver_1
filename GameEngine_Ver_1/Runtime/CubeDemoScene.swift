import CoreGraphics
import simd

/// Demo scene: render a cube with an orbit camera.
///
/// Drag mapping (UI y is down-positive):
/// - Horizontal drag -> yaw around camera.up
/// - Vertical drag -> pitch around camera.right
final class CubeDemoScene {
    struct FrameState {
        var viewMatrix: simd_float4x4
        var modelMatrix: simd_float4x4
    }

    private(set) var frameState: FrameState

    // MARK: - World (Stage A: ECS-lite)

    private var world: World
    private let cubeEntity: EntityId

    // MARK: - Camera (Stage B: camera components)

    private let cameraEntity: EntityId
    private let orbitConfig = OrbitCameraControllerConfig()

    private var orbitRig: OrbitCameraRig {
        get { world.cameras.orbitRigs[cameraEntity] ?? OrbitCameraRig(target: SIMD3<Float>(0, 0, 0), distance: 3) }
        set { world.cameras.orbitRigs[cameraEntity] = newValue }
    }

    private var orbitInputState: OrbitCameraInputState {
        get { world.cameras.orbitInput[cameraEntity] ?? OrbitCameraInputState() }
        set { world.cameras.orbitInput[cameraEntity] = newValue }
    }

    private var lens: PerspectiveLens {
        get { world.cameras.lenses[cameraEntity] ?? PerspectiveLens() }
        set { world.cameras.lenses[cameraEntity] = newValue }
    }

    // MARK: - Consume-once guard

    private var lastConsumedInputSerial: UInt64 = 0

    /// EngineRuntime uses this to decide whether to lock pointer to center (FPS-style).
    /// Cube demo doesn't need pointer lock.
    var wantsPointerLockedToCenter: Bool { false }

    init() {
        self.frameState = .init(viewMatrix: matrix_identity_float4x4,
                                modelMatrix: matrix_identity_float4x4)
        var w = World()
        let cube = w.createEntity()
        w.transforms[cube] = .identity
        w.renderables[cube] = RenderableComponent(
            mesh: .obj(name: "cube"),
            shading: .unlitVertexColor,
            debugDrawAxes: true,
            debugDrawSkeleton: false
        )

        let camera = w.createEntity()
        w.cameras.active = camera
        w.cameras.modes[camera] = .orbit
        w.cameras.pointerCaptureWantsLockedCenter[camera] = false
        w.cameras.lenses[camera] = PerspectiveLens()
        w.cameras.orbitRigs[camera] = OrbitCameraRig(target: SIMD3<Float>(0, 0, 0), distance: 3.0)
        w.cameras.orbitInput[camera] = OrbitCameraInputState()
        w.cameras.headlights[camera] = HeadlightComponent.point()

        // Stage C: lighting components live in World (ambient + optional light entities).
        let lightingEntity = w.createEntity()
        w.lighting.ambients[lightingEntity] = AmbientComponent(intensity: 0.12)

        // Stage D: world XY grid is a debug-draw component (Renderer no longer owns grid generation).
        let gridEntity = w.createEntity()
        w.debugDraw.grids[gridEntity] = GridComponent()

        // Phase 2 (XPBD joints): spawn a small capsule chain with ball-socket joints.
        do {
            let a = w.createEntity()
            let b = w.createEntity()
            let c = w.createEntity()

            // Make A heavy/near-kinematic so it acts like a root.
            w.physics.capsuleBodies[a] = CapsuleBodyComponent(.init(
                position: SIMD3<Float>(0.0, 0.0, 2.2),
                radius: 0.18,
                halfHeight: 0.28,
                invMass: 0.0,
                invInertia: 0.0
            ))
            w.transforms[a] = Transform(position: SIMD3<Float>(0.0, 0.0, 2.2))

            w.physics.capsuleBodies[b] = CapsuleBodyComponent(.init(
                position: SIMD3<Float>(0.0, 0.0, 1.55),
                radius: 0.16,
                halfHeight: 0.28,
                invMass: 1.0,
                invInertia: 1.0
            ))
            w.transforms[b] = Transform(position: SIMD3<Float>(0.0, 0.0, 1.55))

            // Give the tail a small initial push so the chain visibly swings.
            let cBody = PhysicsCapsuleBody(
                position: SIMD3<Float>(0.2, 0.0, 0.95),
                velocity: SIMD3<Float>(1.2, 0.0, 0.0),
                radius: 0.14,
                halfHeight: 0.28,
                invMass: 1.0,
                invInertia: 1.0
            )
            w.physics.capsuleBodies[c] = CapsuleBodyComponent(cBody)
            w.transforms[c] = Transform(position: cBody.position)

            // Joint entities (constraints live as components in PhysicsStore).
            let j0 = w.createEntity()
            w.physics.xpbdBallSocketJoints[j0] = XPBDBallSocketJointComponent(
                bodyA: a,
                bodyB: b,
                anchorALocal: SIMD3<Float>(0, 0, -0.28),
                anchorBLocal: SIMD3<Float>(0, 0,  0.28),
                compliance: 0
            )

            let j1 = w.createEntity()
            w.physics.xpbdBallSocketJoints[j1] = XPBDBallSocketJointComponent(
                bodyA: b,
                bodyB: c,
                anchorALocal: SIMD3<Float>(0, 0, -0.28),
                anchorBLocal: SIMD3<Float>(0, 0,  0.28),
                compliance: 0
            )
        }

        self.world = w
        self.cubeEntity = cube
        self.cameraEntity = camera
        updateViewMatrix()
    }

    func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect) {
        // Important: InputSnapshot contains per-drain deltas; ensure we consume them once.
        guard input.serial != lastConsumedInputSerial else { return }
        lastConsumedInputSerial = input.serial

        CameraControllerSystem.step(
            world: &world,
            input: input,
            viewportRectPxTopLeft: viewportRectPxTopLeft,
            orbitConfig: orbitConfig
        )

        WorldLightingSystem.step(world: &world)
        WorldXPBDPhysicsSystem.step(world: &world, dt: 1.0 / 60.0)
        DebugDrawSystem.step(world: &world)
        PhysicsDebugDrawSystem.step(world: &world)
        updateViewMatrix()
    }

    private func updateViewMatrix() {
        frameState.viewMatrix = orbitRig.viewMatrix
        frameState.modelMatrix = matrix_identity_float4x4
        // Keep the demo cube transform explicit in the world (static for now).
        world.transforms[cubeEntity] = .identity
    }

    var renderCamera: RenderCamera {
        RenderCamera(viewMatrix: frameState.viewMatrix, lens: lens)
    }

    var renderLighting: RenderLightingRig {
        world.lighting.renderRig
    }

    var renderItems: [RenderItem] {
        RenderGatherSystem.gatherRenderItems(from: world)
    }

    var renderDebugLineBatches: [RenderLineBatch] {
        world.debugDraw.lineBatches
    }
}
