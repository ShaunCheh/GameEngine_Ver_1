import CoreGraphics
import simd

/// MotionEditor Phase 1 runtime:
/// - Load and display `fbx-nier.glb` (mesh) with skeleton debug overlay
/// - Provide orbit camera interaction matching `Nier2BSkeletonViewerScene`
final class MotionEditorPhase1Runtime: MotionEditorRuntime {
    private var lastConsumedInputSerial: UInt64 = 0

    private var orbitRig: OrbitCameraRig
    private var orbitInputState: OrbitCameraInputState = .init()
    private var lens: PerspectiveLens = .init()
    private let orbitConfig: OrbitCameraControllerConfig = .init()

    private let gizmoController = MotionEditorSkeletonGizmoController()
    private var selectedChildJointIndex: Int? = nil

    private struct PanelDragState {
        var jointIndex: Int
        var axis: MotionEditorGizmoAxis
        var axisLocal: SIMD3<Float>
        var appliedAngleRad: Float
    }
    private var panelDragState: PanelDragState? = nil
    private var suppressPickOneFrame: Bool = false

#if os(macOS)
    private var prevPressedMouseButtons: Set<InputSystem.MouseButton> = []
#endif

    init() {
        var rig = OrbitCameraRig(target: SIMD3<Float>(0, 0, 1.0), distance: 3.2)
        // Match `Nier2BSkeletonViewerScene` initial camera tilt.
        rig.rotate(yawRadians: 0, pitchRadians: -0.45)
        self.orbitRig = rig
    }

    func tick(ctx: MotionEditorHostFrameContext) -> RenderFrame {
        // Important: InputSnapshot contains per-drain deltas; ensure we consume them once.
        if ctx.rawInput.serial == lastConsumedInputSerial {
            return makeFrame(viewportLayout: ctx.viewportLayout)
        }
        lastConsumedInputSerial = ctx.rawInput.serial

        let vpRect: CGRect = {
            if let first = ctx.viewportLayout.viewports.first {
                return first.rectPxTopLeft
            }
            let sz = ctx.display.windowPixelSize
            return CGRect(x: 0, y: 0, width: sz.width, height: sz.height)
        }()

        _ = gizmoController.ensureSkeletonLoadedIfNeeded(assets: ctx.assets, resourceName: "fbx-nier")
        gizmoController.ensureEditPoseCaches()
        if gizmoController.paletteJointMatricesModel == nil {
            _ = gizmoController.rebuildPalette()
        }

        // Consume native panel events (slider-driven rotation edits).
        let toolEvents = ctx.tools.drainEvents()
        for e in toolEvents {
            switch e {
            case .gizmoSliderBegan(let axis):
                guard let selectedChildJointIndex else { break }
                let gizmoJoint = gizmoController.resolveGizmoJointIndex(selectedChild: selectedChildJointIndex)
                let axisLocal = gizmoController.axisLocalForStart(
                    axis: axis,
                    jointIndex: gizmoJoint,
                    viewMatrix: orbitRig.viewMatrix,
                    modelMatrix: matrix_identity_float4x4
                )
                panelDragState = PanelDragState(
                    jointIndex: gizmoJoint,
                    axis: axis,
                    axisLocal: axisLocal,
                    appliedAngleRad: 0
                )

            case .gizmoSliderChanged(let axis, let valueDeg):
                guard var st = panelDragState, st.axis == axis else { break }
                let targetRad = valueDeg * (Float.pi / 180)
                let deltaApply = targetRad - st.appliedAngleRad
                if abs(deltaApply) > 1e-7 {
                    gizmoController.applyRotationDelta(
                        jointIndex: st.jointIndex,
                        axisLocal: st.axisLocal,
                        deltaAngleRad: deltaApply
                    )
                    st.appliedAngleRad = targetRad
                    panelDragState = st
                }

            case .gizmoSliderEnded(let axis):
                if let st = panelDragState, st.axis == axis {
                    panelDragState = nil
                    suppressPickOneFrame = true
                }
            }
        }

        // CPU picking: click/tap to select bone segment (child joint index).
        if suppressPickOneFrame {
            suppressPickOneFrame = false
        } else if panelDragState == nil {
            let input = ctx.rawInput

#if os(macOS)
            let leftWasDown = prevPressedMouseButtons.contains(.left)
            let leftIsDown = input.pressedMouseButtons.contains(.left)
            let leftPressedEdge = (!leftWasDown && leftIsDown)
            prevPressedMouseButtons = input.pressedMouseButtons

            if leftPressedEdge, input.hasPointerPositionPx {
                let p = input.pointerPositionPx
                if let j = gizmoController.cpuPickJointIndex(
                    positionPxTopLeft: p,
                    viewportRectPxTopLeft: vpRect,
                    lens: lens,
                    viewMatrix: orbitRig.viewMatrix,
                    modelMatrix: matrix_identity_float4x4,
                    skeletonStyle: .rods3D(radiusModel: 0.03, sides: 10, capped: true)
                ) {
                    selectedChildJointIndex = j
                    ctx.tools.setSelectedJointIndex(j)
                }
            }
#else
            // iOS/visionOS: use touch ended as a "tap" heuristic (small delta in this snapshot).
            if let ended = input.touches.first(where: { $0.phase == .ended || $0.phase == .cancelled }) {
                let dx = abs(input.pointerDeltaPx.x)
                let dy = abs(input.pointerDeltaPx.y)
                if dx <= 4, dy <= 4 {
                    if let j = gizmoController.cpuPickJointIndex(
                        positionPxTopLeft: ended.positionPx,
                        viewportRectPxTopLeft: vpRect,
                        lens: lens,
                        viewMatrix: orbitRig.viewMatrix,
                        modelMatrix: matrix_identity_float4x4,
                        skeletonStyle: .rods3D(radiusModel: 0.03, sides: 10, capped: true)
                    ) {
                        selectedChildJointIndex = j
                        ctx.tools.setSelectedJointIndex(j)
                    }
                }
            }
#endif
        }

        // When editing via panel sliders, suppress orbit camera input to avoid interaction conflicts.
        if panelDragState == nil {
            OrbitCameraControllerSystem.step(
                rig: &orbitRig,
                lens: lens,
                inputState: &orbitInputState,
                input: ctx.rawInput,
                viewportRectPxTopLeft: vpRect,
                config: orbitConfig
            )
        } else {
            orbitInputState = .init()
        }

        return makeFrame(viewportLayout: ctx.viewportLayout)
    }

    func onFocusLost() {
        // Reset orbit touch tracking to avoid stuck deltas across focus transitions.
        orbitInputState = .init()
        panelDragState = nil
        suppressPickOneFrame = false
    }

    private func makeFrame(viewportLayout: ViewportSystem.ViewportLayout) -> RenderFrame {
        _ = viewportLayout

        let cam = RenderCamera(viewMatrix: orbitRig.viewMatrix, lens: lens)
        let lighting = RenderLightingRig.headlightPoint()

        let selectedChild = selectedChildJointIndex
        let gizmoJoint = selectedChild.map { gizmoController.resolveGizmoJointIndex(selectedChild: $0) }

        let activeAxis: RenderGizmoAxis? = {
            guard let st = panelDragState else { return nil }
            switch st.axis {
            case .x: return .x
            case .y: return .y
            case .z: return .z
            }
        }()

        let item = RenderItem(
            mesh: .glb(name: "fbx-nier"),
            shading: .litLambert,
            modelMatrix: matrix_identity_float4x4,
            skinningMode: .restPose,
            jointMatricesModel: gizmoController.paletteJointMatricesModel,
            debugDrawAxes: false,
            debugDrawSkeleton: true,
            debugSkeletonStyle: .rods3D(radiusModel: 0.03, sides: 10, capped: true),
            debugSkeletonDepthMode: .overlay,
            debugSkeletonPickable: false,
            debugSelectedSkeletonBone: selectedChild,
            debugSkeletonGizmoJointIndex: gizmoJoint,
            debugSkeletonGizmoFacingMode: gizmoController.facingMode,
            debugShowSkeletonRotationGizmo: (selectedChild != nil),
            debugGizmoHotAxis: nil,
            debugGizmoActiveAxis: activeAxis
        )

        return RenderFrame(
            camera: cam,
            lighting: lighting,
            items: [item],
            debugLineBatches: [],
            extraPasses: [],
            ui: nil
        )
    }
}

