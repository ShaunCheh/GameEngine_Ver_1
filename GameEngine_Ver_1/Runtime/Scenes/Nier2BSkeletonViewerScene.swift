import CoreGraphics
import Foundation
import simd

/// Full-screen viewer: render the Nier2B character mesh with skeleton debug (lines / 3D rods).
///
/// Notes:
/// - Uses an orbit camera (drag to rotate; pinch/wheel to zoom depending on platform input mapping).
/// - Skeleton is drawn by `Renderer` as per-item debug lines (`debugDrawSkeleton`), using rest-pose joint matrices.
final class Nier2BSkeletonViewerScene: GameScene {
    let sceneId: String = "scene.viewer.nier2b.skeleton"
    let sceneTitle: String = "角色骨架 / Character Skeleton"

    var policy: SceneStackPolicy = .fullScreenViewerDefault()

    // MARK: - World (ECS-lite)

    private var world: World
    private let cameraEntity: EntityId
    private let ownerEntity: EntityId

    private let orbitConfig = OrbitCameraControllerConfig()
    private var lastConsumedInputSerial: UInt64 = 0

    // MARK: - Debug pick HUD (macOS)
    var debugPickHudEnabled: Bool = false
    var debugHoverPickEnabled: Bool = false

    private var orbitRig: OrbitCameraRig {
        get { world.cameras.orbitRigs[cameraEntity] ?? OrbitCameraRig(target: SIMD3<Float>(0, 0, 1.0), distance: 3.2) }
        set { world.cameras.orbitRigs[cameraEntity] = newValue }
    }

    private var lens: PerspectiveLens {
        get { world.cameras.lenses[cameraEntity] ?? PerspectiveLens() }
        set { world.cameras.lenses[cameraEntity] = newValue }
    }

    // MARK: - GameScene

    var wantsPointerLockedToCenter: Bool { false }

    init() {
        var w = World()

        let cam = w.createEntity()
        w.cameras.active = cam
        w.cameras.modes[cam] = .orbit
        w.cameras.pointerCaptureWantsLockedCenter[cam] = false
        w.cameras.lenses[cam] = PerspectiveLens()
        do {
            var rig = OrbitCameraRig(target: SIMD3<Float>(0, 0, 1.0), distance: 3.2)
            rig.rotate(yawRadians: 0, pitchRadians: -0.45)
            w.cameras.orbitRigs[cam] = rig
        }
        w.cameras.orbitInput[cam] = OrbitCameraInputState()
        w.cameras.flyCameras[cam] = FlyCamera()
        w.cameras.thirdPersonRigs[cam] = ThirdPersonCameraRig()
        w.cameras.headlights[cam] = HeadlightComponent.point()

        let lightingEntity = w.createEntity()
        w.lighting.ambients[lightingEntity] = AmbientComponent(intensity: 0.12)

        let owner = w.createEntity()
        w.transforms[owner] = Transform(position: SIMD3<Float>(0, 0, 0))
        w.renderables[owner] = RenderableComponent(
            mesh: .glb(name: "fbx-nier"),
            shading: .litLambert,
            skinningMode: .restPose,
            debugDrawAxes: false,
            debugDrawSkeleton: true,
            debugSkeletonStyle: .rods3D(radiusModel: 0.03, sides: 10, capped: true),
            debugSkeletonPickable: true,
            debugSelectedSkeletonBone: nil,
            debugShowSkeletonRotationGizmo: true
        )

        self.world = w
        self.cameraEntity = cam
        self.ownerEntity = owner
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
    }

    func renderOutput(display: PresentationSystem.DisplayState, viewportLayout: ViewportSystem.ViewportLayout) -> SceneRenderOutput {
        _ = display
        _ = viewportLayout
        return SceneRenderOutput(
            mainCamera: RenderCamera(viewMatrix: orbitRig.viewMatrix, lens: lens),
            mainLighting: world.lighting.renderRig,
            mainItems: RenderGatherSystem.gatherRenderItems(from: world),
            mainDebugLineBatches: [],
            extraPasses: []
        )
    }

    func debugMenuSections() -> [DebugMenuSection] {
        [
            DebugMenuSection(
                id: "viewer.nier2b.skeleton",
                title: "角色骨架 / Character Skeleton",
                order: 10,
                nodes: { [weak self] in
                    guard let self else { return [] }
                    return [
                        .toggleBool(
                            id: "viewer.nier2b.skeleton.pickHud",
                            title: "Pick HUD（指针标注）",
                            get: { [weak self] in self?.debugPickHudEnabled ?? false },
                            set: { [weak self] v in self?.debugPickHudEnabled = v }
                        ),
                        .toggleBool(
                            id: "viewer.nier2b.skeleton.hoverPick",
                            title: "Hover Pick（悬停取样）",
                            get: { [weak self] in self?.debugHoverPickEnabled ?? false },
                            set: { [weak self] v in self?.debugHoverPickEnabled = v }
                        ),
                        .toggleBool(
                            id: "viewer.nier2b.skeleton.drawSkeleton",
                            title: "显示骨架 / Show Skeleton",
                            get: { [weak self] in
                                guard let self else { return true }
                                return self.world.renderables[self.ownerEntity]?.debugDrawSkeleton ?? true
                            },
                            set: { [weak self] newValue in
                                guard let self else { return }
                                guard var r = self.world.renderables[self.ownerEntity] else { return }
                                r.debugDrawSkeleton = newValue
                                self.world.renderables[self.ownerEntity] = r
                            }
                        ),
                        .selectOne(
                            id: "viewer.nier2b.skeleton.style",
                            title: "骨骼样式 / Skeleton Style",
                            options: [
                                DebugMenuOption(id: "lines", title: "线段 / Lines"),
                                DebugMenuOption(id: "rods3d", title: "粗骨骼 / Rods3D"),
                                DebugMenuOption(id: "octahedral", title: "八面体 / Octahedral"),
                            ],
                            get: { [weak self] in
                                guard let self,
                                      let r = self.world.renderables[self.ownerEntity] else { return "rods3d" }
                                switch r.debugSkeletonStyle {
                                case .lines:
                                    return "lines"
                                case .rods3D:
                                    return "rods3d"
                                case .octahedral3D:
                                    return "octahedral"
                                }
                            },
                            set: { [weak self] newValue in
                                guard let self else { return }
                                guard var r = self.world.renderables[self.ownerEntity] else { return }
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
                                self.world.renderables[self.ownerEntity] = r
                            }
                        ),
                        .toggleBool(
                            id: "viewer.nier2b.skeleton.drawAxes",
                            title: "显示坐标轴 / Show Axes",
                            get: { [weak self] in
                                guard let self else { return false }
                                return self.world.renderables[self.ownerEntity]?.debugDrawAxes ?? false
                            },
                            set: { [weak self] newValue in
                                guard let self else { return }
                                guard var r = self.world.renderables[self.ownerEntity] else { return }
                                r.debugDrawAxes = newValue
                                self.world.renderables[self.ownerEntity] = r
                            }
                        ),
                    ]
                }
            )
        ]
    }
}

extension Nier2BSkeletonViewerScene {
    func acceptsPick(mesh: RenderMeshResource) -> Bool {
        guard let r = world.renderables[ownerEntity] else { return false }
        return r.mesh == mesh
    }

    func setSelectedSkeletonBone(_ jointIndex: Int?) {
        guard var r = world.renderables[ownerEntity] else { return }
        r.debugSelectedSkeletonBone = jointIndex
        world.renderables[ownerEntity] = r
#if DEBUG
        print("[Pick] viewer setSelectedSkeletonBone=\(jointIndex.map(String.init) ?? "nil")")
#endif
    }
}

