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
    private let lens = PerspectiveLens()
    private let lighting = RenderLightingRig.headlightPoint()

    private let minDistance: Float = 1.2
    private let maxDistance: Float = 12.0

    private let rotationSpeedRadPerPx: Float = 0.005
    private let zoomSpeedUnitsPerMagnifyDelta: Float = 6.0
    private let rollSpeedRadPerRad: Float = 1.0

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

        // 1) Zoom (pinch / magnify)
        if input.magnificationDelta != 0 {
            camera.distance -= Float(input.magnificationDelta) * zoomSpeedUnitsPerMagnifyDelta
            camera.distance = max(minDistance, min(maxDistance, camera.distance))
        }

        // 2) Rotation (drag)
        var touchRotateDeltaPx = CGPoint.zero
        var mouseRotateDeltaPx = CGPoint.zero

        // iOS: single touch move rotates (ignore when multi-touch active)
        if !input.touches.isEmpty {
            touchRotateDeltaPx = consumeSingleTouchRotateDeltaPx(from: input.touches)
        }

        // macOS: left mouse drag rotates
        if input.pressedMouseButtons.contains(.left) {
            mouseRotateDeltaPx = input.pointerDeltaPx
        }

        // Apply rotations per source so we can keep platform/input-specific feel.
        if touchRotateDeltaPx != .zero {
            // iOS touch feels inverted relative to mouse: flip pitch.
            applyScreenSpaceOrbitDrag(dxPx: Float(touchRotateDeltaPx.x),
                                      dyPx: Float(touchRotateDeltaPx.y),
                                      pitchSign: -1)
        }
        if mouseRotateDeltaPx != .zero {
            applyScreenSpaceOrbitDrag(dxPx: Float(mouseRotateDeltaPx.x),
                                      dyPx: Float(mouseRotateDeltaPx.y),
                                      pitchSign: 1)
        }

        // 3) Roll (Z axis): two-finger rotate gesture / trackpad rotate.
        if input.rotationDeltaRad != 0 {
            // Direct manipulation: rotate gesture should match perceived object rotation.
            // Since we roll the CAMERA, the perceived world/object rotates opposite -> negate.
            let rollRad = -Float(input.rotationDeltaRad) * rollSpeedRadPerRad
            camera.rotate(yawRadians: 0, pitchRadians: 0, rollRadians: rollRad)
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

    private func applyScreenSpaceOrbitDrag(dxPx: Float, dyPx: Float, pitchSign: Float) {
        // Convention: map screen drag direction to perceived rotation direction.
        // (Input Y is down-positive.)
        //
        // - Drag left  -> orbit right => object appears to rotate left  => yaw is -dx
        // - Drag right -> orbit left  => object appears to rotate right => yaw is -dx
        let yawRad = -dxPx * rotationSpeedRadPerPx

        // Pitch sign can be flipped per input source for UX consistency.
        let pitchDeltaRad = pitchSign * dyPx * rotationSpeedRadPerPx

        camera.rotate(yawRadians: yawRad, pitchRadians: pitchDeltaRad)
    }

    private func updateViewMatrix() {
        frameState.viewMatrix = camera.viewMatrix
        frameState.modelMatrix = matrix_identity_float4x4
    }

    var renderCamera: RenderCamera {
        RenderCamera(viewMatrix: frameState.viewMatrix, lens: lens)
    }

    var renderLighting: RenderLightingRig {
        lighting
    }
}
