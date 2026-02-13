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

    // MARK: - Orbit camera state

    private let camera = OrbitCamera(target: SIMD3<Float>(0, 0, 0), distance: 3.0)

    private let minDistance: Float = 1.2
    private let maxDistance: Float = 12.0

    private let rotationSpeedRadPerPx: Float = 0.005
    private let zoomSpeedUnitsPerScrollPx: Float = 0.01

    // MARK: - Touch tracking (in px)

    private var touchPositionsPx: [Int: CGPoint] = [:]

    // MARK: - Consume-once guard

    private var lastConsumedInputSerial: UInt64 = 0

    init() {
        self.frameState = .init(viewMatrix: matrix_identity_float4x4,
                                modelMatrix: matrix_identity_float4x4)
        updateViewMatrix()
    }

    func update(input: InputSystem.InputSnapshot) {
        // Important: InputSnapshot contains per-drain deltas; ensure we consume them once.
        guard input.serial != lastConsumedInputSerial else { return }
        lastConsumedInputSerial = input.serial

        // 1) Zoom (scroll wheel / trackpad scroll)
        if input.scrollDelta.y != 0 {
            camera.distance -= Float(input.scrollDelta.y) * zoomSpeedUnitsPerScrollPx
            camera.distance = max(minDistance, min(maxDistance, camera.distance))
        }

        // 2) Rotation (drag)
        var rotateDeltaPx = CGPoint.zero

        // iOS: single touch move rotates (ignore when multi-touch active)
        if !input.touches.isEmpty {
            rotateDeltaPx = consumeSingleTouchRotateDeltaPx(from: input.touches)
        }

        // macOS: left mouse drag rotates
        if input.pressedMouseButtons.contains(.left) {
            rotateDeltaPx.x += input.pointerDeltaPx.x
            rotateDeltaPx.y += input.pointerDeltaPx.y
        }

        if rotateDeltaPx.x != 0 || rotateDeltaPx.y != 0 {
            applyScreenSpaceOrbitDrag(dxPx: Float(rotateDeltaPx.x), dyPx: Float(rotateDeltaPx.y))
        }

        updateViewMatrix()
    }

    private func consumeSingleTouchRotateDeltaPx(from events: [InputSystem.TouchPoint]) -> CGPoint {
        var delta = CGPoint.zero

        for e in events {
            switch e.phase {
            case .began:
                touchPositionsPx[e.id] = e.positionPx

            case .moved:
                // Only rotate if exactly 1 active touch; ignore when multi-touch active.
                if touchPositionsPx.count == 1, let prev = touchPositionsPx[e.id] {
                    delta.x += e.positionPx.x - prev.x
                    delta.y += e.positionPx.y - prev.y
                }
                touchPositionsPx[e.id] = e.positionPx

            case .ended, .cancelled:
                touchPositionsPx.removeValue(forKey: e.id)
            }
        }

        // If multi-touch is active, suppress rotation completely.
        if touchPositionsPx.count != 1 {
            return .zero
        }
        return delta
    }

    private func applyScreenSpaceOrbitDrag(dxPx: Float, dyPx: Float) {
        let yawRad = dxPx * rotationSpeedRadPerPx

        // Input Y is "down-positive" (UIKit / our macOS unification).
        // Dragging up should pitch up => negate dy.
        let pitchDeltaRad = -dyPx * rotationSpeedRadPerPx

        camera.rotate(yawRadians: yawRad, pitchRadians: pitchDeltaRad)
    }

    private func updateViewMatrix() {
        frameState.viewMatrix = camera.viewMatrix
        frameState.modelMatrix = matrix_identity_float4x4
    }
}
