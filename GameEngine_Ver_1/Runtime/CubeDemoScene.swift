import Foundation
import CoreGraphics
import simd

/// Demo scene: render a cube with an orbit camera.
///
/// Controls:
/// - iOS: single-finger drag rotates camera; pinch zoom changes distance.
/// - macOS: left-mouse drag rotates camera; trackpad magnify zoom changes distance.
final class CubeDemoScene {
    struct FrameState {
        var viewMatrix: simd_float4x4
        var modelMatrix: simd_float4x4
    }

    private(set) var frameState: FrameState

    // MARK: Orbit camera state

    private var yaw: Float = 0
    private var pitch: Float = 0.25
    private var distance: Float = 3.0

    private let minDistance: Float = 1.2
    private let maxDistance: Float = 12.0

    private let rotationSpeedRadPerPx: Float = 0.005
    private let zoomSpeedUnitsPerDelta: Float = 6.0

    // MARK: Touch tracking (in px)

    private var touchPositionsPx: [Int: CGPoint] = [:]

    init() {
        self.frameState = .init(viewMatrix: matrix_identity_float4x4,
                                modelMatrix: matrix_identity_float4x4)
        updateViewMatrix()
    }

    func update(input: InputSystem.InputSnapshot) {
        // 1) Zoom (pinch / magnify)
        if input.zoomDelta != 0 {
            let dz = Float(input.zoomDelta)
            // Positive dz means "zoom in" -> reduce distance.
            distance -= dz * zoomSpeedUnitsPerDelta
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
            let dx = Float(rotateDeltaPx.x)
            let dy = Float(rotateDeltaPx.y)

            yaw += dx * rotationSpeedRadPerPx
            // screen y is down; dragging up should pitch up => subtract dy.
            pitch -= dy * rotationSpeedRadPerPx
            pitch = max(-1.4, min(1.4, pitch))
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
                // Only rotate if exactly 1 active touch; ignore when pinching.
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

    private func updateViewMatrix() {
        let target = SIMD3<Float>(0, 0, 0)
        let eye = computeEyePosition()
        frameState.viewMatrix = simd_float4x4.lookAtRH(eye: eye, center: target, up: SIMD3<Float>(0, 1, 0))
        frameState.modelMatrix = matrix_identity_float4x4
    }

    private func computeEyePosition() -> SIMD3<Float> {
        let cosPitch = Float(cos(Double(pitch)))
        let sinPitch = Float(sin(Double(pitch)))
        let cosYaw = Float(cos(Double(yaw)))
        let sinYaw = Float(sin(Double(yaw)))

        return SIMD3<Float>(
            distance * cosPitch * sinYaw,
            distance * sinPitch,
            distance * cosPitch * cosYaw
        )
    }
}

