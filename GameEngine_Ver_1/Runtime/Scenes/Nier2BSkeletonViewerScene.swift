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

    // MARK: - Debug (joint index labels)
    private var debugShowJointIndices: Bool = false
    private var debugHighlightPickedSegment: Bool = true
    private var debugHoveredPickJointIndex: Int? = nil
    private var cachedIndexLabelScale: CGFloat = 0
    private var cachedIndexLabels: [(text: String, size: CGSize)] = []
    private var cachedSkeletonDebugData: GltfSkeletonDebugLoader.SkeletonDebugData? = nil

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
                            id: "viewer.nier2b.skeleton.pickSegHighlight",
                            title: "高亮命中骨骼段 / Highlight Picked Segment",
                            get: { [weak self] in self?.debugHighlightPickedSegment ?? true },
                            set: { [weak self] v in self?.debugHighlightPickedSegment = v }
                        ),
                        .toggleBool(
                            id: "viewer.nier2b.skeleton.jointIndices",
                            title: "显示骨骼编号 / Show Bone Indices",
                            get: { [weak self] in self?.debugShowJointIndices ?? false },
                            set: { [weak self] v in self?.debugShowJointIndices = v }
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
    func setHoveredPickJointIndex(_ jointIndex: Int?) {
        debugHoveredPickJointIndex = jointIndex
    }

    func buildOverlayUI(ctx: SceneOverlayUIContext) -> RenderUIDrawList? {
        let selected = world.renderables[ownerEntity]?.debugSelectedSkeletonBone
        let wantsSegmentHighlight = debugHighlightPickedSegment && (debugHoveredPickJointIndex != nil || selected != nil)
        guard debugShowJointIndices || wantsSegmentHighlight else { return nil }
        guard let r = world.renderables[ownerEntity], r.debugDrawSkeleton else { return nil }

        // Load (and cache) skeleton debug data once.
        if cachedSkeletonDebugData == nil {
            if case .glb(let name) = r.mesh {
                cachedSkeletonDebugData = GltfSkeletonDebugLoader.loadSkeletonDebugDataFromGlb(resourceName: name)
            }
        }
        guard let skel = cachedSkeletonDebugData else { return nil }

        let vp = ctx.mainViewportRectPxTopLeft
        if vp.width <= 1 || vp.height <= 1 { return nil }

        // Cache label sizes per UI scale to avoid measuring every frame.
        let s = max(1.0, ctx.display.scale)
        if abs(s - cachedIndexLabelScale) > 0.01 || cachedIndexLabels.count != skel.jointParents.count {
            cachedIndexLabelScale = s
            cachedIndexLabels.removeAll(keepingCapacity: true)
            cachedIndexLabels.reserveCapacity(skel.jointParents.count)
            for i in 0..<skel.jointParents.count {
                let t = String(i)
                let sz = ctx.fontAtlas.measure(text: t)
                cachedIndexLabels.append((t, sz))
            }
        }

        let aspect = Float(vp.width / vp.height)
        let proj = lens.projectionMatrix(aspect: aspect)
        let modelMatrix = (world.transforms[ownerEntity] ?? Transform.identity).matrix
        let mvp = proj * orbitRig.viewMatrix * modelMatrix

        // Compute joint positions in MODEL space, matching Renderer picking path:
        // - Start from bind positions.
        // - Apply rest-pose joint matrices (MODEL space) when available.
        let bindPos = skel.jointBindPositionsModel
        let jm = skel.jointMatricesRestPose
        let useJM = (jm.count == bindPos.count)

        @inline(__always)
        func projectToScreenPx(_ pModel: SIMD3<Float>) -> CGPoint? {
            let hp = simd_mul(mvp, SIMD4<Float>(pModel.x, pModel.y, pModel.z, 1))
            if hp.w <= 1e-6 { return nil }
            let ndc = hp / hp.w
            // Cull points far outside (cheap).
            if !ndc.x.isFinite || !ndc.y.isFinite { return nil }
            let x01 = CGFloat(ndc.x * 0.5 + 0.5)
            let y01 = CGFloat(ndc.y * 0.5 + 0.5)
            if x01 < -0.25 || x01 > 1.25 || y01 < -0.25 || y01 > 1.25 { return nil }
            let px = vp.minX + x01 * vp.width
            let py = vp.minY + (1.0 - y01) * vp.height
            return CGPoint(x: px, y: py)
        }

        var b = RenderUIBuilder(fontAtlas: ctx.fontAtlas)
        let highlightColorHover = SIMD4<Float>(0.10, 0.80, 1.0, 0.95)
        let highlightColorSelected = SIMD4<Float>(1.0, 0.92, 0.10, 0.95)
        let highlightShadow = SIMD4<Float>(0, 0, 0, 0.55)
        let textColor = SIMD4<Float>(1, 0.25, 0.15, 0.95)
        let bgColor = SIMD4<Float>(0, 0, 0, 0.55)
        let padPx: CGFloat = 2 * s
        let lineThick: CGFloat = max(2, 4 * s)
        let dotR: CGFloat = max(2, 4 * s)

        // Highlight the picked segment (parent->child) in screen-space to make hit-testing intuitive.
        if wantsSegmentHighlight {
            let parents = skel.jointParents
            let count = bindPos.count
            if parents.count == count {
                if let j = debugHoveredPickJointIndex ?? selected, j >= 0, j < count {
                    let pIdx = parents[j]
                    if pIdx >= 0, pIdx < count {
                        let a = jointPosModel(pIdx)
                        let c = jointPosModel(j)
                        if let sa = projectToScreenPx(a), let sc = projectToScreenPx(c) {
                            // Shadow + colored line.
                            b.addLineSegment(from: sa, to: sc, thickness: lineThick + 2, color: highlightShadow)
                            let col = (debugHoveredPickJointIndex != nil) ? highlightColorHover : highlightColorSelected
                            b.addLineSegment(from: sa, to: sc, thickness: lineThick, color: col)
                            b.addFilledCircle(centerPx: sa, radiusPx: dotR + 1, color: highlightShadow)
                            b.addFilledCircle(centerPx: sc, radiusPx: dotR + 1, color: highlightShadow)
                            b.addFilledCircle(centerPx: sa, radiusPx: dotR, color: col)
                            b.addFilledCircle(centerPx: sc, radiusPx: dotR, color: col)
                        }
                    }
                }
            }
        }

        // Draw indices at BONE SEGMENT centers (parent->child midpoint), not at joint points.
        // This matches the user's visual expectation when clicking on rod-style bones.
        guard debugShowJointIndices else {
            let dl = b.finishDrawList()
            return dl.isEmpty ? nil : dl
        }

        let parents = skel.jointParents
        guard parents.count == bindPos.count else { return nil }

        @inline(__always)
        func jointPosModel(_ i: Int) -> SIMD3<Float> {
            let p0 = bindPos[i]
            if useJM {
                let hp = simd_mul(jm[i], SIMD4<Float>(p0.x, p0.y, p0.z, 1))
                return SIMD3<Float>(hp.x, hp.y, hp.z)
            }
            return p0
        }

        for i in 0..<bindPos.count {
            let pIdx = parents[i]
            if pIdx < 0 || pIdx >= bindPos.count { continue } // root has no segment

            let a = jointPosModel(pIdx)
            let c = jointPosModel(i)
            let mid = (a + c) * 0.5

            guard let sp = projectToScreenPx(mid) else { continue }
            let label = cachedIndexLabels[i] // segment is identified by child joint index (i)

            // Background rect for readability.
            let rect = CGRect(
                x: sp.x - label.size.width * 0.5 - padPx,
                y: sp.y - label.size.height * 0.5 - padPx,
                width: label.size.width + padPx * 2,
                height: label.size.height + padPx * 2
            )
            b.addFilledRect(rect, color: bgColor)
            b.addCenteredText(label.text, centerPx: sp, color: textColor)
        }

        let dl = b.finishDrawList()
        return dl.isEmpty ? nil : dl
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

