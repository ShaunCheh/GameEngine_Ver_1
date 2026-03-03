import Foundation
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

    private var prevPressedMouseButtons: Set<InputSystem.MouseButton> = []
    private var prevPressedKeys: Set<InputSystem.KeyCode> = []

#if DEBUG
    private var debugGizmoDragLogRemaining: Int = 0
#endif

    private struct RingDragState {
        var jointIndex: Int
        var axis: MotionEditorSkeletonGizmoController.GizmoAxis
        var frame: MotionEditorSkeletonGizmoController.GizmoFrame
        var axisLocal: SIMD3<Float>
        var startAngleRad: Float
        var prevAngleRad: Float
        var accumAngleRad: Float
        var appliedSnapAngleRad: Float
        var startExtraRot: simd_quatf
    }
    private var ringDragState: RingDragState? = nil
    private var ringHotAxis: MotionEditorSkeletonGizmoController.GizmoAxis? = nil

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
        _ = gizmoController.ensureSkeletonLinesLoadedIfNeeded(assets: ctx.assets, resourceName: "fbx-nier")
        gizmoController.ensureEditPoseCaches()
        if gizmoController.paletteJointMatricesModel == nil {
            _ = gizmoController.rebuildPalette()
        }

        // Defaults (align with Nier2B viewer).
        gizmoController.dragMode = .delta
        gizmoController.targetJoint = .parent
        gizmoController.facingMode = ctx.tools.getGizmoFacingMode()
        gizmoController.snapStepDeg = 15.0
        gizmoController.fixedSizeEnabled = ctx.tools.getGizmoFixedSizeEnabled()
        gizmoController.fixedDiameterPx = ctx.tools.getGizmoFixedDiameterPx()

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

        let input = ctx.rawInput
        let leftWasDown = prevPressedMouseButtons.contains(.left)
        let leftIsDown = input.pressedMouseButtons.contains(.left)
        let leftPressedEdge = (!leftWasDown && leftIsDown)
        let leftReleasedEdge = (leftWasDown && !leftIsDown)
        prevPressedMouseButtons = input.pressedMouseButtons

#if DEBUG
        // Press 'L' to dump drag diagnostics for a short window.
        // Key codes align with macOS hardware key codes (see ThirdPersonControllerSystem).
        let kL = 37
        let logEdge = input.pressedKeys.contains(kL) && !prevPressedKeys.contains(kL)
        if logEdge {
            debugGizmoDragLogRemaining = 180
            print("[MotionEditor.GizmoDragLog] enabled frames=\(debugGizmoDragLogRemaining)")
        }
#endif
        prevPressedKeys = input.pressedKeys

        let shiftDown = input.pressedKeys.contains(56) || input.pressedKeys.contains(60) // L/R Shift (macOS)
        let hasPointer = input.hasPointerPositionPx
        let pointerPx = input.pointerPositionPx

        // Ring drag state machine (CPU): hover + drag to rotate.
        if var st = ringDragState {
            if leftReleasedEdge {
                ringDragState = nil
            } else if leftIsDown, hasPointer {
                if let angle = gizmoController.gizmoAngleAtPointerPx(
                    positionPxTopLeft: pointerPx,
                    viewportRectPxTopLeft: vpRect,
                    lens: lens,
                    viewMatrix: orbitRig.viewMatrix,
                    modelMatrix: matrix_identity_float4x4,
                    jointIndex: st.jointIndex,
                    axis: st.axis
                ) {
                    let twoPi = Float.pi * 2
                    @inline(__always) func wrapDelta(_ d: Float) -> Float {
                        var x = d
                        while x > Float.pi { x -= twoPi }
                        while x < -Float.pi { x += twoPi }
                        return x
                    }

                    let prevAngle = st.prevAngleRad
                    let delta = wrapDelta(angle - prevAngle)
                    st.prevAngleRad = angle
                    st.accumAngleRad += delta

                    let snapStep = max(1e-6, gizmoController.snapStepDeg * (Float.pi / 180))
                    let targetAngle: Float = {
                        if shiftDown {
                            return round(st.accumAngleRad / snapStep) * snapStep
                        }
                        return st.accumAngleRad
                    }()

                    let appliedBefore = st.appliedSnapAngleRad
                    let deltaApply = targetAngle - appliedBefore
                    if abs(deltaApply) > 1e-7 {
                        switch gizmoController.dragMode {
                        case .delta:
                            gizmoController.applyRotationDelta(
                                jointIndex: st.jointIndex,
                                axisLocal: st.axisLocal,
                                deltaAngleRad: deltaApply
                            )
                        case .absolute:
                            gizmoController.applyRotationAbsolute(
                                jointIndex: st.jointIndex,
                                axisLocal: st.axisLocal,
                                angleRad: targetAngle,
                                startExtraRot: st.startExtraRot
                            )
                        }
                        st.appliedSnapAngleRad = targetAngle
                    }

#if DEBUG
                    if debugGizmoDragLogRemaining > 0 {
                        debugGizmoDragLogRemaining -= 1
                        let liveFrame = gizmoController.gizmoFrameForJoint(st.jointIndex, viewMatrix: orbitRig.viewMatrix, modelMatrix: matrix_identity_float4x4)
                        let angleLocked = gizmoController.gizmoAngleAtPointerPx(
                            positionPxTopLeft: pointerPx,
                            viewportRectPxTopLeft: vpRect,
                            lens: lens,
                            viewMatrix: orbitRig.viewMatrix,
                            modelMatrix: matrix_identity_float4x4,
                            frame: st.frame,
                            axis: st.axis
                        )
                        let dotX = liveFrame.map { simd_dot(simd_normalize($0.x), simd_normalize(st.frame.x)) }
                        let dotY = liveFrame.map { simd_dot(simd_normalize($0.y), simd_normalize(st.frame.y)) }
                        let dotZ = liveFrame.map { simd_dot(simd_normalize($0.z), simd_normalize(st.frame.z)) }
                        let angleLockedStr = angleLocked.map { String(format: "%.6f", Double($0)) } ?? "nil"
                        let dotXStr = dotX.map { String(format: "%.4f", Double($0)) } ?? "nil"
                        let dotYStr = dotY.map { String(format: "%.4f", Double($0)) } ?? "nil"
                        let dotZStr = dotZ.map { String(format: "%.4f", Double($0)) } ?? "nil"
                        print(
                            "[MotionEditor.GizmoDrag] joint=\(st.jointIndex) axis=\(st.axis) " +
                            "angleLive=\(String(format: "%.6f", Double(angle))) angleLocked=\(angleLockedStr) " +
                            "prev=\(String(format: "%.6f", Double(prevAngle))) delta=\(String(format: "%.6f", Double(delta))) " +
                            "accum=\(String(format: "%.6f", Double(st.accumAngleRad))) " +
                            "target=\(String(format: "%.6f", Double(targetAngle))) appliedBefore=\(String(format: "%.6f", Double(appliedBefore))) appliedAfter=\(String(format: "%.6f", Double(st.appliedSnapAngleRad))) " +
                            "frameDot(x,y,z)=(\(dotXStr),\(dotYStr),\(dotZStr))"
                        )
                    }
#endif
                    ringDragState = st
                }
            }
        } else {
            // Hover axis (only when a joint is selected and not editing via panel).
            ringHotAxis = nil
            if panelDragState == nil, let selectedChildJointIndex, hasPointer {
                let gizmoJoint = gizmoController.resolveGizmoJointIndex(selectedChild: selectedChildJointIndex)
                ringHotAxis = gizmoController.gizmoHitTestAxis(
                    positionPxTopLeft: pointerPx,
                    viewportRectPxTopLeft: vpRect,
                    lens: lens,
                    viewMatrix: orbitRig.viewMatrix,
                    modelMatrix: matrix_identity_float4x4,
                    jointIndex: gizmoJoint
                )
            }

            // Press edge: try to start ring drag first.
            if leftPressedEdge, panelDragState == nil, let selectedChildJointIndex, let axis = ringHotAxis, hasPointer {
                let gizmoJoint = gizmoController.resolveGizmoJointIndex(selectedChild: selectedChildJointIndex)
                if let frame = gizmoController.gizmoFrameForJoint(
                    gizmoJoint,
                    viewMatrix: orbitRig.viewMatrix,
                    modelMatrix: matrix_identity_float4x4
                ) {
                    let axisLocal = gizmoController.axisLocalForStart(
                        axis: {
                            switch axis {
                            case .x: return .x
                            case .y: return .y
                            case .z: return .z
                            }
                        }(),
                        jointIndex: gizmoJoint,
                        viewMatrix: orbitRig.viewMatrix,
                        modelMatrix: matrix_identity_float4x4
                    )
                    if let startAngle = gizmoController.gizmoAngleAtPointerPx(
                        positionPxTopLeft: pointerPx,
                        viewportRectPxTopLeft: vpRect,
                        lens: lens,
                        viewMatrix: orbitRig.viewMatrix,
                        modelMatrix: matrix_identity_float4x4,
                        jointIndex: gizmoJoint,
                        axis: axis
                    ) {
                        ringDragState = RingDragState(
                            jointIndex: gizmoJoint,
                            axis: axis,
                            frame: frame,
                            axisLocal: axisLocal,
                            startAngleRad: startAngle,
                            prevAngleRad: startAngle,
                            accumAngleRad: 0,
                            appliedSnapAngleRad: 0,
                            startExtraRot: gizmoController.getExtraLocalRotation(jointIndex: gizmoJoint)
                        )
                        ringHotAxis = nil
                    }
                }
            } else if leftPressedEdge, panelDragState == nil, !suppressPickOneFrame, hasPointer {
                // Bone pick on press edge when not starting a gizmo drag.
                let pickStyle: RenderDebugSkeletonStyle = .rods3D(radiusModel: 0.03, sides: 10, capped: true)
                let pickStrategy = ctx.tools.getBonePickingStrategy()
                let pick = gizmoController.cpuPickJointIndexDetailed(
                    positionPxTopLeft: pointerPx,
                    viewportRectPxTopLeft: vpRect,
                    lens: lens,
                    viewMatrix: orbitRig.viewMatrix,
                    modelMatrix: matrix_identity_float4x4,
                    skeletonStyle: pickStyle,
                    pickingStrategy: pickStrategy
                )
                if let j = pick.hit {
                    selectedChildJointIndex = j
                    ctx.tools.setSelectedJointIndex(j)
                } else {
#if DEBUG
                    if let cj = pick.diag.closestJointIndex,
                       pick.diag.closestDistModel.isFinite,
                       pick.diag.closestRadiusModel.isFinite {
                        let dist = sqrt(max(0, pick.diag.closestDistModel))
                        let camDist = orbitRig.distance
                        let camEye = orbitRig.eye
                        let camFwd = orbitRig.forward
                        print(
                            "[PickDbg][cpuBonePick miss]"
                            + " usedLines=\(pick.diag.usedSkeletonLines)"
                            + " jointCount=\(pick.diag.jointCount)"
                            + " strategy=\(pickStrategy.rawValue)"
                            + " pointerPx=(\(pointerPx.x.rounded()), \(pointerPx.y.rounded()))"
                            + " vpPx=(\(Int(vpRect.width))x\(Int(vpRect.height)))"
                            + " closestJoint=\(cj)"
                            + " dist=\(String(format: "%.5f", dist))"
                            + " radius=\(String(format: "%.5f", pick.diag.closestRadiusModel))"
                            + " camDist=\(String(format: "%.3f", camDist))"
                            + " camEye=(\(String(format: "%.3f", camEye.x)),\(String(format: "%.3f", camEye.y)),\(String(format: "%.3f", camEye.z)))"
                            + " camFwd=(\(String(format: "%.3f", camFwd.x)),\(String(format: "%.3f", camFwd.y)),\(String(format: "%.3f", camFwd.z)))"
                        )
                    } else {
                        print(
                            "[PickDbg][cpuBonePick miss]"
                            + " usedLines=\(pick.diag.usedSkeletonLines)"
                            + " jointCount=\(pick.diag.jointCount)"
                            + " strategy=\(pickStrategy.rawValue)"
                            + " pointerPx=(\(pointerPx.x.rounded()), \(pointerPx.y.rounded()))"
                            + " vpPx=(\(Int(vpRect.width))x\(Int(vpRect.height)))"
                            + " camDist=\(String(format: "%.3f", orbitRig.distance))"
                        )
                    }
#endif
                }
            }
        }

        if suppressPickOneFrame {
            suppressPickOneFrame = false
        }

        // When editing via panel sliders, suppress orbit camera input to avoid interaction conflicts.
        if panelDragState == nil, ringDragState == nil {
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
        ringDragState = nil
        ringHotAxis = nil
        suppressPickOneFrame = false
    }

    private func makeFrame(viewportLayout: ViewportSystem.ViewportLayout) -> RenderFrame {
        _ = viewportLayout

        let cam = RenderCamera(viewMatrix: orbitRig.viewMatrix, lens: lens)
        let lighting = RenderLightingRig.headlightPoint()

        let selectedChild = selectedChildJointIndex
        let gizmoJoint = selectedChild.map { gizmoController.resolveGizmoJointIndex(selectedChild: $0) }

        let activeAxis: RenderGizmoAxis? = {
            if let st = panelDragState {
                switch st.axis { case .x: return .x; case .y: return .y; case .z: return .z }
            }
            if let st = ringDragState {
                switch st.axis { case .x: return .x; case .y: return .y; case .z: return .z }
            }
            return nil
        }()

        let hotAxis: RenderGizmoAxis? = {
            guard panelDragState == nil, ringDragState == nil else { return nil }
            guard let h = ringHotAxis else { return nil }
            switch h { case .x: return .x; case .y: return .y; case .z: return .z }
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
            debugSkeletonGizmoFixedSizeEnabled: gizmoController.fixedSizeEnabled,
            debugSkeletonGizmoFixedDiameterPx: gizmoController.fixedDiameterPx,
            debugShowSkeletonRotationGizmo: (selectedChild != nil),
            debugGizmoHotAxis: hotAxis,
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

