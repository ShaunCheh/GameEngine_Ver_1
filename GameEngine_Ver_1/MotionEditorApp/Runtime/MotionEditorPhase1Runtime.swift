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
    private var fbxPreviewSelectedMeshIndex: Int? = nil
    private struct FbxPreviewMeshEntry {
        var name: String
        var boundsMin: SIMD3<Float>
        var boundsMax: SIMD3<Float>
        var triangleCount: Int
        var geometryId: Int64
        var modelId: Int64?
        var modelName: String?
        var modelGlobal: simd_float4x4
    }
    private var fbxPreviewMeshes: [FbxPreviewMeshEntry] = []
    private var fbxPreviewSkeletonLines: [RenderLineVertex] = []

    // Async FBX import: parse/extract off the render thread, then apply results in Runtime tick.
    private let fbxImportLock = NSLock()
    private var fbxImportSerial: Int = 0
    private var fbxImportPendingA2: FbxImportA2Result? = nil

    private struct FbxImportA2Result {
        var serial: Int
        var debugName: String
        var urlPath: String
        var bytes: Int
        var extractedAll: [(mesh: FBXMeshExtractor.MeshData, summary: FBXMeshExtractor.MeshSummary)]
        var placement: FBXModelPlacementExtractor.Placement?
        var skeletonLines: [RenderLineVertex]
        var skeletonJointCount: Int
        var skeletonRootCount: Int
        var dumpLines: [String]
        var dtReadMs: Int
        var dtParseMs: Int
        var dtExtractMs: Int
        var dtPlacementMs: Int
        var dtSkeletonMs: Int
    }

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
                startFbxImportA2_2AAsync(tools: ctx.tools)

            case .fbxImportApplyA2_2A(let serial):
                applyFbxImportA2_2AIfReady(serial: serial, tools: ctx.tools, assets: ctx.assets)

            case .fbxImportClearLog:
                ctx.tools.clearFbxImportLog()

            case .fbxPreviewScaleCommit:
                fbxPreviewMeshScale = ctx.tools.getFbxPreviewScale()

            case .fbxPreviewSelectMesh(let idx):
                let clamped: Int? = {
                    if idx < 0 { return nil }
                    if idx >= fbxPreviewMeshes.count { return nil }
                    return idx
                }()
                fbxPreviewSelectedMeshIndex = clamped
                ctx.tools.setFbxPreviewSelectedMeshIndex(clamped)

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

                case .fbxPreviewSelectMesh:
                    break

                case .fbxImportApplyA2_2A:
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
        var outline: RenderOutlineRequest? = nil
        let previewItems: [RenderItem] = {
            guard !fbxPreviewMeshes.isEmpty else { return [] }

            var items: [RenderItem] = []
            items.reserveCapacity(fbxPreviewMeshes.count)

            for (i, e) in fbxPreviewMeshes.enumerated() {
                // Place meshes using FBX's original Model transforms (global), not the debug grid layout.
                // Keep the UI scale slider as an additional uniform scale (default 1.0).
                let s = simd_float4x4.scaleUniform(fbxPreviewMeshScale)
                let m = e.modelGlobal * s
                if let sel = fbxPreviewSelectedMeshIndex, sel == i {
                    outline = RenderOutlineRequest(
                        mesh: .fbxTemp(name: e.name),
                        modelMatrix: m,
                        color: SIMD3<Float>(1, 0, 0),
                        thicknessPx: 2
                    )
                }

                items.append(
                    RenderItem(
                        mesh: .fbxTemp(name: e.name),
                        // Use unlit first to validate geometry independent of normal mapping.
                        shading: .unlitVertexColor,
                        modelMatrix: m,
                        skinningMode: .none,
                        jointMatricesModel: nil,
                        debugDrawAxes: (i == 0),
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
            outline: outline,
            debugLineBatches: fbxPreviewSkeletonLines.isEmpty
                ? []
                : [RenderLineBatch(vertices: fbxPreviewSkeletonLines, depthMode: .overlay)],
            extraPasses: [],
            ui: nil
        )
    }

    private func startFbxImportA2_2AAsync(tools: MotionEditorToolState) {
        let debugName = "A2/2A.fbx"
        let serial: Int = {
            fbxImportLock.lock(); defer { fbxImportLock.unlock() }
            fbxImportSerial += 1
            return fbxImportSerial
        }()

        // Reset selection/UI list immediately so the panel reflects the new run.
        tools.setFbxPreviewMeshList([])
        tools.setFbxPreviewSelectedMeshIndex(nil)
        fbxPreviewSelectedMeshIndex = nil

        tools.appendFbxImportLogLine("=== FBX Import: \(debugName) ===")
        tools.appendFbxImportLogLine("[FBXImport] features: zlibArrays=enabled")
        tools.appendFbxImportLogLine("[FBXImport] mode=async serial=\(serial)")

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

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let t0 = CFAbsoluteTimeGetCurrent()

            do {
                let tRead0 = CFAbsoluteTimeGetCurrent()
                let data = try Data(contentsOf: url)
                let dtReadMs = Int(((CFAbsoluteTimeGetCurrent() - tRead0) * 1000.0).rounded())
                tools.appendFbxImportLogLine("[FBXImport] bytes=\(data.count) dtReadMs=\(dtReadMs)")

                let tParse0 = CFAbsoluteTimeGetCurrent()
                let doc = try FBXBinaryParser.parse(data, debugName: debugName)
                let dtParseMs = Int(((CFAbsoluteTimeGetCurrent() - tParse0) * 1000.0).rounded())
                tools.appendFbxImportLogLine("[FBXImport] parsedDom dtParseMs=\(dtParseMs)")

                let tExt0 = CFAbsoluteTimeGetCurrent()
                let extractedAll = try FBXMeshExtractor.extractAllMeshes(doc: doc)
                let dtExtractMs = Int(((CFAbsoluteTimeGetCurrent() - tExt0) * 1000.0).rounded())
                tools.appendFbxImportLogLine("[FBXMesh] extractedMeshes=\(extractedAll.count) dtExtractMs=\(dtExtractMs)")

                let tPl0 = CFAbsoluteTimeGetCurrent()
                let placement = try? FBXModelPlacementExtractor.extractPlacement(doc: doc)
                let dtPlacementMs = Int(((CFAbsoluteTimeGetCurrent() - tPl0) * 1000.0).rounded())
                tools.appendFbxImportLogLine("[FBXMesh] extractedPlacement=\(placement != nil) dtPlacementMs=\(dtPlacementMs)")
                if let placement, !placement.diagnostics.isEmpty {
                    let n = min(24, placement.diagnostics.count)
                    for i in 0..<n {
                        tools.appendFbxImportLogLine(placement.diagnostics[i])
                    }
                    if placement.diagnostics.count > n {
                        tools.appendFbxImportLogLine("[FBXPlacement] ... (truncated \(placement.diagnostics.count - n))")
                    }
                }

                let tSk0 = CFAbsoluteTimeGetCurrent()
                var skLines: [RenderLineVertex] = []
                var skJoints = 0
                var skRoots = 0
                do {
                    let skel = try FBXSkeletonExtractor.extractSkeleton(doc: doc)
                    skJoints = skel.joints.count
                    skRoots = skel.jointParents.filter { $0 < 0 }.count
                    let col = SIMD3<Float>(0.15, 0.95, 0.35)
                    skLines.reserveCapacity(skJoints * 2)
                    if skJoints > 0 {
                        for i in 0..<skJoints {
                            let p = skel.jointParents[i]
                            if p < 0 { continue }
                            let aM = skel.jointGlobalRest[p]
                            let bM = skel.jointGlobalRest[i]
                            let a = SIMD3<Float>(aM.columns.3.x, aM.columns.3.y, aM.columns.3.z)
                            let b = SIMD3<Float>(bM.columns.3.x, bM.columns.3.y, bM.columns.3.z)
                            skLines.append(RenderLineVertex(positionWorld: a, color: col))
                            skLines.append(RenderLineVertex(positionWorld: b, color: col))
                        }
                    }
                } catch {
                    tools.appendFbxImportLogLine("[FBXSkeleton] extract FAILED error=\(error)")
                    skLines = []
                }
                let dtSkeletonMs = Int(((CFAbsoluteTimeGetCurrent() - tSk0) * 1000.0).rounded())
                tools.appendFbxImportLogLine("[FBXSkeleton] joints=\(skJoints) roots=\(skRoots) dtSkeletonMs=\(dtSkeletonMs)")

                let dumpLines = FBXDump.makeSummaryLines(doc)

                // Discard stale results if a newer import has started.
                let shouldPublish: Bool = {
                    self.fbxImportLock.lock(); defer { self.fbxImportLock.unlock() }
                    return serial == self.fbxImportSerial
                }()
                if !shouldPublish {
                    tools.appendFbxImportLogLine("[FBXImport] asyncDone stale serial=\(serial) (discarded)")
                    return
                }

                let res = FbxImportA2Result(
                    serial: serial,
                    debugName: debugName,
                    urlPath: url.path,
                    bytes: data.count,
                    extractedAll: extractedAll,
                    placement: placement,
                    skeletonLines: skLines,
                    skeletonJointCount: skJoints,
                    skeletonRootCount: skRoots,
                    dumpLines: dumpLines,
                    dtReadMs: dtReadMs,
                    dtParseMs: dtParseMs,
                    dtExtractMs: dtExtractMs,
                    dtPlacementMs: dtPlacementMs,
                    dtSkeletonMs: dtSkeletonMs
                )

                self.fbxImportLock.lock()
                self.fbxImportPendingA2 = res
                self.fbxImportLock.unlock()
                tools.enqueue(.fbxImportApplyA2_2A(serial: serial))

                let dtTotalMs = Int(((CFAbsoluteTimeGetCurrent() - t0) * 1000.0).rounded())
                tools.appendFbxImportLogLine("[FBXImport] asyncDone serial=\(serial) dtTotalMs=\(dtTotalMs)")
            } catch {
                let dtTotalMs = Int(((CFAbsoluteTimeGetCurrent() - t0) * 1000.0).rounded())
                tools.appendFbxImportLogLine("[FBXImport] FAILED serial=\(serial) dtMs=\(dtTotalMs)")
                tools.appendFbxImportLogLine("[FBXImport] error=\(error)")
            }
        }
    }

    private func applyFbxImportA2_2AIfReady(serial: Int, tools: MotionEditorToolState, assets: AssetManager) {
        let res: FbxImportA2Result? = {
            fbxImportLock.lock(); defer { fbxImportLock.unlock() }
            guard let p = fbxImportPendingA2, p.serial == serial else { return nil }
            fbxImportPendingA2 = nil
            return p
        }()
        guard let res else {
            tools.appendFbxImportLogLine("[FBXImport] apply skipped (no pending) serial=\(serial)")
            return
        }

        let tApply0 = CFAbsoluteTimeGetCurrent()

        let extractedAll = res.extractedAll
        let placement = res.placement

        // Clear previous preview list; keep the last single-mesh fields for compatibility.
        fbxPreviewMeshes.removeAll(keepingCapacity: true)
        fbxPreviewMeshName = nil

        // Register each mesh as its own temp resource name.
        var maxTris = 0
        var maxTrisIndex: Int? = nil
        var bestListIndex: Int? = nil
        var bestListTris: Int = -1

        // Track overall world bounds for camera targeting (using Model transforms).
        var worldMin = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
        var worldMax = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)

        for (i, one) in extractedAll.enumerated() {
            let sum = one.summary
            let tempName = "A2/2A#\(i)"
            let localCenter = (sum.boundsMin + sum.boundsMax) * 0.5
            let boundsFinite = isFinite3(sum.boundsMin) && isFinite3(sum.boundsMax) && isFinite3(localCenter)
            if !boundsFinite {
                let diag = makeMeshDiag(mesh: one.mesh)
                tools.appendFbxImportLogLine(
                    "[FBXMesh] #\(i) SKIP nonFiniteBounds"
                    + " min=\(sum.boundsMin) max=\(sum.boundsMax) center=\(localCenter)"
                    + " nanPos=\(diag.nanPos) nanNrm=\(diag.nanNrm)"
                    + " nonFiniteCP=\(sum.nonFiniteControlPointCount)"
                    + " dropTriNFPos=\(sum.droppedTrianglesNonFinitePos)"
                    + " sampleCP=\(sum.nonFiniteControlPointSample)"
                    + " overflowCP=\(sum.overflowControlPointCount)"
                    + " dropTriOverflow=\(sum.droppedTrianglesOverflowPos)"
                    + " sampleOverflowCP=\(sum.overflowControlPointSample)"
                )
            } else {
                assets.setFbxTempMesh(name: tempName, mesh: one.mesh)
                let geoId = sum.geometryId
                let modelId = placement?.modelIdByGeometryId[geoId]
                let modelName = modelId.flatMap { placement?.modelNameById[$0] }
                let modelGlobal = modelId.flatMap { placement?.modelGlobalById[$0] } ?? matrix_identity_float4x4

                // Expand overall world bounds using transformed local AABB corners.
                let bmin = sum.boundsMin
                let bmax = sum.boundsMax
                let corners: [SIMD3<Float>] = [
                    SIMD3<Float>(bmin.x, bmin.y, bmin.z),
                    SIMD3<Float>(bmax.x, bmin.y, bmin.z),
                    SIMD3<Float>(bmin.x, bmax.y, bmin.z),
                    SIMD3<Float>(bmax.x, bmax.y, bmin.z),
                    SIMD3<Float>(bmin.x, bmin.y, bmax.z),
                    SIMD3<Float>(bmax.x, bmin.y, bmax.z),
                    SIMD3<Float>(bmin.x, bmax.y, bmax.z),
                    SIMD3<Float>(bmax.x, bmax.y, bmax.z),
                ]
                for c in corners {
                    let p4 = modelGlobal * SIMD4<Float>(c.x, c.y, c.z, 1)
                    let p = SIMD3<Float>(p4.x, p4.y, p4.z)
                    if isFinite3(p) {
                        worldMin = simd_min(worldMin, p)
                        worldMax = simd_max(worldMax, p)
                    }
                }

                fbxPreviewMeshes.append(
                    FbxPreviewMeshEntry(
                        name: tempName,
                        boundsMin: sum.boundsMin,
                        boundsMax: sum.boundsMax,
                        triangleCount: sum.triangleCount,
                        geometryId: geoId,
                        modelId: modelId,
                        modelName: modelName,
                        modelGlobal: modelGlobal
                    )
                )

                let listIndex = fbxPreviewMeshes.count - 1
                if sum.triangleCount > bestListTris {
                    bestListTris = sum.triangleCount
                    bestListIndex = listIndex
                }
            }

            // Log a compact per-mesh line (cap to avoid spamming).
            if i < 24 {
                let modelInfo: String = {
                    let mid = placement?.modelIdByGeometryId[sum.geometryId]
                    let mname = mid.flatMap { placement?.modelNameById[$0] }
                    if let mid, let mname { return " model=\(mname)(\(mid))" }
                    if let mid { return " modelId=\(mid)" }
                    return ""
                }()
                let nfInfo: String = {
                    if sum.nonFiniteControlPointCount <= 0 && sum.droppedTrianglesNonFinitePos <= 0 { return "" }
                    return " nonFiniteCP=\(sum.nonFiniteControlPointCount) dropTriNFPos=\(sum.droppedTrianglesNonFinitePos) sampleCP=\(sum.nonFiniteControlPointSample)"
                }()
                let ovInfo: String = {
                    if sum.overflowControlPointCount <= 0 && sum.droppedTrianglesOverflowPos <= 0 { return "" }
                    return " overflowCP=\(sum.overflowControlPointCount) dropTriOverflow=\(sum.droppedTrianglesOverflowPos) sampleOverflowCP=\(sum.overflowControlPointSample)"
                }()
                tools.appendFbxImportLogLine("[FBXMesh] #\(i) id=\(sum.geometryId) name=\(sum.geometryName) tris=\(sum.triangleCount) verts=\(sum.vertexCount) normals=\(sum.hasNormals) uvs=\(sum.hasUVs)\(modelInfo)\(nfInfo)\(ovInfo)")
            } else if i == 24 {
                tools.appendFbxImportLogLine("[FBXMesh] ... (truncated)")
            }

            if sum.triangleCount > maxTris {
                maxTris = sum.triangleCount
                maxTrisIndex = i
            }
        }

        tools.appendFbxImportLogLine("[FBXMesh] placement=fbxModelTransforms (no grid normalization)")

        if isFinite3(worldMin), isFinite3(worldMax),
           worldMin.x <= worldMax.x, worldMin.y <= worldMax.y, worldMin.z <= worldMax.z {
            let centerWorld = (worldMin + worldMax) * 0.5
            let d = worldMax - worldMin
            let extent = max(d.x, max(d.y, d.z))
            orbitRig.target = centerWorld
            let desiredDistance = max(orbitRig.distance, max(3.0, extent * 1.25))
            orbitRig.distance = desiredDistance
            fbxPreviewMeshCenter = centerWorld

            // Keep farZ large enough so the fitted target isn't clipped.
            // If farZ is too small relative to distance, the entire model can disappear.
            let desiredFar = max(lens.farZ, desiredDistance * 2.5)
            let clampedFar = min(max(desiredFar, 2000.0), 2_000_000.0)
            if clampedFar != lens.farZ {
                lens.farZ = clampedFar
            }
            tools.appendFbxImportLogLine(
                "[FBXCamFit]"
                + " center=\(centerWorld)"
                + " extent=\(extent)"
                + " distance=\(desiredDistance)"
                + " farZ=\(lens.farZ)"
                + (desiredFar != clampedFar ? " FAR_CLAMP" : "")
            )
        } else {
            tools.appendFbxImportLogLine("[FBXCamFit] skip (invalid world bounds) worldMin=\(worldMin) worldMax=\(worldMax)")
        }

        let listItems: [MotionEditorToolState.FbxPreviewMeshListItem] = fbxPreviewMeshes.enumerated().map { (i, e) in
            let dn = e.modelName ?? "geoId=\(e.geometryId)"
            return MotionEditorToolState.FbxPreviewMeshListItem(
                index: i,
                resourceName: e.name,
                displayName: dn,
                triangleCount: e.triangleCount
            )
        }
        tools.setFbxPreviewMeshList(listItems)

        let preferred = tools.getFbxPreviewSelectedMeshIndex()
        let selected: Int? = {
            if let p = preferred, p >= 0, p < fbxPreviewMeshes.count { return p }
            if let b = bestListIndex, b >= 0, b < fbxPreviewMeshes.count { return b }
            if !fbxPreviewMeshes.isEmpty { return 0 }
            return nil
        }()
        fbxPreviewSelectedMeshIndex = selected
        tools.setFbxPreviewSelectedMeshIndex(selected)
        if let s = selected, s >= 0, s < fbxPreviewMeshes.count {
            fbxPreviewMeshName = fbxPreviewMeshes[s].name
            tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=\(s) resource=.fbxTemp(name: \"\(fbxPreviewMeshes[s].name)\")")
        } else {
            fbxPreviewMeshName = nil
            tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=none (no visible meshes)")
        }

        fbxPreviewMeshScale = tools.getFbxPreviewScale()

        if let idx = maxTrisIndex, idx < extractedAll.count {
            let diag = makeMeshDiag(mesh: extractedAll[idx].mesh)
            let triCount = max(1, extractedAll[idx].summary.triangleCount)
            tools.appendFbxImportLogLine("[FBXMeshDiag] selected nanPos=\(diag.nanPos) nanNrm=\(diag.nanNrm) degenerateTris=\(diag.degenerateTris)/\(triCount)")
        }

        fbxPreviewSkeletonLines = res.skeletonLines
        for l in res.dumpLines { tools.appendFbxImportLogLine(l) }

        let dtApplyMs = Int(((CFAbsoluteTimeGetCurrent() - tApply0) * 1000.0).rounded())
        tools.appendFbxImportLogLine("[FBXImport] apply OK serial=\(serial) dtApplyMs=\(dtApplyMs)"
                                     + " dtReadMs=\(res.dtReadMs)"
                                     + " dtParseMs=\(res.dtParseMs)"
                                     + " dtExtractMs=\(res.dtExtractMs)"
                                     + " dtPlacementMs=\(res.dtPlacementMs)"
                                     + " dtSkeletonMs=\(res.dtSkeletonMs)")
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

