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

    // MARK: - Camera (Stage B: camera components)

    private let cameraEntity: EntityId
    private let orbitConfig = OrbitCameraControllerConfig()

    // Scheme C Phase C: ragdoll build requires AssetManager; build lazily on first update.
    private let ragdollOwnerEntity: EntityId
    private let ragdollOriginWorld: SIMD3<Float>
    private var didInitRagdoll: Bool = false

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

        // Add a ground collider for XPBD contacts (so the ragdoll can collide).
        do {
            let ground = w.createEntity()
            w.physics.staticColliders[ground] = StaticColliderComponent(.groundZ0)
        }

        // More constraints -> more iterations for stability.
        w.physics.xpbdJointIterations = 24

        // Phase 4 (ragdoll drives skin): render the GLB skinned mesh and drive its joint palette from the ragdoll.
        do {
            let origin = SIMD3<Float>(0.0, 0.0, 1.1)
            let owner = w.createEntity()
            w.transforms[owner] = Transform(position: origin)
            w.renderables[owner] = RenderableComponent(
                mesh: .glb(name: "fbx-nier"),
                shading: .litLambert,
                skinningMode: .restPose, // will be overridden by `RagdollPoseSystem` jointMatrices when available
                debugDrawAxes: false,
                debugDrawSkeleton: true
            )
            self.ragdollOwnerEntity = owner
            self.ragdollOriginWorld = origin
        }

        self.world = w
        self.cameraEntity = camera
        updateViewMatrix()
    }

    func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect, assets: AssetManager) {
        // Important: InputSnapshot contains per-drain deltas; ensure we consume them once.
        guard input.serial != lastConsumedInputSerial else { return }
        lastConsumedInputSerial = input.serial

        if !didInitRagdoll {
            didInitRagdoll = true
            _ = RagdollBuildSystem.buildFromGlbSkeleton(
                world: &world,
                assets: assets,
                owner: ragdollOwnerEntity,
                glbResourceName: "fbx-nier",
                originWorld: ragdollOriginWorld,
                basisRotationWorld: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1)),
                modelScale: 1.0,
                config: .init(
                    // A: raise maxBodies close to the asset's joint count (fbx-nier joints=198).
                    maxBodies: 198,
                    minBoneLength: 0.02,
                    radiusScale: 0.18,
                    minRadius: 0.03,
                    maxRadius: 0.10,
                    pinRoots: true,
                    freezeBodies: true,
                    jointCompliance: 0
                )
            )
        }

        CameraControllerSystem.step(
            world: &world,
            input: input,
            viewportRectPxTopLeft: viewportRectPxTopLeft,
            orbitConfig: orbitConfig
        )

        WorldLightingSystem.step(world: &world)
        WorldXPBDPhysicsSystem.step(world: &world, dt: 1.0 / 60.0)
        RagdollPoseSystem.step(world: &world, assets: assets)
        DebugDrawSystem.step(world: &world)
        var cfg = PhysicsDebugDrawSystem.Config()
        cfg.sphereSegments = 12 // reduce line count for dense ragdolls
        cfg.dynamicSphereEnabled = false
        cfg.velocityEnabled = false
        cfg.jointsEnabled = false
        PhysicsDebugDrawSystem.step(world: &world, config: cfg)
        updateViewMatrix()
    }

    private func updateViewMatrix() {
        frameState.viewMatrix = orbitRig.viewMatrix
        frameState.modelMatrix = matrix_identity_float4x4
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
