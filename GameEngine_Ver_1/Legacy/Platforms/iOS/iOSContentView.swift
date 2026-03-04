#if canImport(UIKit) && !os(watchOS)
import UIKit
import MetalKit

final class iOSMTKContentView: MTKView {
    weak var ingress: InputIngressPort?
    private var lastRotationRad: CGFloat = 0

    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device)
        isMultipleTouchEnabled = true

        // Two-finger pinch -> camera zoom (distance).
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinchGesture(_:)))
        pinch.cancelsTouchesInView = false
        addGestureRecognizer(pinch)

        // Two-finger rotation -> camera roll (Z axis around view direction).
        let rotate = UIRotationGestureRecognizer(target: self, action: #selector(onRotateGesture(_:)))
        rotate.cancelsTouchesInView = false
        addGestureRecognizer(rotate)
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: .began)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: .moved)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: .ended)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: .cancelled)
    }

    private func forward(_ touches: Set<UITouch>, phase: InputSystem.TouchPhase) {
        guard let ingress else {
#if DEBUG
            print("[iOSMTKContentView] ingress is nil, phase=\(phase), touches=\(touches.count)")
#endif
            return
        }
        for t in touches {
            let id = ObjectIdentifier(t).hashValue
            let p = t.location(in: self)

#if DEBUG
            // Purpose: 触摸日志（用于验证平台触摸回调是否正常触发）
            // Note: moved 事件非常频繁，这里默认只打印 began/ended/cancelled，避免刷屏
            if phase != .moved {
                let b = bounds.size
                let ds = drawableSize
                let screenScale = window?.screen.scale ?? UIScreen.main.scale
                let sx = (b.width > 1) ? (ds.width / b.width) : 0
                let sy = (b.height > 1) ? (ds.height / b.height) : 0
                print("[iOSMTKContentView] touch phase=\(phase) id=\(id) logical=(\(p.x), \(p.y)) ts=\(t.timestamp) bounds=\(b) drawable=\(ds) screenScale=\(screenScale) contentScaleFactor=\(contentScaleFactor) sx=\(sx) sy=\(sy)")
            }
#endif

            ingress.onTouch(id: id, locationLogical: p, phase: phase)
        }
    }

    @objc private func onPinchGesture(_ g: UIPinchGestureRecognizer) {
        guard let ingress else { return }

        switch g.state {
        case .began:
            // Reset baseline so subsequent updates are incremental.
            g.scale = 1
        case .changed:
            // Convention: delta > 0 means "zoom in" (content larger).
            let delta = g.scale - 1
            if delta != 0 {
                ingress.onMagnifyDeltaLogical(delta)
            }
            // Make it incremental.
            g.scale = 1
        case .ended, .cancelled, .failed:
            g.scale = 1
        default:
            break
        }
    }

    @objc private func onRotateGesture(_ g: UIRotationGestureRecognizer) {
        guard let ingress else { return }

        switch g.state {
        case .began:
            lastRotationRad = g.rotation
        case .changed:
            let delta = g.rotation - lastRotationRad
            lastRotationRad = g.rotation
            if delta != 0 {
                ingress.onRotateDeltaRadiansLogical(delta)
            }
        case .ended, .cancelled, .failed:
            lastRotationRad = 0
        default:
            break
        }
    }
}


final class TouchTestView: UIView {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        print("TouchTestView touchesBegan")
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        print("TouchTestView touchesMoved")
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        print("TouchTestView touchesEnded")
    }
}

#endif