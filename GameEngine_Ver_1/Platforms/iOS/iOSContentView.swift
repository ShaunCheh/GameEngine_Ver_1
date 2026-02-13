#if canImport(UIKit) && !os(watchOS)
import UIKit
import MetalKit

final class iOSMTKContentView: MTKView {
    weak var ingress: InputIngressPort?
    private var lastRotationRad: CGFloat = 0

    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device)
        isMultipleTouchEnabled = true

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
                print("[iOSMTKContentView] touch phase=\(phase) id=\(id) logical=(\(p.x), \(p.y)) ts=\(t.timestamp)")
            }
#endif

            ingress.onTouch(id: id, locationLogical: p, phase: phase)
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