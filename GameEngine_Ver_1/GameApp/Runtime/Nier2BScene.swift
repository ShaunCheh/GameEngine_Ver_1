import CoreGraphics
import QuartzCore
import simd

/// Demo scene: render `nier_2b.stl` with the same orbit-camera interaction as `CubeDemoScene`.
final class Nier2BScene: GameScene {
    let sceneId: String = "scene.nier2b.mainWorld"
    let sceneTitle: String = "主世界 / Main World"

    // Root scene policy (mostly irrelevant as the bottom scene, but kept configurable for completeness).
    var policy: SceneStackPolicy = SceneStackPolicy(allowsUpdateBelow: true, allowsRenderBelow: true, allowsInputBelow: true)

    struct FrameState {
        var viewMatrix: simd_float4x4
        var modelMatrix: simd_float4x4
    }

    private(set) var frameState: FrameState

    // MARK: - World + camera (Stage B)

    private var world: World
    private let cameraEntity: EntityId
    private let characterEntity: EntityId

    private let orbitConfig = OrbitCameraControllerConfig()

    private var cameraMode: CameraMode {
        get { world.cameras.modes[cameraEntity] ?? .orbit }
        set { world.cameras.modes[cameraEntity] = newValue }
    }

    /// Orbit camera rig state (used when `cameraMode == .orbit`, and as a shared reference pose for mode switching).
    private var camera: OrbitCameraRig {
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

    private var flyCamera: FlyCamera {
        get { world.cameras.flyCameras[cameraEntity] ?? FlyCamera() }
        set { world.cameras.flyCameras[cameraEntity] = newValue }
    }

    private var thirdRig: ThirdPersonCameraRig {
        get { world.cameras.thirdPersonRigs[cameraEntity] ?? ThirdPersonCameraRig() }
        set { world.cameras.thirdPersonRigs[cameraEntity] = newValue }
    }

    private let flyMoveSpeedUnitsPerSec: Float = 3.0
    private let flyLookSpeedRadPerPx: Float = 0.003
    private var lastUpdateTimeSec: CFTimeInterval = CACurrentMediaTime()

    // MARK: - Third-person (Scheme 3)

    // Legacy: CharacterMotor (kept for reference / future removal).
    private var motor = CharacterMotor()

    // Scheme 3 (physics): dynamic character body + controller live in World (Phase 4).
    // - Fixed-step accumulator + solver live in `world.physics`.
    // - Controller component lives in `world.physics.thirdPersonControllers[characterEntity]`.

    private enum ThirdFacingMode: String, Equatable {
        /// Scheme A: model faces the move direction (input first, else velocity).
        case moveDirection
        /// Scheme B: model faces the camera look direction projected onto world XY (independent of movement).
        case cameraProjected
    }

    /// Default: Scheme A (requested): face forwardXY when moving, else face velocity when sliding.
    /// (You can still toggle A/B at runtime with 'Y'.)
    private var thirdFacingMode: ThirdFacingMode = .moveDirection

    /// Turn rate (yaw only) for making the model face its move direction in third-person.
    private let thirdFacingTurnRateRadPerSec: Float = 10.0
    /// Assumed model local forward axis used for facing.
    /// Convention in this engine: +Y is forward (into the scene).
    private let objectLocalForwardAxis = SIMD3<Float>(0, 1, 0)

    // MARK: - Scene objects (minimal, Scheme 3)

    private enum CharacterCollisionMode: Equatable {
        case sphere
        case colProxyCompoundOBB
    }
    /// Current character collision mode. For now default to COL proxy mode when proxies exist.
    private var characterCollisionMode: CharacterCollisionMode = .sphere

    /// Authoritative object position is stored in World (`world.transforms[characterEntity]`).
    ///
    /// Keeping this as a computed property avoids duplication between render state and physics state.
    private var objectPosition: SIMD3<Float> {
        get { world.transforms[characterEntity]?.position ?? .zero }
        set {
            var t = world.transforms[characterEntity] ?? .identity
            t.position = newValue
            world.transforms[characterEntity] = t

            // Keep the character body in sync when the object is "teleported" in orbit mode.
            switch characterCollisionMode {
            case .sphere:
                if var sb = world.physics.sphereBodies[characterEntity] {
                    sb.body.position = newValue
                    sb.body.velocity = .zero
                    world.physics.sphereBodies[characterEntity] = sb
                }
            case .colProxyCompoundOBB:
                if var cb = world.physics.collisionProxyCharacters[characterEntity] {
                    cb.velocity = .zero
                    world.physics.collisionProxyCharacters[characterEntity] = cb
                }
            }
        }
    }
    /// Authoritative object orientation is stored in World (`world.transforms[characterEntity]`).
    private var objectOrientation: simd_quatf {
        get { world.transforms[characterEntity]?.rotation ?? .init(angle: 0, axis: SIMD3<Float>(0, 0, 1)) }
        set {
            var t = world.transforms[characterEntity] ?? .identity
            t.rotation = simd_normalize(newValue)
            world.transforms[characterEntity] = t
        }
    }
    // private let objectMesh: RenderMeshResource = .stl(name: "nier_2b") // disabled (STL)
    private let objectMesh: RenderMeshResource = .glb(name: "fbx-nier")
    private let objectShading: MeshShadingMode = .litLambert
    /// Arrow-key step: per input snapshot tick, scaled by camera distance.
    /// Note: with frame-sampled input, this applies once per frame; with event-driven input, it depends on OS key-repeat.
    /// Example: distance=3 -> step=0.06 world units per tick.
    private let arrowKeyMoveStepPerDistance: Float = 0.02

    private enum ArrowMoveMapping: Equatable {
        /// Legacy mapping: move in camera-right/camera-up (screen-plane style).
        case cameraRightUp
        /// New mapping: ←/→ = camera-right projected to world XY; ↑/↓ = camera-forward projected to world XY.
        case projectedXYForwardRight
    }

    /// Switchable arrow-move mapping strategy.
    private var arrowMoveMapping: ArrowMoveMapping = .projectedXYForwardRight

    /// Cached forward direction on world XY plane, used when `camera.forward` projects to ~0 (near plane normal).
    // Default world forward (into the scene) is +Y; -Y points towards the camera.
    private var cachedMoveForwardXY = SIMD3<Float>(0, 1, 0)

#if os(macOS)
    /// For edge-triggered toggles in frame-sampled mode.
    private var prevPressedKeys: Set<InputSystem.KeyCode> = []
#endif

    // MARK: - Consume-once guard

    private var lastConsumedInputSerial: UInt64 = 0

#if DEBUG
    // Throttle camera debug logs (position + angles) to avoid console spam.
    private var cameraDebugNextLogTimeSec: CFTimeInterval = 0
    private let cameraDebugLogIntervalSec: CFTimeInterval = 0.25

    // Throttle third-person facing debug logs (to diagnose unexpected yaw changes).
    private var thirdFacingDebugNextLogTimeSec: CFTimeInterval = 0
    private let thirdFacingDebugLogIntervalSec: CFTimeInterval = 0.25
#endif

    private var objectModelMatrix: simd_float4x4 {
        simd_float4x4.translation(objectPosition) * simd_float4x4.rotation(objectOrientation)
    }

#if DEBUG
    // Debug-only: collision proxy boxes (nodes named `COL_*`) loaded from the character GLB.
    private var collisionProxyBoxesModel: [GltfCollisionProxyLoader.BoxProxy] = []
#endif

    // Scheme C Phase C: lazy derived-asset init (proxies + animation indices) now that `update(...)` receives AssetManager.
    private var didInitDerivedAssets: Bool = false

    // MARK: - Trigger HUD (top message)

    private var hudTopMessage: String? = nil

    init() {
        self.frameState = .init(viewMatrix: matrix_identity_float4x4,
                                modelMatrix: matrix_identity_float4x4)

#if DEBUG
        // Debug-only GLB validation: verify the current character mesh contains skinning data (skins/joints/IBMs + JOINTS_0/WEIGHTS_0).
        // This helps confirm whether the XPBD ragdoll + skinned-mesh binding plan is feasible with the current asset export.
        GltfAssetValidator.logGlbSummaryOnce(resourceName: "fbx-nier", maxJointsSupported: 256)
#endif

        var w = World()
        let cam = w.createEntity()
        w.cameras.active = cam
        w.cameras.modes[cam] = .orbit
        w.cameras.pointerCaptureWantsLockedCenter[cam] = false
        w.cameras.lenses[cam] = PerspectiveLens()
        w.cameras.orbitRigs[cam] = OrbitCameraRig(target: SIMD3<Float>(0, 0, 0), distance: 3.0)
        w.cameras.orbitInput[cam] = OrbitCameraInputState()
        w.cameras.flyCameras[cam] = FlyCamera()
        w.cameras.thirdPersonRigs[cam] = ThirdPersonCameraRig()
        w.cameras.headlights[cam] = HeadlightComponent.point()

        // Stage C: world lighting components (ambient + optional light entities).
        let lightingEntity = w.createEntity()
        w.lighting.ambients[lightingEntity] = AmbientComponent(intensity: 0.12)

        // Stage D: world XY grid is a debug-draw component (Renderer no longer owns grid generation).
        let gridEntity = w.createEntity()
        w.debugDraw.grids[gridEntity] = GridComponent()

        // Phase 1 (physics systemization): declare static colliders as World data.
        // - Keep the existing solver (`PhysicsWorld`) unchanged for now.
        // - We will rebuild `PhysicsWorld.staticColliders` from these entities deterministically.
        do {
            let ground = w.createEntity()
            w.physics.staticColliders[ground] = StaticColliderComponent(.groundZ0)

            // Small box obstacle near origin (block strafing/forward movement).
            let box1 = w.createEntity()
            w.physics.staticColliders[box1] = StaticColliderComponent(.aabb(.init(
                min: SIMD3<Float>(0.8, -0.2, 0.0),
                max: SIMD3<Float>(1.4, 0.6, 1.0)
            )))

            // Another box to the left.
            let box2 = w.createEntity()
            w.physics.staticColliders[box2] = StaticColliderComponent(.aabb(.init(
                min: SIMD3<Float>(-1.8, 1.0, 0.0),
                max: SIMD3<Float>(-1.0, 1.8, 1.0)
            )))

            WorldPhysicsSystem.step(world: &w)
        }

        // Character dynamic collision body:
        // - Default: use `COL_*` proxies from GLB if present (compound OBB).
        // - Fallback: legacy sphere body.
        let character = w.createEntity()
        do {
            // Phase C change:
            // - Scene init has no `AssetManager` access; derived GLB resources (COL proxies / animation clip list) will be
            //   lazily initialized on the first `update(...)` where `assets` is available.
            // - Fallback: start with a legacy sphere body; if proxies exist we will upgrade to proxy collider on first update.
            characterCollisionMode = .sphere
            var body = PhysicsSphereBody(position: SIMD3<Float>(0, 0, 0), radius: 0.25)
            body.position.z = max(body.radius, body.position.z) // keep above ground
            body.velocity = .zero
            w.physics.sphereBodies[character] = SphereBodyComponent(body)
            w.transforms[character] = Transform(position: body.position)
            w.renderables[character] = RenderableComponent(
                mesh: objectMesh,
                shading: objectShading,
                skinningMode: .restPose,
                debugDrawAxes: true,
                debugDrawSkeleton: true
            )
            w.physics.thirdPersonControllers[character] = ThirdPersonControllerComponent()

            // Scheme A (walk animation from GLB): attach a locomotion animator.
            do {
                var anim = LocomotionAnimatorComponent(glbResourceName: "fbx-nier")
                // Clip indices are resolved lazily once `assets` is available (Scheme C).
                anim.walkClipIndex = 0
                anim.idleClipIndex = nil
                w.animations.locomotionAnimators[character] = anim
            }
        }

        // Trigger volumes (v1): code-defined default for validating the pipeline.
        do {
            let trig = w.createEntity()
            w.triggers.volumes[trig] = TriggerVolumeComponent(
                aabbWorld: PhysicsAABB(
                    min: SIMD3<Float>(0.9, -0.6, 0.0),
                    max: SIMD3<Float>(1.7, 0.6, 1.2)
                ),
                nearDistance: 1.2,
                nearTextTopHud: "靠近区域",
                enterTextTopHud: "进入区域",
                priority: 0
            )
        }

        // Phase 1 (XPBD rigid bodies prototype): spawn a capsule body so we can see it fall/collide via debug draw.
        /* do {
            let capsule = w.createEntity()
            w.physics.capsuleBodies[capsule] = CapsuleBodyComponent(.init(
                position: SIMD3<Float>(0.0, 0.0, 2.2),
                radius: 0.22,
                halfHeight: 0.35
            ))
            w.transforms[capsule] = Transform(position: SIMD3<Float>(0.0, 0.0, 2.2))
        } */

        // Phase 5 will toggle ragdoll on the character entity (no always-on side rig here).

        self.world = w
        self.cameraEntity = cam
        self.characterEntity = character

        // Make the world XY grid visible by default.
        //
        // Without an initial pitch, the orbit camera looks along +Y while staying on z=0,
        // which makes the z=0 XY plane appear edge-on (often collapsing to a thin line).
        camera.rotate(yawRadians: 0, pitchRadians: -0.6)

        // Initialize fly camera to match orbit camera's initial pose.
        flyCamera.position = camera.eye
        flyCamera.orientation = camera.orientation

        // Initialize third-person rig + motor to a sensible starting state.
        motor.reset(to: objectPosition, zeroVelocity: true)
        thirdRig.eye = camera.eye
        thirdRig.eyeVelocity = .zero

        // Static colliders for validation: derive from World data (Phase 1).
        world.physics.solver.staticColliders = world.physics.staticCollidersOrdered
        updateViewMatrix()
    }

    func buildOverlayUI(ctx: SceneOverlayUIContext) -> RenderUIDrawList? {
        guard let text = hudTopMessage, !text.isEmpty else { return nil }
        let s = max(1.0, ctx.display.scale)
        let safeTopPx = ctx.display.safeAreaInsets.top * s

        let marginPx: CGFloat = 12 * s
        let padX: CGFloat = 12 * s
        let padY: CGFloat = 7 * s

        let size = ctx.fontAtlas.measure(text: text)
        var w = size.width + padX * 2
        var h = size.height + padY * 2
        if !w.isFinite || w < 0 { w = 0 }
        if !h.isFinite || h < 0 { h = 0 }

        let x = (ctx.windowSizePx.width - w) * 0.5
        let y = safeTopPx + marginPx

        var b = RenderUIBuilder(fontAtlas: ctx.fontAtlas)
        let rect = CGRect(x: x, y: y, width: w, height: h)
        b.addFilledRect(rect, color: SIMD4<Float>(0, 0, 0, 0.65))
        b.addStrokeRect(rect, color: SIMD4<Float>(1, 1, 1, 0.35), thickness: 1)

        let tx = rect.midX - size.width * 0.5
        let ty = rect.midY - size.height * 0.5
        b.addText(text, topLeftPx: CGPoint(x: tx, y: ty), color: SIMD4<Float>(1, 1, 1, 0.95))

        let dl = b.finishDrawList()
        return dl.isEmpty ? nil : dl
    }

    func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect, assets: AssetManager) {
        // Important: InputSnapshot contains per-drain deltas; ensure we consume them once.
        guard input.serial != lastConsumedInputSerial else { return }
        lastConsumedInputSerial = input.serial

        ensureDerivedAssetsInitializedIfNeeded(assets: assets)

        // Frame delta time (used by fly camera movement).
        let now = CACurrentMediaTime()
        var dt = Float(now - lastUpdateTimeSec)
        lastUpdateTimeSec = now
        if dt < 0 { dt = 0 }
        if dt > 0.1 { dt = 0.1 }

#if os(macOS)
        let prevKeys = prevPressedKeys

        // Toggle third-person facing mode (Scheme A/B): press 'Y' (keyCode=16).
        // - A: face move direction
        // - B: face camera projected direction (default)
        let toggleFacingKeyCode = 16
        if input.pressedKeys.contains(toggleFacingKeyCode), !prevKeys.contains(toggleFacingKeyCode) {
            thirdFacingMode = (thirdFacingMode == .moveDirection) ? .cameraProjected : .moveDirection
            print("[ThirdFacing] mode=\(thirdFacingMode.rawValue)")
        }

        // Toggle Fly camera: press 'F'.
        // keyCode: F=3 on typical macOS hardware key codes.
        let toggleFlyKeyCode = 3
        if input.pressedKeys.contains(toggleFlyKeyCode), !prevKeys.contains(toggleFlyKeyCode) {
            setFlyEnabled(cameraMode != .fly)
            print("[CameraMode] \(cameraMode)")
        }

        // Toggle Third-person: press 'T'.
        // keyCode: T=17 on typical macOS hardware key codes.
        let toggleThirdPersonKeyCode = 17
        if input.pressedKeys.contains(toggleThirdPersonKeyCode), !prevKeys.contains(toggleThirdPersonKeyCode) {
            setThirdPersonEnabled(cameraMode != .thirdPerson, pressedKeysForSync: input.pressedKeys)
            print("[CameraMode] \(cameraMode)")
        }

        // Toggle ragdoll on the CHARACTER entity: press 'R' (keyCode=15).
        // - When enabled: disable controller + build ragdoll bodies aligned to current character pose.
        // - When disabled: destroy ragdoll bodies + return to controller-driven rest pose skinning.
        let toggleRagdollKeyCode = 15
        if input.pressedKeys.contains(toggleRagdollKeyCode), !prevKeys.contains(toggleRagdollKeyCode) {
            if isCharacterRagdollEnabled {
                exitCharacterRagdoll()
                print("[Ragdoll] state=animated")
            } else {
                enterCharacterRagdoll(assets: assets)
                print("[Ragdoll] state=ragdoll")
            }
        }

        // Toggle ragdoll gravity: press 'G' (keyCode=5 on typical macOS hardware key codes).
        // Only meaningful when ragdoll is enabled.
        let toggleRagdollGravityKeyCode = 5
        if input.pressedKeys.contains(toggleRagdollGravityKeyCode), !prevKeys.contains(toggleRagdollGravityKeyCode) {
            if isCharacterRagdollEnabled {
                let g = world.physics.xpbdGravity
                let isZero = simd_length_squared(g) < 1e-8
                world.physics.xpbdGravity = isZero ? SIMD3<Float>(0, 0, -9.8) : .zero
                print("[Ragdoll] gravity=\(world.physics.xpbdGravity)")
            }
        }
#endif

        CameraControllerSystem.step(
            world: &world,
            input: input,
            viewportRectPxTopLeft: viewportRectPxTopLeft,
            orbitConfig: orbitConfig
        )

        switch cameraMode {
        case .orbit:
            updateOrbit(input: input, viewportRectPxTopLeft: viewportRectPxTopLeft)

        case .fly:
            updateFly(input: input, dt: dt)

        case .thirdPerson:
            updateThirdPerson(input: input, dt: dt, assets: assets)
        }

        // Triggers (v1): evaluate using authoritative character transform position.
        hudTopMessage = TriggerSystem.step(world: &world, characterEntity: characterEntity)

#if os(macOS)
        prevPressedKeys = input.pressedKeys
#endif

        // Phase 1 (XPBD rigid bodies): step capsule bodies regardless of camera mode.
        WorldXPBDPhysicsSystem.step(world: &world, dt: dt)
        // Phase 4: compute ragdoll-driven joint palettes for skinned meshes.
        RagdollPoseSystem.step(world: &world, assets: assets)

        WorldLightingSystem.step(world: &world)
        DebugDrawSystem.step(world: &world)

#if DEBUG
        appendCollisionProxyDebugDraw()
#endif

        PhysicsDebugDrawSystem.step(world: &world)
        updateViewMatrix()

#if DEBUG
        debugLogCameraIfNeeded(now: now)
#endif
    }

    private func ensureDerivedAssetsInitializedIfNeeded(assets: AssetManager) {
        if didInitDerivedAssets { return }
        didInitDerivedAssets = true

        let glbName = "fbx-nier"

        // 1) Collision proxies (COL_* boxes).
        let proxies = assets.getOrLoadCollisionProxies(resourceName: glbName, namePrefix: "COL_")
#if DEBUG
        collisionProxyBoxesModel = proxies
#endif
        if !proxies.isEmpty, characterCollisionMode != .colProxyCompoundOBB {
            characterCollisionMode = .colProxyCompoundOBB
            // Remove legacy sphere body and replace with proxy collider component.
            world.physics.sphereBodies[characterEntity] = nil
            world.physics.collisionProxyCharacters[characterEntity] = CollisionProxyCharacterComponent(
                proxiesModel: proxies,
                velocity: .zero,
                isGrounded: false,
                solverIterations: 6
            )
        }

        // 2) Animation clip indices (walk/idle).
        if var anim = world.animations.locomotionAnimators[characterEntity] {
            if let clips = assets.getOrLoadAnimationClips(resourceName: glbName) {
#if DEBUG
                let infos = GltfAnimationLoader.listAnimations(clips: clips)
                if infos.isEmpty {
                    print("[GltfAnimation] \(glbName) animations=0")
                } else {
                    print("[GltfAnimation] \(glbName) animations=\(infos.count)")
                    for i in infos {
                        let nm = i.name.isEmpty ? "(unnamed)" : i.name
                        print("[GltfAnimation] clip[\(i.index)] name=\(nm) duration=\(i.durationSec) channels=\(i.channelCount)")
                    }
                }
#endif
                anim.walkClipIndex = GltfAnimationLoader.findFirstClipIndex(clips: clips, nameContains: "walk") ?? 0
                anim.idleClipIndex = GltfAnimationLoader.findFirstClipIndex(clips: clips, nameContains: "idle")
                    ?? GltfAnimationLoader.findFirstClipIndex(clips: clips, nameContains: "stand")
                world.animations.locomotionAnimators[characterEntity] = anim
            }
        }
    }

#if DEBUG
    private func appendCollisionProxyDebugDraw() {
        // Prefer the proxies currently used by the character collider mode (if any).
        let proxies: [GltfCollisionProxyLoader.BoxProxy] = {
            if let c = world.physics.collisionProxyCharacters[characterEntity] {
                return c.proxiesModel
            }
            return collisionProxyBoxesModel
        }()
        guard !proxies.isEmpty else { return }

        // Orange = authored COL proxies (and also the active collision volume, since we use the same data).
        let color = SIMD3<Float>(0.95, 0.45, 0.05)
        var verts: [RenderLineVertex] = []
        verts.reserveCapacity(proxies.count * 24)

        for b in proxies {
            let c = b.cornersModel
            if c.count != 8 { continue }

            // Transform corners from MODEL -> WORLD using the character's model matrix.
            var w: [SIMD3<Float>] = []
            w.reserveCapacity(8)
            for p in c {
                let v = objectModelMatrix * SIMD4<Float>(p.x, p.y, p.z, 1)
                w.append(SIMD3<Float>(v.x, v.y, v.z))
            }

            // Indices: 0..3 bottom loop, 4..7 top loop (same ordering as loader).
            func addEdge(_ i0: Int, _ i1: Int) {
                verts.append(RenderLineVertex(positionWorld: w[i0], color: color))
                verts.append(RenderLineVertex(positionWorld: w[i1], color: color))
            }
            // bottom
            addEdge(0, 1); addEdge(1, 2); addEdge(2, 3); addEdge(3, 0)
            // top
            addEdge(4, 5); addEdge(5, 6); addEdge(6, 7); addEdge(7, 4)
            // verticals
            addEdge(0, 4); addEdge(1, 5); addEdge(2, 6); addEdge(3, 7)
        }

        if !verts.isEmpty {
            world.debugDraw.lineBatches.append(RenderLineBatch(vertices: verts, depthMode: .depthTest))
        }
    }
#endif

    // MARK: - Phase 5: controller ↔ ragdoll switching

    private var isCharacterRagdollEnabled: Bool {
        world.ragdolls.ragdolls[characterEntity]?.state == .ragdoll
    }

    private func destroyRagdoll(owner: EntityId) {
        guard let rag = world.ragdolls.ragdolls[owner] else { return }
        // Remove constraints first, then bodies.
        for e in rag.constraintEntities { world.destroyEntity(e) }
        for e in rag.bodyEntities { world.destroyEntity(e) }
        world.ragdolls.ragdolls[owner] = nil
        world.ragdolls.jointMatricesModel[owner] = nil
    }

    private func enterCharacterRagdoll(assets: AssetManager) {
        // Disable third-person controller.
        if var c = world.physics.thirdPersonControllers[characterEntity] {
            c.enabled = false
            world.physics.thirdPersonControllers[characterEntity] = c
        }
        // Freeze character sphere motion.
        if var sb = world.physics.sphereBodies[characterEntity] {
            sb.body.velocity = .zero
            world.physics.sphereBodies[characterEntity] = sb
        }

        // Ensure no stale ragdoll exists.
        destroyRagdoll(owner: characterEntity)

        // Keep the rig in its initial pose by default (no gravity), but keep bodies dynamic so we can later enable physics.
        world.physics.xpbdGravity = .zero
        world.physics.xpbdJointIterations = 24
        // Reduce substep count under low FPS (ragdoll can be heavy).
        world.physics.xpbdFixedDt = 1.0 / 60.0
        world.physics.xpbdMaxSteps = 16

        let origin = objectPosition
        let basis = objectOrientation

        _ = RagdollBuildSystem.buildFromGlbSkeleton(
            world: &world,
            assets: assets,
            owner: characterEntity,
            glbResourceName: "fbx-nier",
            originWorld: origin,
            basisRotationWorld: basis,
            modelScale: 1.0,
            config: .init(
                maxBodies: 198,
                minBoneLength: 0.02,
                radiusScale: 0.18,
                minRadius: 0.03,
                maxRadius: 0.10,
                pinRoots: true,
                freezeBodies: false,
                jointCompliance: 0
            )
        )
        // Mark state as ragdoll (builder defaults to ragdoll, but be explicit).
        if var rc = world.ragdolls.ragdolls[characterEntity] {
            rc.state = .ragdoll
            world.ragdolls.ragdolls[characterEntity] = rc
        }
    }

    private func exitCharacterRagdoll() {
        // Destroy ragdoll bodies/constraints and stop driving joint matrices.
        destroyRagdoll(owner: characterEntity)

        // Restore default XPBD gravity for other prototypes/usages.
        world.physics.xpbdGravity = SIMD3<Float>(0, 0, -9.8)
        world.physics.xpbdFixedDt = 1.0 / 120.0
        world.physics.xpbdMaxSteps = 32

        // Re-enable controller.
        if var c = world.physics.thirdPersonControllers[characterEntity] {
            c.enabled = true
            world.physics.thirdPersonControllers[characterEntity] = c
        }
        // Ensure mesh returns to rest pose skinning (RenderGather uses jointMatrices presence to override).
        // (No extra work needed here besides removing jointMatricesModel.)
    }

#if DEBUG
    private func debugLogCameraIfNeeded(now: CFTimeInterval) {
        if now < cameraDebugNextLogTimeSec { return }
        cameraDebugNextLogTimeSec = now + cameraDebugLogIntervalSec

        let pos: SIMD3<Float>
        let forward: SIMD3<Float>
        let up: SIMD3<Float>
        switch cameraMode {
        case .orbit:
            pos = camera.eye
            forward = camera.forward
            up = camera.up
        case .fly:
            pos = flyCamera.position
            forward = flyCamera.forward
            up = flyCamera.up
        case .thirdPerson:
            let wUp = SIMD3<Float>(0, 0, 1)
            let pivot = objectPosition + wUp * thirdRig.pivotHeight
            pos = thirdRig.eye
            forward = pivot - thirdRig.eye
            up = wUp
        }

        let fLen2 = simd_length_squared(forward)
        // Default world forward (into the scene) is +Y; -Y points towards the camera.
        let f = (fLen2 > 1e-10) ? (forward / sqrt(fLen2)) : SIMD3<Float>(0, 1, 0)

        // Approximate yaw/pitch/roll from basis and a chosen worldUp.
        // Note: When forward is ~parallel to worldUp, yaw becomes ill-defined; we leave it as 0.
        let worldUp = SIMD3<Float>(0, 0, 1) // worldUp = +Z (requested)
        let wUpLen2 = simd_length_squared(worldUp)
        let wUp = (wUpLen2 > 1e-10) ? (worldUp / sqrt(wUpLen2)) : SIMD3<Float>(0, 0, 1)

        // Pitch: signed elevation relative to the plane orthogonal to worldUp.
        var fHoriz = f - wUp * simd_dot(f, wUp)
        let fHorizLen2 = simd_length_squared(fHoriz)
        let pitchRad = atan2(simd_dot(f, wUp), (fHorizLen2 > 1e-10) ? sqrt(fHorizLen2) : 0)

        // Yaw: signed angle in the "horizontal" plane around worldUp.
        var yawRad: Float = 0
        if fHorizLen2 > 1e-10 {
            fHoriz /= sqrt(fHorizLen2)
            // Choose a stable reference direction not parallel to worldUp.
            let ref0: SIMD3<Float> = SIMD3<Float>(0, 1, 0) // worldForward
            var ref = ref0 - wUp * simd_dot(ref0, wUp)
            let refLen2 = simd_length_squared(ref)
            if refLen2 > 1e-10 {
                ref /= sqrt(refLen2)
                yawRad = atan2(simd_dot(simd_cross(ref, fHoriz), wUp), simd_dot(ref, fHoriz))
            }
        }

        // Roll: signed angle from a no-roll reference up to current up, around forward.
        var rollRad: Float = 0
        var rightRef = simd_cross(wUp, f)
        let rrLen2 = simd_length_squared(rightRef)
        if rrLen2 > 1e-10 {
            rightRef /= sqrt(rrLen2)
            let upRef = simd_cross(f, rightRef)
            let uLen2 = simd_length_squared(up)
            let u = (uLen2 > 1e-10) ? (up / sqrt(uLen2)) : wUp
            rollRad = atan2(simd_dot(simd_cross(upRef, u), f), simd_dot(upRef, u))
        }

        let toDeg = 180.0 as Float / .pi
        let yawDeg = yawRad * toDeg
        let pitchDeg = pitchRad * toDeg
        let rollDeg = rollRad * toDeg

        print("[CamDbg] mode=\(cameraMode)"
              + " pos=(\(pos.x), \(pos.y), \(pos.z))"
              + " yprDeg=(\(yawDeg), \(pitchDeg), \(rollDeg))")
    }
#endif

    private func updateFly(input: InputSystem.InputSnapshot, dt: Float) {
        // Mouse look (direct camera look): move right -> look right; move up -> look DOWN.
        // Yaw axis: fixed worldUp (+Z), i.e. rotate around world Z axis.
        // Then remove roll relative to worldUp so mouse-look never introduces tilt.
        let dx = Float(input.pointerDeltaPx.x)
        let dy = Float(input.pointerDeltaPx.y) // y down-positive
        if dx != 0 || dy != 0 {
            let yaw = -dx * flyLookSpeedRadPerPx
            let pitch = dy * flyLookSpeedRadPerPx
            flyCamera.lookNoRollWorldUp(yawDeltaRadians: yaw, pitchDeltaRadians: pitch, worldUp: SIMD3<Float>(0, 0, 1))
        }

#if os(macOS)
        // WASD (6DoF translation) + EQ (world Z) movement in world space.
        // - WASD: move along camera forward/right (includes vertical component when looking up/down).
        // - E/Q: move along world Z axis (0,0,1).
        let worldZ = SIMD3<Float>(0, 0, 1)

        let forward = simd_normalize(flyCamera.forward)
        let right = simd_normalize(flyCamera.right)

        // macOS hardware key codes (typical):
        // A=0, S=1, D=2, Q=12, W=13, E=14
        let kA = 0, kS = 1, kD = 2, kQ = 12, kW = 13, kE = 14

        var move = SIMD3<Float>(0, 0, 0)
        if input.pressedKeys.contains(kW) { move += forward }
        if input.pressedKeys.contains(kS) { move -= forward }
        if input.pressedKeys.contains(kD) { move += right }
        if input.pressedKeys.contains(kA) { move -= right }
        if input.pressedKeys.contains(kE) { move += worldZ }
        if input.pressedKeys.contains(kQ) { move -= worldZ }

        let moveLen2 = simd_length_squared(move)
        if moveLen2 > 1e-10 {
            move /= sqrt(moveLen2) // normalize to avoid faster diagonals
            flyCamera.position += move * (flyMoveSpeedUnitsPerSec * dt)
        }
#else
        _ = dt
#endif
    }

    private func updateThirdPerson(input: InputSystem.InputSnapshot, dt: Float, assets: AssetManager) {
        let worldUp = SIMD3<Float>(0, 0, 1)
        _ = assets

        // Mouse look (yaw/pitch around the entity pivot).
        let dx = Float(input.pointerDeltaPx.x)
        let dy = Float(input.pointerDeltaPx.y) // y down-positive
        if dx != 0 || dy != 0 {
            thirdRig.applyMouseLook(dxPx: dx, dyPx: dy)
        }

        // Phase 5: when ragdoll is active, freeze gameplay movement and only keep the camera rig updated.
        if isCharacterRagdollEnabled {
            let pivot = thirdRig.pivot(for: objectPosition, worldUp: worldUp)
            // Clamp dt to avoid spring integration blow-up when FPS collapses.
            let safeDt = min(dt, 1.0 / 60.0)
            thirdRig.step(pivot: pivot, dt: safeDt, worldUp: worldUp)
            return
        }

        // Phase 4: gameplay input (WASD + jump edge) is computed in a system using World-stored history.
        let intent = ThirdPersonControllerSystem.computeIntent(world: &world, input: input, entity: characterEntity)
        let moveInput = intent.moveInput
        let jumpPressedEdge = intent.jumpPressedEdge

#if DEBUG
        // Diagnose: strafing changes facing (A/D only).
        let debugStrafeOnly = (moveInput.x != 0 && moveInput.y == 0)
        let debugNow = CACurrentMediaTime()
#endif

        // Fixed-step simulation (stable feel).
        world.physics.simAccumulator += dt
        let fixedDt = world.physics.simFixedDt
        let maxSteps = world.physics.simMaxSteps
        var steps = 0
        var jumpPending = jumpPressedEdge
        while world.physics.simAccumulator >= fixedDt, steps < maxSteps {
#if DEBUG
            let debugJumpThisSubstep = jumpPending
            if debugJumpThisSubstep {
                print("[JumpDbg] jumpEdge=1 mode=\(characterCollisionMode)")
            }
#endif
            // Movement basis (Do #1 fix):
            // Use the camera yaw angle to derive a stable heading on world XY, instead of using (pivot-eye)
            // which is affected by spring/lag and can drift during strafing.
            let qYaw = simd_quatf(angle: thirdRig.yawRad, axis: worldUp)
            var headingForwardXY = qYaw.act(SIMD3<Float>(0, 1, 0)) // +Y is forward
            headingForwardXY -= worldUp * simd_dot(headingForwardXY, worldUp)
            let hfLen2 = simd_length_squared(headingForwardXY)
            if hfLen2 > 1e-10 {
                headingForwardXY /= sqrt(hfLen2)
            } else {
                // Should not happen for yaw-based heading, but keep a safe fallback.
                headingForwardXY = SIMD3<Float>(0, 1, 0)
            }

            var headingRightXY = simd_cross(headingForwardXY, worldUp) // RH: right = forward × up
            let hrLen2 = simd_length_squared(headingRightXY)
            if hrLen2 > 1e-10 {
                headingRightXY /= sqrt(hrLen2)
            } else {
                headingRightXY = SIMD3<Float>(1, 0, 0)
            }

            // Controller + collision integration (character collider mode).
            var velocityAfter = SIMD3<Float>(0, 0, 0)
            switch characterCollisionMode {
            case .sphere:
#if DEBUG
                let groundedBeforeCtrlSphere = world.physics.sphereBodies[characterEntity]?.body.isGrounded ?? false
#else
                let groundedBeforeCtrlSphere = world.physics.sphereBodies[characterEntity]?.body.isGrounded ?? false
#endif
#if DEBUG
                if debugJumpThisSubstep, let b = world.physics.sphereBodies[characterEntity]?.body {
                    print("[JumpDbg] preCtrl sphere grounded=\(b.isGrounded ? 1 : 0) pos=\(b.position) v=\(b.velocity)")
                }
#endif
                // Controller -> body velocity (horizontal) + jump impulse.
                ThirdPersonControllerSystem.step(
                    world: &world,
                    entity: characterEntity,
                    moveInput: moveInput,
                    basisRightXY: headingRightXY,
                    basisForwardXY: headingForwardXY,
                    jumpPressedEdge: jumpPending,
                    dt: fixedDt
                )
#if DEBUG
                if debugJumpThisSubstep, let b = world.physics.sphereBodies[characterEntity]?.body {
                    print("[JumpDbg] postCtrl sphere grounded=\(b.isGrounded ? 1 : 0) v=\(b.velocity)")
                }
#endif
                // Consume jump only if it actually fired (was grounded when controller ran).
                if jumpPending, groundedBeforeCtrlSphere {
                    jumpPending = false
                }

                // Physics integration + collisions: World sphere bodies -> solver -> write back transforms.
                WorldPhysicsSystem.stepDynamicSphereBodies(world: &world, dt: fixedDt)
                velocityAfter = world.physics.sphereBodies[characterEntity]?.body.velocity ?? .zero
#if DEBUG
                if debugJumpThisSubstep, let b = world.physics.sphereBodies[characterEntity]?.body {
                    print("[JumpDbg] postPhys sphere grounded=\(b.isGrounded ? 1 : 0) pos=\(b.position) v=\(b.velocity)")
                }
#endif
                // If the jump edge arrived while not grounded, but we became grounded after collision
                // in this fixed-step, allow the jump to trigger now (prevents "can't jump on box" feel).
                if jumpPending, var sb = world.physics.sphereBodies[characterEntity], sb.body.isGrounded {
                    if let ctrlComp = world.physics.thirdPersonControllers[characterEntity] {
                        sb.body.velocity.z = ctrlComp.controller.jumpSpeedUnitsPerSec
                        sb.body.isGrounded = false
                        world.physics.sphereBodies[characterEntity] = sb
#if DEBUG
                        if debugJumpThisSubstep {
                            print("[JumpDbg] bufferedJump sphere v=\(sb.body.velocity)")
                        }
#endif
                        jumpPending = false
                        velocityAfter = sb.body.velocity
                    }
                }

            case .colProxyCompoundOBB:
#if DEBUG
                let groundedBeforeCtrlCol = world.physics.collisionProxyCharacters[characterEntity]?.isGrounded ?? false
#else
                let groundedBeforeCtrlCol = world.physics.collisionProxyCharacters[characterEntity]?.isGrounded ?? false
#endif
#if DEBUG
                if debugJumpThisSubstep, let c = world.physics.collisionProxyCharacters[characterEntity] {
                    let p = world.transforms[characterEntity]?.position ?? .zero
                    print("[JumpDbg] preCtrl colProxy grounded=\(c.isGrounded ? 1 : 0) pos=\(p) v=\(c.velocity)")
                }
#endif
                ProxyCharacterControllerSystem.step(
                    world: &world,
                    entity: characterEntity,
                    moveInput: moveInput,
                    basisRightXY: headingRightXY,
                    basisForwardXY: headingForwardXY,
                    jumpPressedEdge: jumpPending,
                    dt: fixedDt
                )
#if DEBUG
                if debugJumpThisSubstep, let c = world.physics.collisionProxyCharacters[characterEntity] {
                    print("[JumpDbg] postCtrl colProxy grounded=\(c.isGrounded ? 1 : 0) v=\(c.velocity)")
                }
#endif
                // Consume jump only if it actually fired (was grounded when controller ran).
                if jumpPending, groundedBeforeCtrlCol {
                    jumpPending = false
                }

#if DEBUG
                if debugJumpThisSubstep {
                    CollisionProxyCharacterSystem.debugArm(entity: characterEntity, steps: 1)
                }
#endif
                CollisionProxyCharacterSystem.step(world: &world, entity: characterEntity, dt: fixedDt)
                velocityAfter = world.physics.collisionProxyCharacters[characterEntity]?.velocity ?? .zero
#if DEBUG
                if debugJumpThisSubstep, let c = world.physics.collisionProxyCharacters[characterEntity] {
                    let p = world.transforms[characterEntity]?.position ?? .zero
                    print("[JumpDbg] postColl colProxy grounded=\(c.isGrounded ? 1 : 0) pos=\(p) v=\(c.velocity)")
                }
#endif
                // Same-step buffered jump: if we became grounded during collision solving, allow jump now.
                if jumpPending, var c = world.physics.collisionProxyCharacters[characterEntity], c.isGrounded {
                    let cfg = ProxyCharacterControllerSystem.Config()
                    c.velocity.z = cfg.jumpSpeed
                    c.isGrounded = false
                    world.physics.collisionProxyCharacters[characterEntity] = c
#if DEBUG
                    if debugJumpThisSubstep {
                        print("[JumpDbg] bufferedJump colProxy v=\(c.velocity)")
                    }
#endif
                    jumpPending = false
                    velocityAfter = c.velocity
                }
            }

            // Walk animation (Scheme A): drive skinning palette from GLB animation when moving.
            let speedXY = sqrt(velocityAfter.x * velocityAfter.x + velocityAfter.y * velocityAfter.y)
            LocomotionAnimationSystem.step(world: &world, assets: assets, entity: characterEntity, dt: fixedDt, speedXY: speedXY)

            // Facing (Scheme A): when moving, rotate the MODEL around worldUp so that its forward
            // aligns with the move direction on the world XY plane (natural third-person look).
            do {
                let eps: Float = 1e-10

                // Desired move direction:
                // - Scheme A (moveDirection): input first (camera-relative), else velocity direction.
                // - Scheme B (cameraProjected): face the camera heading (yaw-based) projected onto XY.
                var desired = SIMD3<Float>(0, 0, 0)
                switch thirdFacingMode {
                case .moveDirection:
                    // Key-based facing (requested):
                    // - With input: face the direction implied by WASD on the camera heading basis.\n
                    //   W=+forward, S=-forward, D=+right, A=-right; diagonals face the composite (45° etc.).
                    // - No input: face velocity direction (sliding).
                    if moveInput.x != 0 || moveInput.y != 0 {
                        desired = headingRightXY * moveInput.x + headingForwardXY * moveInput.y
                    } else {
                        desired = velocityAfter
                    }
                case .cameraProjected:
                    desired = headingForwardXY
                }
                desired.z = 0
                let desiredLen2 = simd_length_squared(desired)
                if desiredLen2 > eps {
                    desired /= sqrt(desiredLen2)

                    // Current model forward direction in world, projected onto XY.
                    var cur = objectOrientation.act(objectLocalForwardAxis)
                    cur -= worldUp * simd_dot(cur, worldUp)
                    let curLen2 = simd_length_squared(cur)
                    if curLen2 > eps {
                        cur /= sqrt(curLen2)
                    } else {
                        // If degenerate, snap current to desired to avoid NaN.
                        cur = desired
                    }

                    // Signed yaw delta around worldUp from cur -> desired.
                    let sinTerm = simd_dot(simd_cross(cur, desired), worldUp)
                    let cosTerm = simd_dot(cur, desired)
                    var deltaYaw = atan2(sinTerm, cosTerm)

                    // Clamp turn rate (smooth, framerate-independent because we are in fixed dt).
                    let maxDelta = thirdFacingTurnRateRadPerSec * fixedDt
                    if deltaYaw > maxDelta { deltaYaw = maxDelta }
                    if deltaYaw < -maxDelta { deltaYaw = -maxDelta }

#if DEBUG
                    // Log periodically, focusing on strafing (A/D only) to verify key-facing.
                    if debugStrafeOnly && debugNow >= thirdFacingDebugNextLogTimeSec {
                        thirdFacingDebugNextLogTimeSec = debugNow + thirdFacingDebugLogIntervalSec

                        let toDeg: Float = 180 / .pi
                        let deltaYawDeg = deltaYaw * toDeg
                        let maxDeltaDeg = maxDelta * toDeg
                        // Yaw of a direction on XY, with +Y as 0.
                        let curYawDeg = atan2(cur.x, cur.y) * toDeg
                        let desiredYawDeg = atan2(desired.x, desired.y) * toDeg
                        let headingYawDeg = thirdRig.yawRad * toDeg
                        let headingForwardYawDeg = atan2(headingForwardXY.x, headingForwardXY.y) * toDeg

                        // Also compute pivot-eye forward yaw for comparison (this can drift due to spring/lag).
                        let pivot = thirdRig.pivot(for: motor.position, worldUp: worldUp)
                        var pivotEye = pivot - thirdRig.eye
                        pivotEye -= worldUp * simd_dot(pivotEye, worldUp)
                        let peLen2 = simd_length_squared(pivotEye)
                        let pivotEyeYawDeg: Float = (peLen2 > 1e-10)
                            ? (atan2(pivotEye.x, pivotEye.y) * toDeg)
                            : 0

                        print("[ThirdFacingDbg]"
                              + " mode=\(thirdFacingMode.rawValue)"
                              + " moveInput=(\(moveInput.x),\(moveInput.y))"
                              + " headingYawDeg=\(headingYawDeg)"
                              + " headingForwardYawDeg=\(headingForwardYawDeg)"
                              + " pivotEyeYawDeg=\(pivotEyeYawDeg)"
                              + " curYawDeg=\(curYawDeg)"
                              + " desiredYawDeg=\(desiredYawDeg)"
                              + " deltaYawDeg=\(deltaYawDeg)"
                              + " maxDeltaDeg=\(maxDeltaDeg)")
                    }
#endif

                    if abs(deltaYaw) > 1e-7 {
                        let q = simd_quatf(angle: deltaYaw, axis: worldUp)
                        objectOrientation = simd_normalize(q * objectOrientation)
                    }
                }
            }

            // Update camera follow after moving the entity.
            // Note: both collider modes write the authoritative position back to `world.transforms[characterEntity]`,
            // so `objectPosition` is the correct pivot source.
            let pivotAfterMove = thirdRig.pivot(for: objectPosition, worldUp: worldUp)
            thirdRig.step(pivot: pivotAfterMove, dt: fixedDt, worldUp: worldUp)

            world.physics.simAccumulator -= fixedDt
            steps += 1
        }

        if steps == maxSteps {
            // Avoid spiral-of-death if dt is too large; drop remainder.
            world.physics.simAccumulator = 0
        }

        // WorldPhysicsSystem already wrote position back to `world.transforms` (render reads `objectPosition` from World).
    }

    /// Build a no-roll camera orientation that looks from `eye` to `center` with up aligned to `worldUp`.
    /// Returns nil when the basis is degenerate.
    private func makeNoRollOrientation(
        eye: SIMD3<Float>,
        center: SIMD3<Float>,
        worldUp: SIMD3<Float>
    ) -> simd_quatf? {
        let eps: Float = 1e-10

        // Forward: eye -> center.
        var f = center - eye
        let fLen2 = simd_length_squared(f)
        if fLen2 <= eps { return nil }
        f /= sqrt(fLen2)

        let upW = simd_normalize(worldUp)

        // Desired up (no roll): worldUp projected onto plane orthogonal to forward.
        var uProj = upW - f * simd_dot(upW, f)
        var uLen2 = simd_length_squared(uProj)

        if uLen2 <= eps {
            // Choose a fallback axis not parallel to forward.
            let axX = SIMD3<Float>(1, 0, 0)
            let axY = SIMD3<Float>(0, 1, 0)
            let axZ = SIMD3<Float>(0, 0, 1)
            let dx = abs(simd_dot(f, axX))
            let dy = abs(simd_dot(f, axY))
            let dz = abs(simd_dot(f, axZ))
            let safeAxis: SIMD3<Float> = (dx <= dy && dx <= dz) ? axX : ((dy <= dz) ? axY : axZ)
            uProj = safeAxis - f * simd_dot(safeAxis, f)
            uLen2 = simd_length_squared(uProj)
            if uLen2 <= eps { return nil }
        }

        let u = uProj / sqrt(uLen2)

        // Right: forward × up (RH so that right×forward = up).
        var r = simd_cross(f, u)
        let rLen2 = simd_length_squared(r)
        if rLen2 <= eps { return nil }
        r /= sqrt(rLen2)

        // Recompute up to ensure orthonormal basis.
        var up = simd_cross(r, f)
        let upLen2 = simd_length_squared(up)
        if upLen2 > eps { up /= sqrt(upLen2) }

        // Local axes are (right, forward, up) = (+X, +Y, +Z).
        let m = simd_float3x3(columns: (r, f, up))
        return simd_normalize(simd_quatf(m))
    }

    private func updateOrbit(
        input: InputSystem.InputSnapshot,
        viewportRectPxTopLeft: CGRect
    ) {
#if os(macOS)
        // 3.4) Arrow keys: move the STL object (switchable mapping strategies).
        // - Mapping is switchable via `arrowMoveMapping`.
        // - Default: projectedXYForwardRight
        //   - ←/→: camera-right projected onto world XY plane
        //   - ↑/↓: camera-forward projected onto world XY plane
        // - Legacy: cameraRightUp uses camera.right/camera.up.
        // Notes:
        // - world XY plane: planeNormal=(0,0,1).
        // - When camera.forward projects to ~0 (near plane normal), we reuse `cachedMoveForwardXY` for stability.
        // - Key codes: left=123, right=124, down=125, up=126 (macOS NSEvent.keyCode)
        do {
#if DEBUG
            // Debug toggle: press 'M' to switch mapping strategies.
            let toggleKeyCode = 46 // 'M' on typical macOS hardware key codes.
            if input.pressedKeys.contains(toggleKeyCode), !prevPressedKeys.contains(toggleKeyCode) {
                arrowMoveMapping = (arrowMoveMapping == .cameraRightUp) ? .projectedXYForwardRight : .cameraRightUp
                print("[ArrowMove] mapping=\(arrowMoveMapping)")
            }
#endif
            let step = arrowKeyMoveStepPerDistance * camera.distance

            var mx: Float = 0
            var my: Float = 0
            if input.pressedKeys.contains(123) { mx -= 1 } // left
            if input.pressedKeys.contains(124) { mx += 1 } // right
            if input.pressedKeys.contains(125) { my -= 1 } // down = backward
            if input.pressedKeys.contains(126) { my += 1 } // up   = forward
            if mx == 0, my == 0 {
                // No arrow key pressed.
                // Note: `break` is not allowed for exiting a `do {}` block; use a normal branch instead.
            } else {
                let basisRight: SIMD3<Float>
                let basisForward: SIMD3<Float>
                switch arrowMoveMapping {
                case .cameraRightUp:
                    basisRight = camera.right
                    basisForward = camera.up

                case .projectedXYForwardRight:
                    let planeNormal = SIMD3<Float>(0, 0, 1)

                    // Forward on XY: project camera.forward onto plane with normal=planeNormal.
                    var f = camera.forward
                    f -= planeNormal * simd_dot(f, planeNormal)
                    let fLen2 = simd_length_squared(f)
                    if fLen2 > 1e-10 {
                        cachedMoveForwardXY = f / sqrt(fLen2)
                    }
                    let forwardXY = cachedMoveForwardXY
                    // RH Z-up: right = forward × up.
                    let rightXY = simd_normalize(simd_cross(forwardXY, planeNormal))

                    basisRight = rightXY
                    basisForward = forwardXY
                }

                objectPosition += basisRight * (mx * step) + basisForward * (my * step)
            }
        }
#endif

#if os(macOS)
        // 3.5) Object manipulation (macOS only)
        // - Right mouse drag: rotate object using camera screen axes.
        // - Shift + right mouse drag: translate object in camera plane (grab-pan at object depth).
        if input.pressedMouseButtons.contains(.right), input.pointerDeltaPx != .zero {
            let shiftDown = input.pressedKeys.contains(56) || input.pressedKeys.contains(60) // L/R Shift
            if shiftDown {
                if viewportRectPxTopLeft.size.width > 0, viewportRectPxTopLeft.size.height > 0 {
                    let currPx: CGPoint = {
                        if input.hasPointerPositionPx { return input.pointerPositionPx }
                        return .init(x: viewportRectPxTopLeft.midX, y: viewportRectPxTopLeft.midY)
                    }()
                    let prevPx = CGPoint(x: currPx.x - input.pointerDeltaPx.x,
                                         y: currPx.y - input.pointerDeltaPx.y)
                    if let r = computeGrabPanDelta(prevPx: prevPx,
                                                   currPx: currPx,
                                                   viewportRectPxTopLeft: viewportRectPxTopLeft,
                                                   anchorWorld: objectPosition) {
                        // For object motion, apply the inverse of the camera-pan delta so the object follows the cursor.
                        objectPosition -= r.deltaWorld
                    }
                }
            } else {
                // Object rotation is the inverse of camera orbit (direct manipulation feel).
                let yawRad = Float(input.pointerDeltaPx.x) * orbitConfig.rotationSpeedRadPerPx
                let pitchRad = -Float(input.pointerDeltaPx.y) * orbitConfig.rotationSpeedRadPerPx
                rotateObject(yawRadians: yawRad, pitchRadians: pitchRad)
            }
        }
#endif

    }

    private func computeGrabPanDelta(
        prevPx: CGPoint,
        currPx: CGPoint,
        viewportRectPxTopLeft vp: CGRect,
        anchorWorld: SIMD3<Float>
    ) -> (deltaVS: SIMD3<Float>, deltaWorld: SIMD3<Float>, zPlaneVS: Float)? {
        let w = Float(vp.size.width)
        let h = Float(vp.size.height)
        if w <= 1 || h <= 1 { return nil }

        let aspect = w / h
        let tanHalfFovY = tan(lens.fovYRadians * 0.5)
        let tanHalfFovX = tanHalfFovY * aspect

        func rayDirVS(fromPx p: CGPoint) -> SIMD3<Float>? {
            let lx = Float(p.x - vp.origin.x)
            let ly = Float(p.y - vp.origin.y)
            if lx.isNaN || ly.isNaN { return nil }
            let ndcX = (2 * (lx / w)) - 1
            let ndcY = 1 - (2 * (ly / h))
            // View-space forward is -Z (objects in front have -z).
            var d = SIMD3<Float>(ndcX * tanHalfFovX, ndcY * tanHalfFovY, -1)
            let len2 = simd_length_squared(d)
            if len2 < 1e-12 { return nil }
            d /= sqrt(len2)
            return d
        }

        guard let d0 = rayDirVS(fromPx: prevPx),
              let d1 = rayDirVS(fromPx: currPx) else { return nil }

        let view = camera.viewMatrix
        let av4 = view * SIMD4<Float>(anchorWorld.x, anchorWorld.y, anchorWorld.z, 1)
        let zPlane = av4.z
        if abs(zPlane) < 1e-8 { return nil }

        let denom0 = d0.z
        let denom1 = d1.z
        if abs(denom0) < 1e-6 || abs(denom1) < 1e-6 { return nil }
        let t0 = zPlane / denom0
        let t1 = zPlane / denom1
        if t0 <= 0 || t1 <= 0 { return nil }

        let p0 = d0 * t0
        let p1 = d1 * t1
        let deltaVS = p0 - p1

        // Convert view-space translation into world-space using camera basis.
        let deltaWorld = camera.right * deltaVS.x + camera.up * deltaVS.y
        return (deltaVS, deltaWorld, zPlane)
    }

    private func rotateObject(yawRadians: Float, pitchRadians: Float) {
        if yawRadians != 0 {
            let axis = simd_normalize(camera.up)
            objectOrientation = simd_normalize(simd_quatf(angle: yawRadians, axis: axis) * objectOrientation)
        }
        if pitchRadians != 0 {
            let axis = simd_normalize(camera.right)
            objectOrientation = simd_normalize(simd_quatf(angle: pitchRadians, axis: axis) * objectOrientation)
        }
    }

    private func updateViewMatrix() {
        switch cameraMode {
        case .orbit:
            frameState.viewMatrix = camera.viewMatrix
        case .fly:
            frameState.viewMatrix = flyCamera.viewMatrix
        case .thirdPerson:
            let worldUp = SIMD3<Float>(0, 0, 1)
            let pivot = thirdRig.pivot(for: objectPosition, worldUp: worldUp)
            frameState.viewMatrix = thirdRig.viewMatrix(pivot: pivot, worldUp: worldUp)
        }
        frameState.modelMatrix = objectModelMatrix
    }

    // MARK: - Debug menu (data-driven)

    func debugMenuSections() -> [DebugMenuSection] {
        [
            DebugMenuSection(
                id: "nier2b.camera",
                title: "相机 / Camera",
                order: 90,
                nodes: { [weak self] in
                    self?.debugMenuCameraNodes() ?? []
                }
            ),
            DebugMenuSection(
                id: "nier2b.render",
                title: "渲染 / Render",
                order: 100,
                nodes: { [weak self] in
                    self?.debugMenuRenderNodes() ?? []
                }
            ),
        ]
    }

    private func debugMenuCameraNodes() -> [DebugMenuNode] {
        [
            .toggleBool(
                id: "nier2b.camera.fly",
                title: "飞行相机 / Fly (F)",
                get: { [weak self] in
                    self?.cameraMode == .fly
                },
                set: { [weak self] newValue in
                    self?.setFlyEnabled(newValue)
                }
            ),
            .toggleBool(
                id: "nier2b.camera.thirdPerson",
                title: "第三人称 / Third Person (T)",
                get: { [weak self] in
                    self?.cameraMode == .thirdPerson
                },
                set: { [weak self] newValue in
                    self?.setThirdPersonEnabled(newValue, pressedKeysForSync: [])
                }
            ),
        ]
    }

    private func debugMenuRenderNodes() -> [DebugMenuNode] {
        [
            .toggleBool(
                id: "nier2b.render.axes",
                title: "显示坐标轴 (Axes)",
                get: { [weak self] in
                    guard let self,
                          let r = self.world.renderables[self.characterEntity] else { return false }
                    return r.debugDrawAxes
                },
                set: { [weak self] newValue in
                    guard let self,
                          var r = self.world.renderables[self.characterEntity] else { return }
                    r.debugDrawAxes = newValue
                    self.world.renderables[self.characterEntity] = r
                }
            ),
            .toggleBool(
                id: "nier2b.render.skeleton",
                title: "显示骨架 (Skeleton)",
                get: { [weak self] in
                    guard let self,
                          let r = self.world.renderables[self.characterEntity] else { return false }
                    return r.debugDrawSkeleton
                },
                set: { [weak self] newValue in
                    guard let self,
                          var r = self.world.renderables[self.characterEntity] else { return }
                    r.debugDrawSkeleton = newValue
                    self.world.renderables[self.characterEntity] = r
                }
            ),
            .selectOne(
                id: "nier2b.render.skeletonStyle",
                title: "骨骼样式 (Skeleton Style)",
                options: [
                    DebugMenuOption(id: "lines", title: "线段 / Lines"),
                    DebugMenuOption(id: "rods3d", title: "粗骨骼 / Rods3D"),
                    DebugMenuOption(id: "octahedral", title: "八面体 / Octahedral"),
                ],
                get: { [weak self] in
                    guard let self,
                          let r = self.world.renderables[self.characterEntity] else { return "lines" }
                    switch r.debugSkeletonStyle {
                    case .lines:
                        return "lines"
                    case .rods3D:
                        return "rods3d"
                    case .rods3DJointSpheres:
                        // Game-side debug menu doesn't expose joint spheres yet; treat as Rods3D.
                        return "rods3d"
                    case .rods3DJointSpheresFixedWorld:
                        // Game-side debug menu doesn't expose fixed-world joint spheres yet; treat as Rods3D.
                        return "rods3d"
                    case .octahedral3D:
                        return "octahedral"
                    }
                },
                set: { [weak self] newValue in
                    guard let self,
                          var r = self.world.renderables[self.characterEntity] else { return }
                    switch newValue {
                    case "lines":
                        r.debugSkeletonStyle = .lines
                    case "rods3d":
                        r.debugSkeletonStyle = .rods3D(radiusModel: 0.03, sides: 10, capped: true)
                    case "octahedral":
                        r.debugSkeletonStyle = .octahedral3D(radiusModel: 0.03)
                    default:
                        break
                    }
                    self.world.renderables[self.characterEntity] = r
                }
            ),
        ]
    }

    private func setFlyEnabled(_ enabled: Bool) {
        if enabled {
            guard cameraMode != .fly else { return }

            switch cameraMode {
            case .orbit:
                cameraMode = .fly
                flyCamera.position = camera.eye
                flyCamera.orientation = camera.orientation

            case .thirdPerson:
                cameraMode = .fly
                let worldUp = SIMD3<Float>(0, 0, 1)
                let pivot = thirdRig.pivot(for: objectPosition, worldUp: worldUp)
                flyCamera.position = thirdRig.eye
                if let q = makeNoRollOrientation(eye: thirdRig.eye, center: pivot, worldUp: worldUp) {
                    flyCamera.orientation = q
                }

            case .fly:
                break
            }
        } else {
            guard cameraMode == .fly else { return }
            cameraMode = .orbit
            camera.setOrientation(flyCamera.orientation)
            camera.target = flyCamera.position + flyCamera.forward * camera.distance
        }
    }

    private func setThirdPersonEnabled(_ enabled: Bool, pressedKeysForSync: Set<InputSystem.KeyCode>) {
        if enabled {
            let prevMode = cameraMode
            guard prevMode != .thirdPerson else { return }

            cameraMode = .thirdPerson
            motor.reset(to: objectPosition, zeroVelocity: true)
            world.physics.simAccumulator = 0
            ThirdPersonControllerSystem.syncPrevPressedKeys(world: &world, entity: characterEntity, pressedKeys: pressedKeysForSync)

            let worldUp = SIMD3<Float>(0, 0, 1)
            let pivot = thirdRig.pivot(for: objectPosition, worldUp: worldUp)
            let eye: SIMD3<Float> = (prevMode == .fly) ? flyCamera.position : camera.eye
            thirdRig.syncFromCurrentView(eye: eye, pivot: pivot, worldUp: worldUp)
            // Prevent spring instability when frame dt is large (e.g. ragdoll heavy frames).
            thirdRig.eyeVelocity = .zero

            syncCharacterBodyFromObjectPosition()
        } else {
            guard cameraMode == .thirdPerson else { return }

            let worldUp = SIMD3<Float>(0, 0, 1)
            let pivot = thirdRig.pivot(for: objectPosition, worldUp: worldUp)
            cameraMode = .orbit
            camera.target = pivot
            let dir = pivot - thirdRig.eye
            let dist = simd_length(dir)
            if dist > 1e-6 {
                camera.distance = dist
                if let q = makeNoRollOrientation(eye: thirdRig.eye, center: pivot, worldUp: worldUp) {
                    camera.setOrientation(q)
                }
            }
        }
    }

    private func syncCharacterBodyFromObjectPosition() {
        switch characterCollisionMode {
        case .sphere:
            if var sb = world.physics.sphereBodies[characterEntity] {
                sb.body.position = objectPosition
                sb.body.position.z = max(sb.body.radius, sb.body.position.z)
                sb.body.velocity = .zero
                world.physics.sphereBodies[characterEntity] = sb
                var t = world.transforms[characterEntity] ?? .identity
                t.position = sb.body.position
                world.transforms[characterEntity] = t
            }
        case .colProxyCompoundOBB:
            if var cb = world.physics.collisionProxyCharacters[characterEntity] {
                cb.velocity = .zero
                world.physics.collisionProxyCharacters[characterEntity] = cb
            }
        }
    }

    /// Preview focus point (WORLD space) for menu 3D previews.
    ///
    /// Used by `EngineRuntime` to build orthographic 3-view cameras in a menu page.
    var menuPreviewFocusWorld: SIMD3<Float> {
        objectPosition
    }

    func onMenuVisibilityChanged(isVisible: Bool, rawPressedKeys: Set<InputSystem.KeyCode>) {
#if os(macOS)
        // Prevent edge-triggered toggles from firing when closing the menu while keys are held.
        if !isVisible {
            prevPressedKeys = rawPressedKeys
        }
#endif
        if !isVisible {
            ThirdPersonControllerSystem.syncPrevPressedKeys(world: &world, entity: characterEntity, pressedKeys: rawPressedKeys)
        }
    }

    var renderCamera: RenderCamera {
        RenderCamera(viewMatrix: frameState.viewMatrix, lens: lens)
    }

    var renderLighting: RenderLightingRig {
        world.lighting.renderRig
    }

    /// Engine hint: whether we want FPS-style pointer capture (lock cursor to center).
    /// Used by `EngineRuntime` to request platform pointer capture in Fly mode.
    var wantsPointerLockedToCenter: Bool {
        world.cameras.pointerCaptureWantsLockedCenter[cameraEntity] ?? (cameraMode == .fly || cameraMode == .thirdPerson)
    }

    var wantsVirtualController: Bool {
        cameraMode == .thirdPerson
    }

    var renderItems: [RenderItem] {
        RenderGatherSystem.gatherRenderItems(from: world)
    }

    var renderDebugLineBatches: [RenderLineBatch] {
        world.debugDraw.lineBatches
    }

    func renderOutput(display: PresentationSystem.DisplayState, viewportLayout: ViewportSystem.ViewportLayout) -> SceneRenderOutput {
        _ = display
        _ = viewportLayout
        return SceneRenderOutput(
            mainCamera: renderCamera,
            mainLighting: renderLighting,
            mainItems: renderItems,
            mainDebugLineBatches: renderDebugLineBatches,
            extraPasses: []
        )
    }
}

