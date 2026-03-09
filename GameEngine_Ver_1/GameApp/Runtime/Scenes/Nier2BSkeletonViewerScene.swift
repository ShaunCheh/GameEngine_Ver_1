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

    enum DebugPickBackend: String, Equatable {
        case gpu
        case cpu
    }

    var debugPickBackend: DebugPickBackend = .cpu

    enum GizmoDragMode: String, Equatable {
        case delta
        case absolute
    }

    private var gizmoDragMode: GizmoDragMode = .delta

    enum GizmoPanelAnchorMode: String, Equatable {
        case followGizmo
        case freeFloating
    }

    // Panel position mode:
    // - followGizmo: attach panel near the gizmo (existing behavior)
    // - freeFloating: fixed top-right (safe area) placement
    //
    // NOTE: In freeFloating mode we intentionally do NOT support dragging the panel yet.
    private var gizmoPanelAnchorMode: GizmoPanelAnchorMode = .freeFloating
    enum GizmoTargetJoint: String, Equatable {
        case parent
        case child
    }

    private var gizmoTargetJoint: GizmoTargetJoint = .parent
    private var gizmoFacingMode: RenderGizmoFacingMode = .screen
    private var gizmoSnapStepDeg: Float = 15.0

#if DEBUG
    // Drag diagnostics: dump a limited number of frames while dragging to investigate jitter.
    private var debugGizmoDragLogRemaining: Int = 0
#endif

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

#if os(macOS)
    private var prevPressedMouseButtons: Set<InputSystem.MouseButton> = []
#endif

    private enum GizmoAxis: Equatable {
        case x
        case y
        case z
    }

    private struct GizmoFrame {
        var center: SIMD3<Float>
        var x: SIMD3<Float>
        var y: SIMD3<Float>
        var z: SIMD3<Float>
        var radius: Float
    }

    private struct GizmoDragState {
        var jointIndex: Int
        var axis: GizmoAxis
        /// Locked gizmo frame captured at drag start.
        ///
        /// Important: During dragging we must NOT recompute the frame from the current joint global,
        /// otherwise the frame rotates along with the joint and forms a feedback loop that can cause
        /// visible jitter (bone toggling between poses).
        var frame: GizmoFrame
        /// Locked rotation axis in the JOINT's local space (unit), captured at drag start.
        var axisLocal: SIMD3<Float>
        var startAngleRad: Float
        var prevAngleRad: Float
        var accumAngleRad: Float
        var appliedSnapAngleRad: Float
        var startExtraRot: simd_quatf
    }

    private var gizmoDragState: GizmoDragState? = nil
    private var gizmoHotAxis: GizmoAxis? = nil

    // Floating gizmo panel (screen-space sliders).
    private struct GizmoPanelDragState {
        var jointIndex: Int
        var axis: GizmoAxis
        var axisLocal: SIMD3<Float>
        var startExtraRot: simd_quatf
        var appliedAngleRad: Float
    }

    private var gizmoPanelDragState: GizmoPanelDragState? = nil
    /// One-frame flag to prevent click/touch release from becoming a bone pick.
    private var gizmoPanelReleasePending: Bool = false
    private var gizmoPanelRectPxTopLeft: CGRect = .zero
    private var gizmoPanelValueDegX: Float = 0
    private var gizmoPanelValueDegY: Float = 0
    private var gizmoPanelValueDegZ: Float = 0
    // Panel-derived highlight intent (computed during UI build).
    private var gizmoPanelHotAxis: GizmoAxis? = nil
    private var gizmoPanelActiveAxis: GizmoAxis? = nil

    // Skeleton edit state (bind locals + per-joint extra local rotations).
    private var cachedBindLocalModel: [simd_float4x4]? = nil
    private var cachedBindLocalTRS: [(t: SIMD3<Float>, r: simd_quatf, s: SIMD3<Float>)]? = nil
    private var cachedExtraLocalRot: [simd_quatf]? = nil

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
            debugSkeletonGizmoFacingMode: .screen,
            debugShowSkeletonRotationGizmo: true
        )

        self.world = w
        self.cameraEntity = cam
        self.ownerEntity = owner
    }

    func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect, assets: AssetManager) {
        // Important: InputSnapshot contains per-drain deltas; ensure we consume them once.
        guard input.serial != lastConsumedInputSerial else { return }
        lastConsumedInputSerial = input.serial

        // Clear one-frame release guard for the floating gizmo panel.
        if gizmoPanelReleasePending {
            gizmoPanelReleasePending = false
            gizmoPanelDragState = nil
            gizmoPanelValueDegX = 0
            gizmoPanelValueDegY = 0
            gizmoPanelValueDegZ = 0
            writeGizmoAxisHighlight(hot: gizmoHotAxis, active: nil)
        }

        // Keep renderer-facing gizmo anchor + facing mode in sync across ALL platforms.
        let selectedChild = world.renderables[ownerEntity]?.debugSelectedSkeletonBone
        let gizmoJoint: Int? = {
            guard let selectedChild else { return nil }
            _ = ensureSkeletonDebugLoadedIfNeeded(assets: assets)
            return resolveGizmoJointIndex(selectedChild: selectedChild)
        }()
        writeGizmoJointIndexToWorld(gizmoJoint)
        writeGizmoFacingModeToWorld(gizmoFacingMode)

#if os(macOS)
        // Gizmo drag state machine (macOS mouse).
        let leftWasDown = prevPressedMouseButtons.contains(.left)
        let leftIsDown = input.pressedMouseButtons.contains(.left)
        let leftPressedEdge = (!leftWasDown && leftIsDown)
        let leftReleasedEdge = (leftWasDown && !leftIsDown)
        prevPressedMouseButtons = input.pressedMouseButtons

        let shiftDown = input.pressedKeys.contains(56) || input.pressedKeys.contains(60) // L/R Shift
        let hasPointer = input.hasPointerPositionPx
        let pointerPx = input.pointerPositionPx

        // If pointer is over the floating panel, do not start/hover gizmo ring interactions.
        let pointerInPanel = hasPointer && gizmoPanelRectPxTopLeft.contains(pointerPx)

        if var st = gizmoDragState {
            // Release ends dragging.
            if leftReleasedEdge {
                gizmoDragState = nil
            } else if leftIsDown, hasPointer {
                if let angle = gizmoAngleAtPointerPx(pointerPx,
                                                     viewportRectPxTopLeft: viewportRectPxTopLeft,
                                                     frame: st.frame,
                                                     axis: st.axis) {
                    let twoPi = Float.pi * 2
                    @inline(__always) func wrapDelta(_ d: Float) -> Float {
                        var x = d
                        while x > Float.pi { x -= twoPi }
                        while x < -Float.pi { x += twoPi }
                        return x
                    }

                    let prevAngleBefore = st.prevAngleRad
                    let accumBefore = st.accumAngleRad
                    let delta = wrapDelta(angle - st.prevAngleRad)
                    st.prevAngleRad = angle
                    st.accumAngleRad += delta

                    let snapStep = max(1e-6, gizmoSnapStepDeg * (.pi / 180))

                    // NOTE: In absolute mode, `wrapDelta(angle - startAngleRad)` can flip sign near ±π,
                    // causing visible jitter. We log both the wrapped abs delta and the continuous accum delta.
                    let absDeltaWrapped = wrapDelta(angle - st.startAngleRad)
                    let absDeltaContinuous = st.accumAngleRad

                    let targetAngle: Float = {
                        switch gizmoDragMode {
                        case .delta:
                            if shiftDown {
                                return round(st.accumAngleRad / snapStep) * snapStep
                            }
                            return st.accumAngleRad
                        case .absolute:
                            if shiftDown {
                                return round(absDeltaWrapped / snapStep) * snapStep
                            }
                            return absDeltaWrapped
                        }
                    }()

                    switch gizmoDragMode {
                    case .delta:
                        let deltaApply = targetAngle - st.appliedSnapAngleRad
                        if abs(deltaApply) > 1e-7 {
                            applyGizmoRotationDelta(jointIndex: st.jointIndex, axisLocal: st.axisLocal, deltaAngleRad: deltaApply)
                            st.appliedSnapAngleRad = targetAngle
                        }
                    case .absolute:
                        if abs(targetAngle - st.appliedSnapAngleRad) > 1e-7 {
                            applyGizmoRotationAbsolute(jointIndex: st.jointIndex, axisLocal: st.axisLocal, angleRad: targetAngle, startExtraRot: st.startExtraRot)
                            st.appliedSnapAngleRad = targetAngle
                        }
                    }

#if DEBUG
                    if debugGizmoDragLogRemaining > 0 {
                        debugGizmoDragLogRemaining -= 1
                        let selChild = world.renderables[ownerEntity]?.debugSelectedSkeletonBone
                        let gJoint = world.renderables[ownerEntity]?.debugSkeletonGizmoJointIndex
                        let paletteCount = world.ragdolls.jointMatricesModel[ownerEntity]?.count ?? 0
                        func f3(_ x: Float) -> String { String(format: "%.3f", x) }
                        func deg(_ r: Float) -> String { String(format: "%.2f", r * 180 / .pi) }
                        print(
                            "[GizmoDrag]"
                                + " mode=\(gizmoDragMode.rawValue)"
                                + " targetJoint=\(gizmoTargetJoint.rawValue)"
                                + " selChild=\(selChild.map(String.init) ?? "nil")"
                                + " gizmoJoint=\(gJoint.map(String.init) ?? "nil")"
                                + " dragJoint=\(st.jointIndex)"
                                + " axis=\(st.axis)"
                                + " shift=\(shiftDown)"
                                + " angleRad=\(f3(angle))(\(deg(angle))°)"
                                + " prevRad=\(f3(prevAngleBefore))"
                                + " deltaRad=\(f3(delta))"
                                + " accumBefore=\(f3(accumBefore)) accumNow=\(f3(st.accumAngleRad))"
                                + " absWrapped=\(f3(absDeltaWrapped)) absCont=\(f3(absDeltaContinuous))"
                                + " target=\(f3(targetAngle)) applied=\(f3(st.appliedSnapAngleRad))"
                                + " paletteCount=\(paletteCount)"
                        )
                    }
#endif

                    gizmoDragState = st
                }
            }
        } else {
            // Press edge: try to start gizmo drag if a joint is selected.
            if leftPressedEdge, hasPointer, !pointerInPanel {
                if let gizmoJoint,
                   let frame = gizmoFrameForJoint(gizmoJoint),
                   let axis = gizmoHitTestAxis(pointerPx,
                                               viewportRectPxTopLeft: viewportRectPxTopLeft,
                                               frame: GizmoFrame(center: frame.center, x: frame.x, y: frame.y, z: frame.z, radius: frame.radius)) {
                    ensureEditPoseCaches()
                    let startExtra = cachedExtraLocalRot?[gizmoJoint] ?? simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))
                    let lockedFrame = GizmoFrame(center: frame.center, x: frame.x, y: frame.y, z: frame.z, radius: frame.radius)

                    // Convert the chosen axis (MODEL space) into the joint's local space and lock it.
                    let axisModel: SIMD3<Float> = {
                        switch axis {
                        case .x: return lockedFrame.x
                        case .y: return lockedFrame.y
                        case .z: return lockedFrame.z
                        }
                    }()
                    let axisLocal: SIMD3<Float> = {
                        guard let jb = jointBasisModelForJoint(gizmoJoint) else {
                            switch axis {
                            case .x: return SIMD3<Float>(1, 0, 0)
                            case .y: return SIMD3<Float>(0, 1, 0)
                            case .z: return SIMD3<Float>(0, 0, 1)
                            }
                        }
                        var a = SIMD3<Float>(simd_dot(axisModel, jb.x),
                                             simd_dot(axisModel, jb.y),
                                             simd_dot(axisModel, jb.z))
                        let a2 = simd_length_squared(a)
                        if a2 > 1e-12 {
                            a /= sqrt(a2)
                            return a
                        }
                        switch axis {
                        case .x: return SIMD3<Float>(1, 0, 0)
                        case .y: return SIMD3<Float>(0, 1, 0)
                        case .z: return SIMD3<Float>(0, 0, 1)
                        }
                    }()

                    if let startAngle = gizmoAngleAtPointerPx(pointerPx,
                                                              viewportRectPxTopLeft: viewportRectPxTopLeft,
                                                              frame: lockedFrame,
                                                              axis: axis) {
                        gizmoDragState = GizmoDragState(
                            jointIndex: gizmoJoint,
                            axis: axis,
                            frame: lockedFrame,
                            axisLocal: axisLocal,
                            startAngleRad: startAngle,
                            prevAngleRad: startAngle,
                            accumAngleRad: 0,
                            appliedSnapAngleRad: 0,
                            startExtraRot: startExtra
                        )
                        gizmoHotAxis = nil
                    }
                }
            }

            // Hover highlight (when not dragging): update hot axis under the pointer.
            if hasPointer, !pointerInPanel, gizmoPanelDragState == nil, let gizmoJoint {
                let nextHot = gizmoHitTestAxis(pointerPx, viewportRectPxTopLeft: viewportRectPxTopLeft, jointIndex: gizmoJoint)
                if nextHot != gizmoHotAxis {
                    gizmoHotAxis = nextHot
                }
            } else if !pointerInPanel, gizmoHotAxis != nil {
                gizmoHotAxis = nil
            }
        }

        // On release, clear active highlight.
        if leftReleasedEdge {
            // keep state; highlight will be resolved below in the unified path
        }
#endif

        // Unified gizmo highlight (single authority write):
        // - If the panel is being dragged: highlight active slider axis.
        // - Else if pointer is inside panel: highlight hovered slider axis (or clear if none).
        // - Else: use ring hover / drag state.
        let desired: (hot: GizmoAxis?, active: GizmoAxis?) = {
            if let st = gizmoPanelDragState {
                return (hot: nil, active: st.axis)
            }
            if input.hasPointerPositionPx, gizmoPanelRectPxTopLeft.contains(input.pointerPositionPx) {
                if let a = gizmoPanelActiveAxis { return (hot: nil, active: a) }
                if let h = gizmoPanelHotAxis { return (hot: h, active: nil) }
                return (hot: nil, active: nil)
            }
            if let st = gizmoDragState { return (hot: nil, active: st.axis) }
            return (hot: gizmoHotAxis, active: nil)
        }()

        // Keep local state consistent with what we write.
        gizmoHotAxis = desired.hot
        writeGizmoAxisHighlight(hot: desired.hot, active: desired.active)

        // When dragging a gizmo ring, suppress camera orbit input (avoid interaction conflict).
        var camInput = input
        if gizmoDragState != nil || gizmoPanelDragState != nil {
            camInput.pointerDeltaPx = .zero
            camInput.scrollDelta = .zero
            camInput.magnificationDelta = 0
            camInput.rotationDeltaRad = 0
            camInput.touches = []
        }
        CameraControllerSystem.step(
            world: &world,
            input: camInput,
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

                    let debugGizmoNodes: [DebugMenuNode] = {
#if DEBUG
                        return [
                            .action(
                                id: "viewer.nier2b.skeleton.gizmoDragLog",
                                title: "打印 Gizmo 拖拽日志（120 帧）/ Dump Gizmo Drag Log (120 frames)",
                                run: { [weak self] in
                                    self?.debugGizmoDragLogRemaining = 120
                                }
                            ),
                        ]
#else
                        return []
#endif
                    }()

                    return [
                        .selectOne(
                            id: "viewer.nier2b.skeleton.pickBackend",
                            title: "Picking 后端 / Pick Backend",
                            options: [
                                DebugMenuOption(id: "gpu", title: "GPU (ID buffer)"),
                                DebugMenuOption(id: "cpu", title: "CPU (ray test)"),
                            ],
                            get: { [weak self] in
                                guard let self else { return "gpu" }
                                return self.debugPickBackend.rawValue
                            },
                            set: { [weak self] newValue in
                                guard let self else { return }
                                if let v = DebugPickBackend(rawValue: newValue) {
                                    self.debugPickBackend = v
                                }
                            }
                        ),
                        .selectOne(
                            id: "viewer.nier2b.skeleton.gizmoDragMode",
                            title: "Gizmo 拖动模式 / Gizmo Drag Mode",
                            options: [
                                DebugMenuOption(id: "delta", title: "增量 / Delta"),
                                DebugMenuOption(id: "absolute", title: "绝对 / Absolute"),
                            ],
                            get: { [weak self] in
                                guard let self else { return "delta" }
                                return self.gizmoDragMode.rawValue
                            },
                            set: { [weak self] newValue in
                                guard let self else { return }
                                if let v = GizmoDragMode(rawValue: newValue) {
                                    self.gizmoDragMode = v
                                }
                            }
                        ),
                        .selectOne(
                            id: "viewer.nier2b.skeleton.gizmoTargetJoint",
                            title: "Gizmo 作用关节 / Gizmo Target Joint",
                            options: [
                                DebugMenuOption(id: "parent", title: "Parent（推荐 / 默认）"),
                                DebugMenuOption(id: "child", title: "Child（段的远端关节）"),
                            ],
                            get: { [weak self] in
                                guard let self else { return "parent" }
                                return self.gizmoTargetJoint.rawValue
                            },
                            set: { [weak self] newValue in
                                guard let self else { return }
                                if let v = GizmoTargetJoint(rawValue: newValue) {
                                    self.gizmoTargetJoint = v
                                    // Update renderer gizmo anchor immediately.
                                    let selectedChild = self.world.renderables[self.ownerEntity]?.debugSelectedSkeletonBone
                                    let gizmoJoint = selectedChild.map { self.resolveGizmoJointIndex(selectedChild: $0) }
                                    self.writeGizmoJointIndexToWorld(gizmoJoint)
                                }
                            }
                        ),
                        .selectOne(
                            id: "viewer.nier2b.skeleton.gizmoFacingMode",
                            title: "Gizmo 朝向 / Gizmo Facing",
                            options: [
                                DebugMenuOption(id: "screen", title: "屏幕 / Screen (Billboard)"),
                                DebugMenuOption(id: "local", title: "骨骼 / Local"),
                            ],
                            get: { [weak self] in
                                guard let self else { return "screen" }
                                return self.gizmoFacingMode.rawValue
                            },
                            set: { [weak self] newValue in
                                guard let self else { return }
                                if let v = RenderGizmoFacingMode(rawValue: newValue) {
                                    self.gizmoFacingMode = v
                                    self.writeGizmoFacingModeToWorld(v)
                                }
                            }
                        ),
                        .selectOne(
                            id: "viewer.nier2b.skeleton.gizmoPanelAnchor",
                            title: "Gizmo 面板定位 / Gizmo Panel Anchor",
                            options: [
                                DebugMenuOption(id: "freeFloating", title: "自由浮动 / Free Floating（右上）"),
                                DebugMenuOption(id: "followGizmo", title: "跟随 Gizmo / Follow Gizmo"),
                            ],
                            get: { [weak self] in
                                guard let self else { return "freeFloating" }
                                return self.gizmoPanelAnchorMode.rawValue
                            },
                            set: { [weak self] newValue in
                                guard let self else { return }
                                if let v = GizmoPanelAnchorMode(rawValue: newValue) {
                                    self.gizmoPanelAnchorMode = v
                                }
                            }
                        ),
                    ]
                    + debugGizmoNodes
                    + [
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
                                case .rods3DJointSpheres:
                                    // Viewer menu doesn't expose spheres; treat as Rods3D.
                                    return "rods3d"
                                case .rods3DJointSpheresFixedWorld:
                                    // Viewer menu doesn't expose fixed-world spheres; treat as Rods3D.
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

    // MARK: - Gizmo interaction (CPU)

    @discardableResult
    private func ensureSkeletonDebugLoadedIfNeeded(assets: AssetManager) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
        if cachedSkeletonDebugData == nil {
            if let r = world.renderables[ownerEntity], case .glb(let name) = r.mesh {
                cachedSkeletonDebugData = assets.getOrLoadSkeletonDebugData(resourceName: name)
            }
        }
        return cachedSkeletonDebugData
    }

    /// Ensure an explicit skinning palette exists for the current skeleton.
    ///
    /// Requirement (this change set):
    /// - CPU picking + overlay highlight must use ONLY the current palette (no restPose fallback).
    /// - Therefore we initialize the palette to an equivalent rest pose if missing.
    private func ensureEditPaletteInitializedIfNeeded() {
        // Caller ensures skeleton debug is loaded when needed; we avoid IO here.
        guard let skel = cachedSkeletonDebugData else { return }
        let jointCount = skel.jointParents.count
        if let palette = world.ragdolls.jointMatricesModel[ownerEntity], palette.count == jointCount {
            return
        }
        // Build an initial palette from bind-local TRS + identity extra rotations.
        ensureEditPoseCaches()
        rebuildPaletteAndWriteToWorld()
    }

    private func resolveGizmoJointIndex(selectedChild: Int) -> Int {
        switch gizmoTargetJoint {
        case .child:
            return selectedChild
        case .parent:
            guard let skel = cachedSkeletonDebugData else { return selectedChild }
            let parents = skel.jointParents
            if selectedChild < 0 || selectedChild >= parents.count { return selectedChild }
            let p = parents[selectedChild]
            if p >= 0 && p < parents.count { return p }
            return selectedChild
        }
    }

    private func writeGizmoJointIndexToWorld(_ jointIndex: Int?) {
        guard var r = world.renderables[ownerEntity] else { return }
        r.debugSkeletonGizmoJointIndex = jointIndex
        world.renderables[ownerEntity] = r
    }

    private func writeGizmoFacingModeToWorld(_ mode: RenderGizmoFacingMode) {
        guard var r = world.renderables[ownerEntity] else { return }
        r.debugSkeletonGizmoFacingMode = mode
        world.renderables[ownerEntity] = r
    }

    private func ensureEditPoseCaches() {
        guard let skel = cachedSkeletonDebugData else { return }
        let jointCount = skel.jointParents.count
        guard jointCount > 0 else { return }

        if cachedExtraLocalRot == nil || cachedExtraLocalRot?.count != jointCount {
            cachedExtraLocalRot = Array(repeating: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1)), count: jointCount)
        }

        if cachedBindLocalModel == nil || cachedBindLocalModel?.count != jointCount {
            let parents = skel.jointParents
            let bindGlobals = skel.jointBindGlobalsModel
            guard parents.count == bindGlobals.count else { return }

            var bindLocal: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: jointCount)
            for j in 0..<jointCount {
                let p = parents[j]
                if p >= 0 && p < jointCount {
                    bindLocal[j] = simd_inverse(bindGlobals[p]) * bindGlobals[j]
                } else {
                    bindLocal[j] = bindGlobals[j]
                }
            }
            cachedBindLocalModel = bindLocal

            // Precompute TRS decomposition for stable edits.
            cachedBindLocalTRS = bindLocal.map { decomposeTRS($0) }
        }
    }

    private func decomposeTRS(_ m: simd_float4x4) -> (t: SIMD3<Float>, r: simd_quatf, s: SIMD3<Float>) {
        let t = SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        var x = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        var y = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        var z = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)

        let sx = max(1e-12, simd_length(x))
        let sy = max(1e-12, simd_length(y))
        let sz = max(1e-12, simd_length(z))
        let s = SIMD3<Float>(sx, sy, sz)

        x /= sx
        y = y - x * simd_dot(x, y)
        let yLen = max(1e-12, simd_length(y))
        y /= yLen
        z = simd_cross(x, y)

        let r3 = simd_float3x3(columns: (x, y, z))
        let r = simd_normalize(simd_quatf(r3))
        return (t, r, s)
    }

    private func rebuildPaletteAndWriteToWorld() {
        guard let skel = cachedSkeletonDebugData else { return }
        let jointCount = skel.jointParents.count
        guard jointCount > 0 else { return }
        guard let bindTRS = cachedBindLocalTRS, bindTRS.count == jointCount else { return }
        guard let extra = cachedExtraLocalRot, extra.count == jointCount else { return }

        let parents = skel.jointParents
        let invBind = skel.inverseBindMatrices
        guard parents.count == invBind.count else { return }

        var localAnimated: [simd_float4x4] = []
        localAnimated.reserveCapacity(jointCount)
        for j in 0..<jointCount {
            let trs = bindTRS[j]
            let rNew = simd_normalize(trs.r * extra[j])
            let m = simd_float4x4.translation(trs.t) * simd_float4x4.rotation(rNew) * simd_float4x4.scale(trs.s)
            localAnimated.append(m)
        }

        // Build children lists.
        var children: [[Int]] = Array(repeating: [], count: jointCount)
        children.reserveCapacity(jointCount)
        for j in 0..<jointCount {
            let p = parents[j]
            if p >= 0 && p < jointCount {
                children[p].append(j)
            }
        }

        var globalAnimated: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: jointCount)
        var did = Array(repeating: false, count: jointCount)
        var q: [Int] = []
        q.reserveCapacity(jointCount)

        for j in 0..<jointCount where parents[j] < 0 {
            globalAnimated[j] = localAnimated[j]
            did[j] = true
            q.append(j)
        }

        var qi = 0
        while qi < q.count {
            let cur = q[qi]
            qi += 1
            let g = globalAnimated[cur]
            for c in children[cur] {
                globalAnimated[c] = g * localAnimated[c]
                did[c] = true
                q.append(c)
            }
        }

        for j in 0..<jointCount where !did[j] {
            globalAnimated[j] = localAnimated[j]
        }

        var palette: [simd_float4x4] = []
        palette.reserveCapacity(jointCount)
        for j in 0..<jointCount {
            palette.append(globalAnimated[j] * invBind[j])
        }

        world.ragdolls.jointMatricesModel[ownerEntity] = palette
    }

    private func applyGizmoRotationDelta(jointIndex j: Int, axisLocal: SIMD3<Float>, deltaAngleRad: Float) {
        ensureEditPoseCaches()
        guard var extra = cachedExtraLocalRot, j >= 0, j < extra.count else { return }
        let dq = simd_quatf(angle: deltaAngleRad, axis: axisLocal)
        extra[j] = simd_normalize(extra[j] * dq)
        cachedExtraLocalRot = extra
        rebuildPaletteAndWriteToWorld()
    }

    private func applyGizmoRotationAbsolute(jointIndex j: Int, axisLocal: SIMD3<Float>, angleRad: Float, startExtraRot: simd_quatf) {
        ensureEditPoseCaches()
        guard var extra = cachedExtraLocalRot, j >= 0, j < extra.count else { return }
        let dq = simd_quatf(angle: angleRad, axis: axisLocal)
        extra[j] = simd_normalize(startExtraRot * dq)
        cachedExtraLocalRot = extra
        rebuildPaletteAndWriteToWorld()
    }

    private func jointBasisModelForJoint(_ jointIndex: Int) -> (x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>)? {
        guard let skel = cachedSkeletonDebugData else { return nil }
        let parents = skel.jointParents
        let bindGlobals = skel.jointBindGlobalsModel
        let jointCount = parents.count
        guard jointIndex >= 0,
              jointIndex < jointCount,
              jointCount == bindGlobals.count
        else { return nil }

        @inline(__always)
        func jointGlobalCurrent(_ j: Int) -> simd_float4x4 {
            if let palette = world.ragdolls.jointMatricesModel[ownerEntity], palette.count == jointCount {
                return palette[j] * bindGlobals[j]
            }
            return bindGlobals[j]
        }

        let gj = jointGlobalCurrent(jointIndex)
        var x = SIMD3<Float>(gj.columns.0.x, gj.columns.0.y, gj.columns.0.z)
        var y = SIMD3<Float>(gj.columns.1.x, gj.columns.1.y, gj.columns.1.z)
        let xLen2 = simd_length_squared(x)
        if xLen2 > 1e-12 { x /= sqrt(xLen2) } else { x = SIMD3<Float>(1, 0, 0) }
        y -= x * simd_dot(x, y)
        let yLen2 = simd_length_squared(y)
        if yLen2 > 1e-12 { y /= sqrt(yLen2) } else { y = SIMD3<Float>(0, 1, 0) }
        var z = simd_cross(x, y)
        let zLen2 = simd_length_squared(z)
        if zLen2 > 1e-12 { z /= sqrt(zLen2) } else { z = SIMD3<Float>(0, 0, 1) }
        return (x, y, z)
    }

    private func gizmoFrameForJoint(_ jointIndex: Int) -> (center: SIMD3<Float>, x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>, radius: Float)? {
        guard let skel = cachedSkeletonDebugData else { return nil }
        let parents = skel.jointParents
        let bindGlobals = skel.jointBindGlobalsModel
        let invBind = skel.inverseBindMatrices
        let jointCount = parents.count
        guard jointIndex >= 0,
              jointIndex < jointCount,
              jointCount == bindGlobals.count,
              bindGlobals.count == invBind.count
        else { return nil }

        // jointGlobalCurrent = (palette[j] * bindGlobals[j]) if palette exists; otherwise use bindGlobals (rest).
        @inline(__always)
        func jointGlobalCurrent(_ j: Int) -> simd_float4x4 {
            if let palette = world.ragdolls.jointMatricesModel[ownerEntity], palette.count == jointCount {
                return palette[j] * bindGlobals[j]
            }
            return bindGlobals[j]
        }

        let j = jointIndex
        let p = parents[j]
        let gj = jointGlobalCurrent(j)
        let gp: simd_float4x4? = (p >= 0 && p < jointCount) ? jointGlobalCurrent(p) : nil

        let posJ = SIMD3<Float>(gj.columns.3.x, gj.columns.3.y, gj.columns.3.z)
        let posP = gp.map { SIMD3<Float>($0.columns.3.x, $0.columns.3.y, $0.columns.3.z) } ?? posJ
        // Gizmo anchor: joint connection point (not bone segment midpoint).
        let center = posJ

        let (x, y, z): (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) = {
            switch gizmoFacingMode {
            case .local:
                // Orthonormal basis from gj.
                var x = SIMD3<Float>(gj.columns.0.x, gj.columns.0.y, gj.columns.0.z)
                var y = SIMD3<Float>(gj.columns.1.x, gj.columns.1.y, gj.columns.1.z)
                let xLen2 = simd_length_squared(x)
                if xLen2 > 1e-12 { x /= sqrt(xLen2) } else { x = SIMD3<Float>(1, 0, 0) }
                y -= x * simd_dot(x, y)
                let yLen2 = simd_length_squared(y)
                if yLen2 > 1e-12 { y /= sqrt(yLen2) } else { y = SIMD3<Float>(0, 1, 0) }
                var z = simd_cross(x, y)
                let zLen2 = simd_length_squared(z)
                if zLen2 > 1e-12 { z /= sqrt(zLen2) } else { z = SIMD3<Float>(0, 0, 1) }
                return (x, y, z)

            case .screen:
                // Billboard: use camera basis in MODEL space.
                let modelMatrix = (world.transforms[ownerEntity] ?? Transform.identity).matrix
                let viewModel = orbitRig.viewMatrix * modelMatrix
                let invViewModel = simd_inverse(viewModel)
                var right = SIMD3<Float>(invViewModel.columns.0.x, invViewModel.columns.0.y, invViewModel.columns.0.z)
                var up = SIMD3<Float>(invViewModel.columns.1.x, invViewModel.columns.1.y, invViewModel.columns.1.z)
                let r2 = simd_length_squared(right)
                if r2 > 1e-12 { right /= sqrt(r2) } else { right = SIMD3<Float>(1, 0, 0) }
                up -= right * simd_dot(right, up)
                let u2 = simd_length_squared(up)
                if u2 > 1e-12 { up /= sqrt(u2) } else { up = SIMD3<Float>(0, 1, 0) }
                var forward = simd_cross(right, up)
                let f2 = simd_length_squared(forward)
                if f2 > 1e-12 { forward /= sqrt(f2) } else { forward = SIMD3<Float>(0, 0, 1) }
                return (right, up, forward)
            }
        }()

        let boneLen = simd_length(posJ - posP)
        let radius: Float = {
            let minR: Float = 0.06
            let maxR: Float = 0.18
            let r = boneLen * 0.35
            return min(maxR, max(minR, r.isFinite ? r : minR))
        }()

        return (center, x, y, z, radius)
    }

    private func gizmoRayModel(positionPxTopLeft p: CGPoint, viewportRectPxTopLeft vp: CGRect) -> (ro: SIMD3<Float>, rd: SIMD3<Float>)? {
        guard vp.width > 1, vp.height > 1 else { return nil }
        let aspect = Float(vp.width / vp.height)
        let proj = lens.projectionMatrix(aspect: aspect)
        let modelMatrix = (world.transforms[ownerEntity] ?? Transform.identity).matrix
        let mvp = proj * orbitRig.viewMatrix * modelMatrix
        let invMvp = simd_inverse(mvp)

        let u = (p.x - vp.minX) / vp.width
        let v = (p.y - vp.minY) / vp.height
        let xNdc = Float(u * 2.0 - 1.0)
        let yNdc = Float(1.0 - v * 2.0)
        if !xNdc.isFinite || !yNdc.isFinite { return nil }

        let nearClip = SIMD4<Float>(xNdc, yNdc, 0.0, 1.0)
        let farClip = SIMD4<Float>(xNdc, yNdc, 1.0, 1.0)
        let n4 = simd_mul(invMvp, nearClip)
        let f4 = simd_mul(invMvp, farClip)
        if abs(n4.w) < 1e-10 || abs(f4.w) < 1e-10 { return nil }
        let n = SIMD3<Float>(n4.x / n4.w, n4.y / n4.w, n4.z / n4.w)
        let f = SIMD3<Float>(f4.x / f4.w, f4.y / f4.w, f4.z / f4.w)
        let d = f - n
        let d2 = simd_length_squared(d)
        if d2 < 1e-12 { return nil }
        let rd = d / sqrt(d2)
        return (n, rd)
    }

    private func writeGizmoAxisHighlight(hot: GizmoAxis?, active: GizmoAxis?) {
        guard var r = world.renderables[ownerEntity] else { return }
        func map(_ a: GizmoAxis?) -> RenderGizmoAxis? {
            switch a {
            case .none: return nil
            case .some(.x): return .x
            case .some(.y): return .y
            case .some(.z): return .z
            }
        }
        r.debugGizmoHotAxis = map(hot)
        r.debugGizmoActiveAxis = map(active)
        world.renderables[ownerEntity] = r
    }

    private func gizmoHitTestAxis(_ p: CGPoint, viewportRectPxTopLeft vp: CGRect, jointIndex j: Int) -> GizmoAxis? {
        guard let ray = gizmoRayModel(positionPxTopLeft: p, viewportRectPxTopLeft: vp) else { return nil }
        guard let frame = gizmoFrameForJoint(j) else { return nil }
        return gizmoHitTestAxis(p, viewportRectPxTopLeft: vp, ray: ray, frame: GizmoFrame(center: frame.center, x: frame.x, y: frame.y, z: frame.z, radius: frame.radius))
    }

    private func gizmoHitTestAxis(_ p: CGPoint, viewportRectPxTopLeft vp: CGRect, frame: GizmoFrame) -> GizmoAxis? {
        guard let ray = gizmoRayModel(positionPxTopLeft: p, viewportRectPxTopLeft: vp) else { return nil }
        return gizmoHitTestAxis(p, viewportRectPxTopLeft: vp, ray: ray, frame: frame)
    }

    private func gizmoHitTestAxis(_ p: CGPoint, viewportRectPxTopLeft vp: CGRect, ray: (ro: SIMD3<Float>, rd: SIMD3<Float>), frame: GizmoFrame) -> GizmoAxis? {
        _ = p
        _ = vp
        let ro = ray.ro
        let rd = ray.rd

        let band: Float = max(0.01, frame.radius * 0.18)

        func test(axis: GizmoAxis, normal: SIMD3<Float>) -> Float? {
            // Use closest point along the ray to the gizmo center, then project into the ring plane.
            // This stays stable when the ray is nearly parallel to the ring plane.
            let t = max(0, simd_dot(rd, (frame.center - ro)))
            let hit = ro + rd * t
            let v = hit - frame.center
            let vPlane = v - normal * simd_dot(normal, v)
            let rHit = simd_length(vPlane)
            let diff = abs(rHit - frame.radius)
            if diff <= band { return diff }
            return nil
        }

        var best: (axis: GizmoAxis, score: Float)? = nil
        if let s = test(axis: .x, normal: frame.x) { best = (axis: .x, score: s) }
        if let s = test(axis: .y, normal: frame.y) {
            if best == nil || s < best!.score { best = (axis: .y, score: s) }
        }
        if let s = test(axis: .z, normal: frame.z) {
            if best == nil || s < best!.score { best = (axis: .z, score: s) }
        }
        return best?.axis
    }

    private func gizmoAngleAtPointerPx(_ p: CGPoint, viewportRectPxTopLeft vp: CGRect, jointIndex j: Int, axis: GizmoAxis) -> Float? {
        guard let ray = gizmoRayModel(positionPxTopLeft: p, viewportRectPxTopLeft: vp) else { return nil }
        guard let frame = gizmoFrameForJoint(j) else { return nil }
        return gizmoAngleAtPointerPx(p, viewportRectPxTopLeft: vp, ray: ray, frame: GizmoFrame(center: frame.center, x: frame.x, y: frame.y, z: frame.z, radius: frame.radius), axis: axis)
    }

    private func gizmoAngleAtPointerPx(_ p: CGPoint, viewportRectPxTopLeft vp: CGRect, frame: GizmoFrame, axis: GizmoAxis) -> Float? {
        guard let ray = gizmoRayModel(positionPxTopLeft: p, viewportRectPxTopLeft: vp) else { return nil }
        return gizmoAngleAtPointerPx(p, viewportRectPxTopLeft: vp, ray: ray, frame: frame, axis: axis)
    }

    private func gizmoAngleAtPointerPx(
        _ p: CGPoint,
        viewportRectPxTopLeft vp: CGRect,
        ray: (ro: SIMD3<Float>, rd: SIMD3<Float>),
        frame: GizmoFrame,
        axis: GizmoAxis
    ) -> Float? {
        _ = p
        _ = vp

        let ro = ray.ro
        let rd = ray.rd

        let normal: SIMD3<Float> = {
            switch axis {
            case .x: return frame.x
            case .y: return frame.y
            case .z: return frame.z
            }
        }()

        // Stable angle computation: use closest point on ray to gizmo center, then project into ring plane.
        let t = max(0, simd_dot(rd, (frame.center - ro)))
        let hit = ro + rd * t
        let v = hit - frame.center
        let vPlane = v - normal * simd_dot(normal, v)
        let len2 = simd_length_squared(vPlane)
        if len2 < 1e-10 { return nil }

        switch axis {
        case .x:
            let cy = simd_dot(vPlane, frame.y)
            let cz = simd_dot(vPlane, frame.z)
            return atan2f(cz, cy)
        case .y:
            let cx = simd_dot(vPlane, frame.x)
            let cz = simd_dot(vPlane, frame.z)
            return atan2f(cz, cx)
        case .z:
            let cx = simd_dot(vPlane, frame.x)
            let cy = simd_dot(vPlane, frame.y)
            return atan2f(cy, cx)
        }
    }

    /// CPU picking: cast a ray from the given screen pixel into MODEL space and test against skeleton segments.
    ///
    /// Returns:
    /// - child joint index (i) for the hit bone segment (parent->child), matching the current GPU picking semantics.
    func cpuPickJointIndex(positionPxTopLeft p: CGPoint, viewportRectPxTopLeft vp: CGRect) -> Int? {
        guard let r = world.renderables[ownerEntity], r.debugDrawSkeleton else { return nil }
        guard vp.width > 1, vp.height > 1 else { return nil }

        if cachedSkeletonDebugData == nil {
            if case .glb(let name) = r.mesh {
                cachedSkeletonDebugData = GltfSkeletonDebugLoader.loadSkeletonDebugDataFromGlb(resourceName: name)
            }
        }
        guard let skel = cachedSkeletonDebugData else { return nil }

        let bindPos = skel.jointBindPositionsModel
        let parents = skel.jointParents
        guard bindPos.count == parents.count, !bindPos.isEmpty else { return nil }

        // Only use the current palette (explicit skinning matrices in MODEL space).
        ensureEditPaletteInitializedIfNeeded()
        guard let palette = world.ragdolls.jointMatricesModel[ownerEntity], palette.count == bindPos.count else {
            return nil
        }

        @inline(__always)
        func jointPosModel(_ i: Int) -> SIMD3<Float> {
            let p0 = bindPos[i]
            let hp = simd_mul(palette[i], SIMD4<Float>(p0.x, p0.y, p0.z, 1))
            return SIMD3<Float>(hp.x, hp.y, hp.z)
        }

        // Build a ray in MODEL space via unprojection with invMVP.
        let aspect = Float(vp.width / vp.height)
        let proj = lens.projectionMatrix(aspect: aspect)
        let modelMatrix = (world.transforms[ownerEntity] ?? Transform.identity).matrix
        let mvp = proj * orbitRig.viewMatrix * modelMatrix
        let invMvp = simd_inverse(mvp)

        let u = (p.x - vp.minX) / vp.width
        let v = (p.y - vp.minY) / vp.height
        let xNdc = Float(u * 2.0 - 1.0)
        let yNdc = Float(1.0 - v * 2.0)
        if !xNdc.isFinite || !yNdc.isFinite { return nil }

        let nearClip = SIMD4<Float>(xNdc, yNdc, 0.0, 1.0)
        let farClip = SIMD4<Float>(xNdc, yNdc, 1.0, 1.0)
        let n4 = simd_mul(invMvp, nearClip)
        let f4 = simd_mul(invMvp, farClip)
        if abs(n4.w) < 1e-10 || abs(f4.w) < 1e-10 { return nil }
        let n = SIMD3<Float>(n4.x / n4.w, n4.y / n4.w, n4.z / n4.w)
        let f = SIMD3<Float>(f4.x / f4.w, f4.y / f4.w, f4.z / f4.w)
        let d = f - n
        let d2 = simd_length_squared(d)
        if d2 < 1e-12 { return nil }
        let rd = d / sqrt(d2)
        let ro = n

        @inline(__always)
        func approxUniformScale(_ m: simd_float4x4) -> Float {
            let x = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
            let y = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
            let z = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
            let sx = simd_length(x)
            let sy = simd_length(y)
            let sz = simd_length(z)
            return max(1e-4, (sx + sy + sz) / 3)
        }

        // Pick radius in MODEL space (match GPU picking path).
        let baseRadius: Float = {
            let minR: Float = 0.02
            switch r.debugSkeletonStyle {
            case .lines:
                return minR
            case .rods3D(let radiusModel, _, _):
                return max(minR, radiusModel)
            case .rods3DJointSpheres(let rodRadiusModel, _, _, _, _):
                return max(minR, rodRadiusModel)
            case .rods3DJointSpheresFixedWorld(let rodRadiusWorld, _, _, _, _):
                return max(minR, rodRadiusWorld / approxUniformScale(modelMatrix))
            case .octahedral3D(let radiusModel):
                return max(minR, radiusModel)
            }
        }()

        @inline(__always)
        func clamp01(_ x: Float) -> Float { max(0, min(1, x)) }

        // Returns minimal distance^2 between ray (t>=0) and segment (u in [0,1]) and the corresponding t,u.
        @inline(__always)
        func closestRaySegment(ro: SIMD3<Float>, rd: SIMD3<Float>, a: SIMD3<Float>, b: SIMD3<Float>) -> (t: Float, u: Float, dist2: Float) {
            let d2 = b - a
            let e = simd_dot(d2, d2)
            if e < 1e-12 {
                // Degenerate segment: point distance.
                let w = a - ro
                let t = max(0, simd_dot(rd, w))
                let p = ro + rd * t
                let diff = p - a
                return (t, 0, simd_dot(diff, diff))
            }

            // Initial u from projecting ray origin onto segment.
            var u = clamp01(simd_dot(d2, (ro - a)) / e)
            var t: Float = 0

            // Iterate a couple of times to satisfy both clamps (good enough for debug picking).
            for _ in 0..<2 {
                let q = a + d2 * u
                t = max(0, simd_dot(rd, (q - ro)))
                let p = ro + rd * t
                u = clamp01(simd_dot(d2, (p - a)) / e)
            }

            let q = a + d2 * u
            let p = ro + rd * t
            let diff = p - q
            return (t, u, simd_dot(diff, diff))
        }

        var bestT: Float = .greatestFiniteMagnitude
        var bestJ: Int? = nil

        for i in 0..<bindPos.count {
            let pIdx = parents[i]
            if pIdx < 0 || pIdx >= bindPos.count { continue }
            let a = jointPosModel(pIdx)
            let b = jointPosModel(i)
            let ab = b - a
            let len2 = simd_length_squared(ab)
            if len2 < 1e-10 { continue }
            let len = sqrt(len2)
            let radius = min(baseRadius, len * 0.45)
            if radius <= 0 { continue }

            let c = closestRaySegment(ro: ro, rd: rd, a: a, b: b)
            if c.dist2 <= radius * radius, c.t < bestT {
                bestT = c.t
                bestJ = i
            }
        }

        return bestJ
    }

    func buildOverlayUI(ctx: SceneOverlayUIContext) -> RenderUIDrawList? {
        let selected = world.renderables[ownerEntity]?.debugSelectedSkeletonBone
        let wantsSegmentHighlight = debugHighlightPickedSegment && (debugHoveredPickJointIndex != nil || selected != nil)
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

        // Floating gizmo panel (interactive, uses ImmediateUI).
        gizmoPanelRectPxTopLeft = .zero
        gizmoPanelHotAxis = nil
        gizmoPanelActiveAxis = nil
        if r.debugShowSkeletonRotationGizmo, let selectedChild = selected {
            let gizmoJoint = resolveGizmoJointIndex(selectedChild: selectedChild)
            if let frame = gizmoFrameForJoint(gizmoJoint) {
                let aspect = Float(vp.width / vp.height)
                let proj = lens.projectionMatrix(aspect: aspect)
                let modelMatrix = (world.transforms[ownerEntity] ?? Transform.identity).matrix
                let mvp = proj * orbitRig.viewMatrix * modelMatrix

                @inline(__always)
                func projectToScreenPx(_ pModel: SIMD3<Float>) -> CGPoint? {
                    let hp = simd_mul(mvp, SIMD4<Float>(pModel.x, pModel.y, pModel.z, 1))
                    if hp.w <= 1e-6 { return nil }
                    let ndc = hp / hp.w
                    if !ndc.x.isFinite || !ndc.y.isFinite { return nil }
                    let x01 = CGFloat(ndc.x * 0.5 + 0.5)
                    let y01 = CGFloat(ndc.y * 0.5 + 0.5)
                    let px = vp.minX + x01 * vp.width
                    let py = vp.minY + (1.0 - y01) * vp.height
                    if !px.isFinite || !py.isFinite { return nil }
                    return CGPoint(x: px, y: py)
                }

                let s = max(1.0, ctx.display.scale)
                let ui = ctx.ui

                let panelW = min(max(260 * s, 1), vp.width * 0.55)
                let contentH = ui.style.padding * 2
                    + (ui.style.widgetHeight + ui.style.itemSpacing) * 3
                let panelH = ui.style.panelTitleHeight + contentH

                let panel: CGRect? = {
                    switch gizmoPanelAnchorMode {
                    case .followGizmo:
                        guard let centerPx = projectToScreenPx(frame.center) else { return nil }
                        let offsetX = (16 * s)
                        let offsetY = (-panelH * 0.5)
                        var panelX = centerPx.x + offsetX
                        var panelY = centerPx.y + offsetY

                        // Clamp into viewport region.
                        panelX = min(max(panelX, vp.minX + 8 * s), vp.maxX - panelW - 8 * s)
                        panelY = min(max(panelY, vp.minY + 8 * s), vp.maxY - panelH - 8 * s)
                        return CGRect(x: panelX, y: panelY, width: panelW, height: panelH)

                    case .freeFloating:
                        // NOTE: FreeFloating mode currently does NOT support dragging the panel;
                        // position is fixed (top-right) for now.
                        let safeTopPx = ctx.display.safeAreaInsets.top * s
                        let safeRightPx = ctx.display.safeAreaInsets.right * s
                        let marginPx = 12 * s
                        var x = ctx.windowSizePx.width - safeRightPx - marginPx - panelW
                        var y = safeTopPx + marginPx
                        // Clamp into the main viewport rect just in case.
                        x = min(max(x, vp.minX + 8 * s), vp.maxX - panelW - 8 * s)
                        y = min(max(y, vp.minY + 8 * s), vp.maxY - panelH - 8 * s)
                        return CGRect(x: x, y: y, width: panelW, height: panelH)
                    }
                }()

                if let panel {
                    gizmoPanelRectPxTopLeft = panel

                    let shiftDown = ctx.rawInput.pressedKeys.contains(56) || ctx.rawInput.pressedKeys.contains(60)
                    let snapStepRad = max(1e-6, gizmoSnapStepDeg * (.pi / 180))

                    func axisLocalForStart(axis: GizmoAxis, lockedFrame: GizmoFrame, jointIndex: Int) -> SIMD3<Float> {
                        let axisModel: SIMD3<Float> = {
                            switch axis {
                            case .x: return lockedFrame.x
                            case .y: return lockedFrame.y
                            case .z: return lockedFrame.z
                            }
                        }()
                        guard let jb = jointBasisModelForJoint(jointIndex) else {
                            switch axis {
                            case .x: return SIMD3<Float>(1, 0, 0)
                            case .y: return SIMD3<Float>(0, 1, 0)
                            case .z: return SIMD3<Float>(0, 0, 1)
                            }
                        }
                        var a = SIMD3<Float>(simd_dot(axisModel, jb.x),
                                             simd_dot(axisModel, jb.y),
                                             simd_dot(axisModel, jb.z))
                        let a2 = simd_length_squared(a)
                        if a2 > 1e-12 {
                            a /= sqrt(a2)
                            return a
                        }
                        switch axis {
                        case .x: return SIMD3<Float>(1, 0, 0)
                        case .y: return SIMD3<Float>(0, 1, 0)
                        case .z: return SIMD3<Float>(0, 0, 1)
                        }
                    }

                    func startPanelDrag(axis: GizmoAxis) {
                        ensureEditPoseCaches()
                        let startExtra = cachedExtraLocalRot?[gizmoJoint] ?? simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))
                        let locked = GizmoFrame(center: frame.center, x: frame.x, y: frame.y, z: frame.z, radius: frame.radius)
                        let axisLocal = axisLocalForStart(axis: axis, lockedFrame: locked, jointIndex: gizmoJoint)
                        gizmoPanelDragState = GizmoPanelDragState(
                            jointIndex: gizmoJoint,
                            axis: axis,
                            axisLocal: axisLocal,
                            startExtraRot: startExtra,
                            appliedAngleRad: 0
                        )
                        gizmoPanelValueDegX = 0
                        gizmoPanelValueDegY = 0
                        gizmoPanelValueDegZ = 0
                    }

                    func applyPanelValueDeg(axis: GizmoAxis, valueDeg: Float) {
                        guard var st = gizmoPanelDragState, st.axis == axis else { return }
                        let rawRad = valueDeg * (.pi / 180)
                        let targetRad: Float = {
                            if shiftDown {
                                return round(rawRad / snapStepRad) * snapStepRad
                            }
                            return rawRad
                        }()

                        switch gizmoDragMode {
                        case .delta:
                            let deltaApply = targetRad - st.appliedAngleRad
                            if abs(deltaApply) > 1e-7 {
                                applyGizmoRotationDelta(jointIndex: st.jointIndex, axisLocal: st.axisLocal, deltaAngleRad: deltaApply)
                                st.appliedAngleRad = targetRad
                            }
                        case .absolute:
                            if abs(targetRad - st.appliedAngleRad) > 1e-7 {
                                applyGizmoRotationAbsolute(jointIndex: st.jointIndex, axisLocal: st.axisLocal, angleRad: targetRad, startExtraRot: st.startExtraRot)
                                st.appliedAngleRad = targetRad
                            }
                        }

                        gizmoPanelDragState = st
                    }

                    func endPanelDragIfNeeded(axis: GizmoAxis, ended: Bool) {
                        guard ended, let st = gizmoPanelDragState, st.axis == axis else { return }
                        _ = st
                        gizmoPanelReleasePending = true
                    }

                    ui.beginMenuPanel(title: "Gizmo##viewer.gizmoPanel", rectPx: panel)

                    var x = gizmoPanelValueDegX
                    let rx = ui.sliderFloat(
                        "X (deg)##viewer.gizmoPanel.x",
                        value: &x,
                        min: -180,
                        max: 180,
                        step: 0.25,
                        widthPx: panelW - ui.style.padding * 2,
                        labelColor: SIMD4<Float>(1, 0, 0, 1)
                    )
                    gizmoPanelValueDegX = x
                    if rx.started { startPanelDrag(axis: .x) }
                    if rx.changed { applyPanelValueDeg(axis: .x, valueDeg: x) }
                    endPanelDragIfNeeded(axis: .x, ended: rx.ended)

                    var y = gizmoPanelValueDegY
                    let ry = ui.sliderFloat(
                        "Y (deg)##viewer.gizmoPanel.y",
                        value: &y,
                        min: -180,
                        max: 180,
                        step: 0.25,
                        widthPx: panelW - ui.style.padding * 2,
                        labelColor: SIMD4<Float>(0, 1, 0, 1)
                    )
                    gizmoPanelValueDegY = y
                    if ry.started { startPanelDrag(axis: .y) }
                    if ry.changed { applyPanelValueDeg(axis: .y, valueDeg: y) }
                    endPanelDragIfNeeded(axis: .y, ended: ry.ended)

                    var z = gizmoPanelValueDegZ
                    let rz = ui.sliderFloat(
                        "Z (deg)##viewer.gizmoPanel.z",
                        value: &z,
                        min: -180,
                        max: 180,
                        step: 0.25,
                        widthPx: panelW - ui.style.padding * 2,
                        labelColor: SIMD4<Float>(0, 0.5, 1, 1)
                    )
                    gizmoPanelValueDegZ = z
                    if rz.started { startPanelDrag(axis: .z) }
                    if rz.changed { applyPanelValueDeg(axis: .z, valueDeg: z) }
                    endPanelDragIfNeeded(axis: .z, ended: rz.ended)

                    // Panel hover highlight:
                    // - Active slider takes priority (dragging).
                    // - Otherwise, hovered slider sets "hot" axis.
                    // - If pointer is inside the panel but not on any slider, clear highlight.
                    let panelActiveAxis: GizmoAxis? = {
                        if rx.active { return .x }
                        if ry.active { return .y }
                        if rz.active { return .z }
                        return nil
                    }()
                    let panelHotAxis: GizmoAxis? = {
                        if rx.hovered { return .x }
                        if ry.hovered { return .y }
                        if rz.hovered { return .z }
                        return nil
                    }()
                    gizmoPanelActiveAxis = panelActiveAxis
                    gizmoPanelHotAxis = panelHotAxis

                    ui.endPanel()
                }
            }
        }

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

        guard debugShowJointIndices || wantsSegmentHighlight else { return nil }

        let aspect = Float(vp.width / vp.height)
        let proj = lens.projectionMatrix(aspect: aspect)
        let modelMatrix = (world.transforms[ownerEntity] ?? Transform.identity).matrix
        let mvp = proj * orbitRig.viewMatrix * modelMatrix

        // Compute joint positions in MODEL space, matching Renderer rod + GPU picking path:
        // - Start from bind positions.
        // - Apply ONLY the current palette matrices (MODEL space).
        let bindPos = skel.jointBindPositionsModel
        ensureEditPaletteInitializedIfNeeded()
        guard let palette = world.ragdolls.jointMatricesModel[ownerEntity], palette.count == bindPos.count else {
            return nil
        }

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
            let hp = simd_mul(palette[i], SIMD4<Float>(p0.x, p0.y, p0.z, 1))
            return SIMD3<Float>(hp.x, hp.y, hp.z)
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
    var isGizmoDragging: Bool { gizmoDragState != nil || gizmoPanelDragState != nil || gizmoPanelReleasePending }

    // MARK: - Debug HUD helpers (read-only)

    var debugGizmoHotAxis: RenderGizmoAxis? {
        world.renderables[ownerEntity]?.debugGizmoHotAxis
    }

    var debugGizmoActiveAxis: RenderGizmoAxis? {
        world.renderables[ownerEntity]?.debugGizmoActiveAxis
    }

    var debugGizmoDragModeName: String { gizmoDragMode.rawValue }

    var debugGizmoSnapStepDeg: Float { gizmoSnapStepDeg }

    func debugGizmoAnglesDeg() -> (rawDeg: Float, snappedDeg: Float, appliedDeg: Float)? {
        guard let st = gizmoDragState else { return nil }
        let twoPi = Float.pi * 2
        @inline(__always) func wrapDelta(_ d: Float) -> Float {
            var x = d
            while x > Float.pi { x -= twoPi }
            while x < -Float.pi { x += twoPi }
            return x
        }

        let snapStep = max(1e-6, gizmoSnapStepDeg * (.pi / 180))
        let rawRad: Float = {
            switch gizmoDragMode {
            case .delta:
                return st.accumAngleRad
            case .absolute:
                return wrapDelta(st.prevAngleRad - st.startAngleRad)
            }
        }()
        let snappedRad = round(rawRad / snapStep) * snapStep
        let appliedRad = st.appliedSnapAngleRad

        let radToDeg = 180 / Float.pi
        return (rawRad * radToDeg, snappedRad * radToDeg, appliedRad * radToDeg)
    }

    func acceptsPick(mesh: RenderMeshResource) -> Bool {
        guard let r = world.renderables[ownerEntity] else { return false }
        return r.mesh == mesh
    }

    func setSelectedSkeletonBone(_ jointIndex: Int?) {
        guard var r = world.renderables[ownerEntity] else { return }
        r.debugSelectedSkeletonBone = jointIndex
        // Keep renderer gizmo anchor joint in sync with selection + current target mode.
        if let j = jointIndex {
            r.debugSkeletonGizmoJointIndex = resolveGizmoJointIndex(selectedChild: j)
        } else {
            r.debugSkeletonGizmoJointIndex = nil
        }
        world.renderables[ownerEntity] = r
#if DEBUG
        print("[Pick] viewer setSelectedSkeletonBone=\(jointIndex.map(String.init) ?? "nil")")
#endif
    }
}

