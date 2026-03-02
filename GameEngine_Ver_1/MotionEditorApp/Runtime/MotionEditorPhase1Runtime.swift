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

        OrbitCameraControllerSystem.step(
            rig: &orbitRig,
            lens: lens,
            inputState: &orbitInputState,
            input: ctx.rawInput,
            viewportRectPxTopLeft: vpRect,
            config: orbitConfig
        )

        return makeFrame(viewportLayout: ctx.viewportLayout)
    }

    func onFocusLost() {
        // Reset orbit touch tracking to avoid stuck deltas across focus transitions.
        orbitInputState = .init()
    }

    private func makeFrame(viewportLayout: ViewportSystem.ViewportLayout) -> RenderFrame {
        _ = viewportLayout

        let cam = RenderCamera(viewMatrix: orbitRig.viewMatrix, lens: lens)
        let lighting = RenderLightingRig.headlightPoint()

        let item = RenderItem(
            mesh: .glb(name: "fbx-nier"),
            shading: .litLambert,
            modelMatrix: matrix_identity_float4x4,
            skinningMode: .restPose,
            jointMatricesModel: nil,
            debugDrawAxes: false,
            debugDrawSkeleton: true,
            debugSkeletonStyle: .rods3D(radiusModel: 0.03, sides: 10, capped: true),
            debugSkeletonDepthMode: .overlay,
            debugSkeletonPickable: false,
            debugSelectedSkeletonBone: nil,
            debugSkeletonGizmoJointIndex: nil,
            debugSkeletonGizmoFacingMode: .screen,
            debugShowSkeletonRotationGizmo: false,
            debugGizmoHotAxis: nil,
            debugGizmoActiveAxis: nil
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

