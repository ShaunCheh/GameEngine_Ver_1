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
    private var lens: PerspectiveLens = .init(nearZ: 0.001, farZ: 2000.0)
    private let orbitConfig: OrbitCameraControllerConfig = .init(minDistance: 0.001, maxDistance: 200.0)

    private let gizmoController = MotionEditorSkeletonGizmoController()
    private var selectedChildJointIndex: Int? = nil
    private var hoveredChildJointIndex: Int? = nil

    // Phase 1: FBX static mesh preview (rigid).
    private var fbxPreviewMeshName: String? = nil
    private var fbxPreviewMeshCenter: SIMD3<Float> = .zero
    private var fbxPreviewMeshScale: Float = 1.0
    private struct FbxPreviewMeshEntry {
        var name: String
        var center: SIMD3<Float>
        var boundsMin: SIMD3<Float>
        var boundsMax: SIMD3<Float>
        var triangleCount: Int
    }
    private var fbxPreviewMeshes: [FbxPreviewMeshEntry] = []
    private var fbxPreviewSkeletonLines: [RenderLineVertex] = []

    private func isFinite3(_ v: SIMD3<Float>) -> Bool {
        v.x.isFinite && v.y.isFinite && v.z.isFinite
    }

    private struct PanelDragState {
        var jointIndex: Int
        var axis: MotionEditorGizmoAxis
        var axisLocal: SIMD3<Float>
        var appliedAngleRad: Float
    }
    private var panelDragState: PanelDragState? = nil
    private var suppressPickOneFrame: Bool = false

    private var prevPressedMouseButtons: Set<InputSystem.MouseButton> = []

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

        // Latched config snapshot at drag start.
        var latchedFacingMode: RenderGizmoFacingMode
        var latchedTargetJoint: MotionEditorSkeletonGizmoController.GizmoTargetJoint
        var latchedDragMode: MotionEditorSkeletonGizmoController.GizmoDragMode
        var latchedSnapStepDeg: Float
        var latchedFixedSizeEnabled: Bool
        var latchedFixedDiameterPx: Float
    }
    private var ringDragState: RingDragState? = nil
    private var ringHotAxis: MotionEditorSkeletonGizmoController.GizmoAxis? = nil

#if DEBUG
    private var gizmoDbgLastPointerPx: CGPoint? = nil
    private var gizmoDbgLastHotAxis: MotionEditorSkeletonGizmoController.GizmoAxis? = nil
    private var gizmoDbgRemaining: Int = 600
#endif

    init() {
        var rig = OrbitCameraRig(target: SIMD3<Float>(0, 0, 1.0), distance: 3.2)
        // Match `Nier2BSkeletonViewerScene` initial camera tilt.
        rig.rotate(yawRadians: 0, pitchRadians: -0.45)
        self.orbitRig = rig
    }

    func tick(ctx: MotionEditorHostFrameContext) -> RenderFrame {
        // Important:
        // - InputSnapshot contains per-drain deltas; ensure we don't consume them twice.
        // - Tool events (UIKit/AppKit controls) are NOT tied to InputSnapshot serial, so we must
        //   drain and handle them even if raw input serial is unchanged.
        let toolEvents = ctx.tools.drainEvents()
        let hasToolEvents = !toolEvents.isEmpty
        if ctx.rawInput.serial == lastConsumedInputSerial, !hasToolEvents {
            return makeFrame(viewportLayout: ctx.viewportLayout, skeletonStyleMode: ctx.tools.getSkeletonStyleMode())
        }
        if ctx.rawInput.serial != lastConsumedInputSerial {
            lastConsumedInputSerial = ctx.rawInput.serial
        }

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

        // Defaults (align with Nier2B viewer), but freeze the interaction config while dragging.
        if let st = ringDragState {
            gizmoController.dragMode = st.latchedDragMode
            gizmoController.targetJoint = st.latchedTargetJoint
            gizmoController.facingMode = st.latchedFacingMode
            gizmoController.snapStepDeg = st.latchedSnapStepDeg
            gizmoController.fixedSizeEnabled = st.latchedFixedSizeEnabled
            gizmoController.fixedDiameterPx = st.latchedFixedDiameterPx
        } else {
            gizmoController.dragMode = .delta
            gizmoController.targetJoint = .parent
            gizmoController.facingMode = ctx.tools.getGizmoFacingMode()
            gizmoController.snapStepDeg = 15.0
            gizmoController.fixedSizeEnabled = ctx.tools.getGizmoFixedSizeEnabled()
            gizmoController.fixedDiameterPx = ctx.tools.getGizmoFixedDiameterPx()
        }

        // Consume native panel events (slider-driven rotation edits).
        // Always handle FBX import events, regardless of current gizmo drag state.
        for e in toolEvents {
            switch e {
            case .fbxImportRunA2_2A:
                runFbxImportA2_2A(tools: ctx.tools, assets: ctx.assets)

            case .fbxImportClearLog:
                ctx.tools.clearFbxImportLog()

            case .fbxPreviewScaleCommit:
                fbxPreviewMeshScale = ctx.tools.getFbxPreviewScale()

            case .gizmoSliderBegan, .gizmoSliderChanged, .gizmoSliderEnded:
                break
            }
        }

        if ringDragState == nil {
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

                case .fbxImportRunA2_2A, .fbxImportClearLog, .fbxPreviewScaleCommit:
                    break
                }
            }
        } else {
            // Drop slider events during ring drag to avoid concurrent pose writes.
            panelDragState = nil
        }

        let input = ctx.rawInput
        let leftWasDown = prevPressedMouseButtons.contains(.left)
        let leftIsDown = input.pressedMouseButtons.contains(.left)
        let leftPressedEdge = (!leftWasDown && leftIsDown)
        let leftReleasedEdge = (leftWasDown && !leftIsDown)
        prevPressedMouseButtons = input.pressedMouseButtons

        let shiftDown = input.pressedKeys.contains(56) || input.pressedKeys.contains(60) // L/R Shift (macOS)
        let hasPointer = input.hasPointerPositionPx
        let pointerPx = input.pointerPositionPx

#if DEBUG
        let pointerDeltaPx: (dx: Float, dy: Float, dist: Float)? = {
            guard hasPointer else { return nil }
            guard let last = gizmoDbgLastPointerPx else { return (0, 0, 0) }
            let dx = Float(pointerPx.x - last.x)
            let dy = Float(pointerPx.y - last.y)
            let dist = sqrt(dx * dx + dy * dy)
            return (dx, dy, dist)
        }()
        if hasPointer { gizmoDbgLastPointerPx = pointerPx }
#endif

        // Ring drag state machine (CPU): hover + drag to rotate.
        if var st = ringDragState {
            hoveredChildJointIndex = nil
            if leftReleasedEdge {
                ringDragState = nil
#if DEBUG
                gizmoController.debugRingDragActive = false
#endif
#if DEBUG
                if gizmoDbgRemaining > 0 {
                    gizmoDbgRemaining -= 1
                    print("[GizmoDbg][dragEnd] axis=\(st.axis) accumDeg=\(st.accumAngleRad * (180.0 / Float.pi))")
                }
#endif
            } else if leftIsDown, hasPointer {
                if let angle = gizmoController.gizmoAngleAtPointerPxUsingLatchedFrame(
                    positionPxTopLeft: pointerPx,
                    viewportRectPxTopLeft: vpRect,
                    lens: lens,
                    viewMatrix: orbitRig.viewMatrix,
                    modelMatrix: matrix_identity_float4x4,
                    frame: st.frame,
                    axis: st.axis
                ) {
                    let twoPi = Float.pi * 2
                    @inline(__always) func wrapDelta(_ d: Float) -> Float {
                        var x = d
                        while x > Float.pi { x -= twoPi }
                        while x < -Float.pi { x += twoPi }
                        return x
                    }

                    let delta = wrapDelta(angle - st.prevAngleRad)
                    st.prevAngleRad = angle
                    st.accumAngleRad += delta

#if DEBUG
                    if gizmoDbgRemaining > 0 {
                        let moved = (pointerDeltaPx?.dist ?? 0) > 0.25
                        let deltaAbs = abs(delta)
                        if moved || deltaAbs > 1e-5 {
                            gizmoDbgRemaining -= 1
                            let angleDeg = angle * (180.0 / Float.pi)
                            let deltaDeg = delta * (180.0 / Float.pi)
                            let accumDeg = st.accumAngleRad * (180.0 / Float.pi)
                            let pxDist = pointerDeltaPx?.dist ?? 0
                            let degPerPxStr: String = {
                                if pxDist < 0.25 { return "NA" }
                                let v = deltaDeg / max(1e-4, pxDist)
                                return String(format: "%.4f", v)
                            }()
                            let dx = pointerDeltaPx?.dx ?? 0
                            let dy = pointerDeltaPx?.dy ?? 0
                            let r = st.frame.radius
                            print(
                                String(format: "[GizmoDbg][drag] axis=%@ ptr=(%.1f,%.1f) dPx=(%.2f,%.2f) |d|=%.2f angleDeg=%.3f dDeg=%.3f accumDeg=%.3f radius=%.4f",
                                       "\(st.axis)",
                                       Float(pointerPx.x), Float(pointerPx.y),
                                       dx, dy, pxDist,
                                       angleDeg, deltaDeg, accumDeg, r
                                )
                                + " degPerPx=\(degPerPxStr)"
                            )
                        }
                    }
#endif

                    let snapStep = max(1e-6, gizmoController.snapStepDeg * (Float.pi / 180))
                    let targetAngle: Float = {
                        if shiftDown {
                            return round(st.accumAngleRad / snapStep) * snapStep
                        }
                        return st.accumAngleRad
                    }()

                    let deltaApply = targetAngle - st.appliedSnapAngleRad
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

            // Hover bone (only when not interacting with panel/rings).
            if panelDragState == nil, !suppressPickOneFrame, hasPointer, ringHotAxis == nil {
                let pickStyle: RenderDebugSkeletonStyle = {
                    switch ctx.tools.getSkeletonStyleMode() {
                    case .legacyGreenRods:
                        return .rods3D(radiusModel: 0.03, sides: 10, capped: true)
                    case .whiteRodsWithSpheres:
                        return .rods3DJointSpheres(
                            rodRadiusModel: 0.012,
                            rodSides: 10,
                            sphereRadiusScale: 1.2,
                            sphereSlices: 10,
                            sphereStacks: 8
                        )
                    }
                }()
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
                hoveredChildJointIndex = pick.hit
            } else {
                hoveredChildJointIndex = nil
            }

#if DEBUG
            if gizmoDbgRemaining > 0, ringHotAxis != gizmoDbgLastHotAxis {
                gizmoDbgRemaining -= 1
                let ptrStr: String = {
                    guard hasPointer else { return "-" }
                    return String(format: "(%.1f,%.1f)", Float(pointerPx.x), Float(pointerPx.y))
                }()
                print("[GizmoDbg][hoverAxis] prev=\(String(describing: gizmoDbgLastHotAxis)) now=\(String(describing: ringHotAxis)) ptr=\(ptrStr)")
                gizmoDbgLastHotAxis = ringHotAxis
            }
#endif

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
                    if let startAngle = gizmoController.gizmoAngleAtPointerPxUsingLatchedFrame(
                        positionPxTopLeft: pointerPx,
                        viewportRectPxTopLeft: vpRect,
                        lens: lens,
                        viewMatrix: orbitRig.viewMatrix,
                        modelMatrix: matrix_identity_float4x4,
                        frame: frame,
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
                            startExtraRot: gizmoController.getExtraLocalRotation(jointIndex: gizmoJoint),
                            latchedFacingMode: gizmoController.facingMode,
                            latchedTargetJoint: gizmoController.targetJoint,
                            latchedDragMode: gizmoController.dragMode,
                            latchedSnapStepDeg: gizmoController.snapStepDeg,
                            latchedFixedSizeEnabled: gizmoController.fixedSizeEnabled,
                            latchedFixedDiameterPx: gizmoController.fixedDiameterPx
                        )
                        ringHotAxis = nil
#if DEBUG
                        gizmoController.debugRingDragActive = true
#endif
#if DEBUG
                        if gizmoDbgRemaining > 0 {
                            gizmoDbgRemaining -= 1
                            print(String(
                                format: "[GizmoDbg][dragStart] axis=%@ ptr=(%.1f,%.1f) startAngleDeg=%.3f radius=%.4f",
                                "\(axis)",
                                Float(pointerPx.x), Float(pointerPx.y),
                                startAngle * (180.0 / Float.pi),
                                frame.radius
                            ))
                        }
#endif
                    }
                }
            } else if leftPressedEdge, panelDragState == nil, !suppressPickOneFrame, hasPointer {
                // Bone pick on press edge when not starting a gizmo drag.
                let pickStyle: RenderDebugSkeletonStyle = {
                    switch ctx.tools.getSkeletonStyleMode() {
                    case .legacyGreenRods:
                        return .rods3D(radiusModel: 0.03, sides: 10, capped: true)
                    case .whiteRodsWithSpheres:
                        return .rods3DJointSpheres(
                            rodRadiusModel: 0.012,
                            rodSides: 10,
                            sphereRadiusScale: 1.2,
                            sphereSlices: 10,
                            sphereStacks: 8
                        )
                    }
                }()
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

        return makeFrame(viewportLayout: ctx.viewportLayout, skeletonStyleMode: ctx.tools.getSkeletonStyleMode())
    }

    func onFocusLost() {
        // Reset orbit touch tracking to avoid stuck deltas across focus transitions.
        orbitInputState = .init()
        panelDragState = nil
        ringDragState = nil
        ringHotAxis = nil
        hoveredChildJointIndex = nil
        suppressPickOneFrame = false
#if DEBUG
        gizmoController.debugRingDragActive = false
#endif
    }

    private func makeFrame(
        viewportLayout: ViewportSystem.ViewportLayout,
        skeletonStyleMode: MotionEditorToolState.SkeletonStyleMode
    ) -> RenderFrame {
        _ = viewportLayout

        let cam = RenderCamera(viewMatrix: orbitRig.viewMatrix, lens: lens)
        let lighting = RenderLightingRig.headlightPoint()

        let selectedChild = selectedChildJointIndex
        let hoveredChild = hoveredChildJointIndex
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

        let (skelStyle, baseColor, hoverColor, selectedColor): (RenderDebugSkeletonStyle, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) = {
            switch skeletonStyleMode {
            case .legacyGreenRods:
                return (
                    .rods3D(radiusModel: 0.03, sides: 10, capped: true),
                    SIMD3<Float>(0, 1, 0),
                    SIMD3<Float>(0.10, 0.80, 1.0),
                    SIMD3<Float>(1.0, 0.92, 0.10)
                )
            case .whiteRodsWithSpheres:
                return (
                    .rods3DJointSpheres(
                        rodRadiusModel: 0.012,
                        rodSides: 10,
                        sphereRadiusScale: 1.2,
                        sphereSlices: 10,
                        sphereStacks: 8
                    ),
                    SIMD3<Float>(0.95, 0.95, 0.95),
                    SIMD3<Float>(0.10, 0.80, 1.0),
                    SIMD3<Float>(1.0, 0.92, 0.10)
                )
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
            debugSkeletonStyle: skelStyle,
            debugSkeletonDepthMode: .overlay,
            debugSkeletonPickable: false,
            debugSelectedSkeletonBone: selectedChild,
            debugSkeletonGizmoJointIndex: gizmoJoint,
            debugSkeletonGizmoFacingMode: gizmoController.facingMode,
            debugSkeletonGizmoFixedSizeEnabled: gizmoController.fixedSizeEnabled,
            debugSkeletonGizmoFixedDiameterPx: gizmoController.fixedDiameterPx,
            debugHoveredSkeletonBone: hoveredChild,
            debugSkeletonBaseColor: baseColor,
            debugSkeletonHoverColor: hoverColor,
            debugSkeletonSelectedColor: selectedColor,
            debugShowSkeletonRotationGizmo: (selectedChild != nil),
            debugGizmoHotAxis: hotAxis,
            debugGizmoActiveAxis: activeAxis
        )

        // Optional imported FBX mesh preview (rigid, no skeleton overlay).
        let previewItems: [RenderItem] = {
            guard !fbxPreviewMeshes.isEmpty else { return [] }

            // Layout: compact grid inside the current orbit camera FOV.
            //
            // Rationale:
            // - OrbitCameraRig starts at distance ~3.2 with 60° FOV, so world-space width around the target is ~3.7.
            // - If we space meshes by their raw extents (tens/hundreds), only the first cell is visible.
            // - We normalize each mesh to a fixed visual size and keep grid spacing small.
            let cols = 4
            let rows = Int(ceil(Double(fbxPreviewMeshes.count) / Double(cols)))
            let targetExtentWorld: Float = 0.9
            let spacing = max(0.6, targetExtentWorld * 1.35) * max(0.25, fbxPreviewMeshScale)
            let base = SIMD3<Float>(0.9, 0, 0) // near origin but slightly to the right of skeleton

            var items: [RenderItem] = []
            items.reserveCapacity(fbxPreviewMeshes.count)

            for (i, e) in fbxPreviewMeshes.enumerated() {
                let col = i % cols
                let row = i / cols
                // Center the grid around `base` so most meshes remain inside the view frustum.
                let col0 = Float(col) - Float(cols - 1) * 0.5
                let row0 = Float(row) - Float(max(0, rows - 1)) * 0.5
                let offset = base + SIMD3<Float>(col0 * spacing, 0, row0 * spacing)

                let d = e.boundsMax - e.boundsMin
                let extent = max(d.x, max(d.y, d.z))
                // Normalize each mesh to a fixed extent in world units, then apply the user scale.
                let normalize: Float = (extent.isFinite && extent > 1e-3) ? (targetExtentWorld / extent) : 1.0
                let s = simd_float4x4.scaleUniform(fbxPreviewMeshScale * normalize)

                let t0 = simd_float4x4.translation(-e.center)
                let t1 = simd_float4x4.translation(offset)
                let m = t1 * s * t0

                items.append(
                    RenderItem(
                        mesh: .fbxTemp(name: e.name),
                        // Use unlit first to validate geometry independent of normal mapping.
                        shading: .unlitVertexColor,
                        modelMatrix: m,
                        skinningMode: .none,
                        jointMatricesModel: nil,
                        debugDrawAxes: true,
                        debugDrawSkeleton: false,
                        debugSkeletonStyle: .lines,
                        debugSkeletonDepthMode: .overlay,
                        debugSkeletonPickable: false,
                        debugSelectedSkeletonBone: nil,
                        debugSkeletonGizmoJointIndex: nil,
                        debugSkeletonGizmoFacingMode: .screen,
                        debugSkeletonGizmoFixedSizeEnabled: false,
                        debugSkeletonGizmoFixedDiameterPx: 160,
                        debugHoveredSkeletonBone: nil,
                        debugSkeletonBaseColor: SIMD3<Float>(1, 1, 1),
                        debugSkeletonHoverColor: SIMD3<Float>(1, 1, 1),
                        debugSkeletonSelectedColor: SIMD3<Float>(1, 1, 1),
                        debugShowSkeletonRotationGizmo: false,
                        debugGizmoHotAxis: nil,
                        debugGizmoActiveAxis: nil
                    )
                )
            }

            return items
        }()

        return RenderFrame(
            camera: cam,
            lighting: lighting,
            items: [item] + previewItems,
            debugLineBatches: fbxPreviewSkeletonLines.isEmpty
                ? []
                : [RenderLineBatch(vertices: fbxPreviewSkeletonLines, depthMode: .overlay)],
            extraPasses: [],
            ui: nil
        )
    }

    private func runFbxImportA2_2A(tools: MotionEditorToolState, assets: AssetManager) {
        let debugName = "A2/2A.fbx"
        let t0 = CFAbsoluteTimeGetCurrent()

        tools.appendFbxImportLogLine("=== FBX Import: \(debugName) ===")
        tools.appendFbxImportLogLine("[FBXImport] features: zlibArrays=enabled")

        let candidates: [String?] = [
            nil,
            "GameEngine_Ver_1",
            "GameEngine_Ver_1/SharedHost/Assets/Models/Raw/A2",
            "SharedHost/Assets/Models/Raw/A2",
        ]

        let url: URL? = {
            for subdir in candidates {
                if let u = Bundle.main.url(forResource: "2A", withExtension: "fbx", subdirectory: subdir) {
                    return u
                }
            }
            return nil
        }()

        guard let url else {
            tools.appendFbxImportLogLine("[FBXImport] NOT_FOUND \(debugName)")
            tools.appendFbxImportLogLine("[FBXImport] searchedSubdirectories=\(candidates.map { $0 ?? "<root>" })")
            return
        }

        tools.appendFbxImportLogLine("[FBXImport] url=\(url.path)")

        do {
            let data = try Data(contentsOf: url)
            tools.appendFbxImportLogLine("[FBXImport] bytes=\(data.count)")

            let doc = try FBXBinaryParser.parse(data, debugName: debugName)
            // Phase 1: extract static triangle meshes (rigid) from all Geometry nodes.
            do {
                let extractedAll = try FBXMeshExtractor.extractAllMeshes(doc: doc)
                tools.appendFbxImportLogLine("[FBXMesh] extractedMeshes=\(extractedAll.count)")

                // Clear previous preview list; keep the last single-mesh fields for compatibility.
                fbxPreviewMeshes.removeAll(keepingCapacity: true)
                fbxPreviewMeshName = nil

                // Register each mesh as its own temp resource name.
                var maxTris = 0
                var maxTrisIndex: Int? = nil

                for (i, one) in extractedAll.enumerated() {
                    let sum = one.summary
                    let center = (sum.boundsMin + sum.boundsMax) * 0.5
                    let tempName = "A2/2A#\(i)"
                    let boundsFinite = isFinite3(sum.boundsMin) && isFinite3(sum.boundsMax) && isFinite3(center)
                    if !boundsFinite {
                        let diag = makeMeshDiag(mesh: one.mesh)
                        tools.appendFbxImportLogLine("[FBXMesh] #\(i) SKIP nonFiniteBounds min=\(sum.boundsMin) max=\(sum.boundsMax) center=\(center) nanPos=\(diag.nanPos) nanNrm=\(diag.nanNrm)")
                    } else {
                        assets.setFbxTempMesh(name: tempName, mesh: one.mesh)
                        fbxPreviewMeshes.append(
                            FbxPreviewMeshEntry(
                                name: tempName,
                                center: center,
                                boundsMin: sum.boundsMin,
                                boundsMax: sum.boundsMax,
                                triangleCount: sum.triangleCount
                            )
                        )
                    }

                    // Log a compact per-mesh line (cap to avoid spamming).
                    if i < 24 {
                        tools.appendFbxImportLogLine("[FBXMesh] #\(i) id=\(sum.geometryId) name=\(sum.geometryName) tris=\(sum.triangleCount) verts=\(sum.vertexCount) normals=\(sum.hasNormals) uvs=\(sum.hasUVs)")
                    } else if i == 24 {
                        tools.appendFbxImportLogLine("[FBXMesh] ... (truncated)")
                    }

                    if sum.triangleCount > maxTris {
                        maxTris = sum.triangleCount
                        maxTrisIndex = i
                    }
                }

                // Auto-fit scale (only if user hasn't adjusted it yet).
                // NOTE: For multi-mesh grid preview we normalize each mesh to a fixed visual size.
                // Auto-fit based on raw extents would force scale extremely small and hurt visibility.
                tools.appendFbxImportLogLine("[FBXMesh] autoFit disabled (gridPreview uses normalization)")

                // Keep a "selected" mesh for legacy fields/diagnostics: choose largest triangle mesh.
                if let idx = maxTrisIndex {
                    if idx < fbxPreviewMeshes.count {
                        fbxPreviewMeshName = fbxPreviewMeshes[idx].name
                        fbxPreviewMeshCenter = fbxPreviewMeshes[idx].center
                        tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=\(idx) resource=.fbxTemp(name: \"\(fbxPreviewMeshes[idx].name)\")")
                    } else if !fbxPreviewMeshes.isEmpty {
                        // Fallback if some meshes were skipped: pick first visible entry.
                        fbxPreviewMeshName = fbxPreviewMeshes[0].name
                        fbxPreviewMeshCenter = fbxPreviewMeshes[0].center
                        tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=fallback0 resource=.fbxTemp(name: \"\(fbxPreviewMeshes[0].name)\")")
                    } else {
                        tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=none (no visible meshes)")
                    }
                }

                // Sync initial scale from ToolState once preview meshes become available.
                fbxPreviewMeshScale = tools.getFbxPreviewScale()

                // Optional diag: run on the selected (largest) mesh only.
                if let idx = maxTrisIndex, idx < extractedAll.count {
                    let diag = makeMeshDiag(mesh: extractedAll[idx].mesh)
                    let triCount = max(1, extractedAll[idx].summary.triangleCount)
                    tools.appendFbxImportLogLine("[FBXMeshDiag] selected nanPos=\(diag.nanPos) nanNrm=\(diag.nanNrm) degenerateTris=\(diag.degenerateTris)/\(triCount)")
                }
            } catch {
                tools.appendFbxImportLogLine("[FBXMesh] extract FAILED error=\(error)")
            }

            // Phase 2: extract skeleton (rest pose) and draw debug lines.
            do {
                let skel = try FBXSkeletonExtractor.extractSkeleton(doc: doc)
                let jointCount = skel.joints.count
                let rootCount = skel.jointParents.filter { $0 < 0 }.count
                tools.appendFbxImportLogLine("[FBXSkeleton] joints=\(jointCount) roots=\(rootCount)")

                var lines: [RenderLineVertex] = []
                lines.reserveCapacity(jointCount * 2)
                let col = SIMD3<Float>(0.15, 0.95, 0.35)
                for i in 0..<jointCount {
                    let p = skel.jointParents[i]
                    if p < 0 { continue }
                    let aM = skel.jointGlobalRest[p]
                    let bM = skel.jointGlobalRest[i]
                    let a = SIMD3<Float>(aM.columns.3.x, aM.columns.3.y, aM.columns.3.z)
                    let b = SIMD3<Float>(bM.columns.3.x, bM.columns.3.y, bM.columns.3.z)
                    lines.append(RenderLineVertex(positionWorld: a, color: col))
                    lines.append(RenderLineVertex(positionWorld: b, color: col))
                }
                fbxPreviewSkeletonLines = lines
            } catch {
                fbxPreviewSkeletonLines = []
                tools.appendFbxImportLogLine("[FBXSkeleton] extract FAILED error=\(error)")
            }

            let lines = FBXDump.makeSummaryLines(doc)
            for l in lines {
                tools.appendFbxImportLogLine(l)
            }

            let dtMs = Int(((CFAbsoluteTimeGetCurrent() - t0) * 1000.0).rounded())
            tools.appendFbxImportLogLine("[FBXImport] OK dtMs=\(dtMs)")
        } catch {
            let dtMs = Int(((CFAbsoluteTimeGetCurrent() - t0) * 1000.0).rounded())
            tools.appendFbxImportLogLine("[FBXImport] FAILED dtMs=\(dtMs)")
            tools.appendFbxImportLogLine("[FBXImport] error=\(error)")
        }
    }

    private struct MeshDiag {
        var nanPos: Int
        var nanNrm: Int
        var degenerateTris: Int
    }

    private func makeMeshDiag(mesh: FBXMeshExtractor.MeshData) -> MeshDiag {
        func isBad(_ v: SIMD3<Float>) -> Bool {
            !(v.x.isFinite && v.y.isFinite && v.z.isFinite)
        }

        let nanPos = mesh.positions.reduce(0) { $0 + (isBad($1) ? 1 : 0) }
        let nanNrm = mesh.normals.reduce(0) { $0 + (isBad($1) ? 1 : 0) }

        var degenerate = 0
        if mesh.indices.count >= 3 {
            for t in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
                let i0 = Int(mesh.indices[t + 0])
                let i1 = Int(mesh.indices[t + 1])
                let i2 = Int(mesh.indices[t + 2])
                if i0 < 0 || i1 < 0 || i2 < 0 || i0 >= mesh.positions.count || i1 >= mesh.positions.count || i2 >= mesh.positions.count {
                    degenerate += 1
                    continue
                }
                let p0 = mesh.positions[i0]
                let p1 = mesh.positions[i1]
                let p2 = mesh.positions[i2]
                let e1 = p1 - p0
                let e2 = p2 - p0
                let a2 = simd_length_squared(simd_cross(e1, e2))
                if !a2.isFinite || a2 < 1e-10 {
                    degenerate += 1
                }
            }
        }

        return MeshDiag(nanPos: nanPos, nanNrm: nanNrm, degenerateTris: degenerate)
    }
}

