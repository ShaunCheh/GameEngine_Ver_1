import CoreGraphics
import simd

/// Demo scene: render a cube with a screen-space orbit camera.
///
/// Screen-space orbit convention (camera-local axes):
/// - +X: screen right
/// - +Y: screen up
/// - +Z: out of the screen (towards viewer)
///
/// Drag mapping:
/// - Horizontal drag rotates around camera-local +Y (screen up)
/// - Vertical drag rotates around camera-local +X (screen right)
final class CubeDemoScene {
    struct FrameState {
        var viewMatrix: simd_float4x4
        var modelMatrix: simd_float4x4
    }

    private(set) var frameState: FrameState

    // MARK: - Orbit camera state

    private var target = SIMD3<Float>(0, 0, 0)
    private var distance: Float = 3.0

    /// Camera orientation (local -> world).
    private var q = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))

    /// Scalar pitch accumulator for clamping (radians).
    private var pitch: Float = 0.25
    private let pitchLimit: Float = 1.4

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
            distance -= Float(input.scrollDelta.y) * zoomSpeedUnitsPerScrollPx
            distance = max(minDistance, min(maxDistance, distance))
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

        // 1) Yaw: rotate around camera-local +Y (screen up).
        q = simd_normalize(q * simd_quatf(angle: yawRad, axis: SIMD3<Float>(0, 1, 0)))

        // 2) Pitch: rotate around camera-local +X (screen right), with clamp.
        let newPitch = max(-pitchLimit, min(pitchLimit, pitch + pitchDeltaRad))
        let dp = newPitch - pitch
        pitch = newPitch
        if dp != 0 {
            q = simd_normalize(q * simd_quatf(angle: dp, axis: SIMD3<Float>(1, 0, 0)))
        }
    }

    private func updateViewMatrix() {
        let eye = target + q.act(SIMD3<Float>(0, 0, distance))
        let up = q.act(SIMD3<Float>(0, 1, 0))
        frameState.viewMatrix = simd_float4x4.lookAtRH(eye: eye, center: target, up: up)
        frameState.modelMatrix = matrix_identity_float4x4
    }
}
