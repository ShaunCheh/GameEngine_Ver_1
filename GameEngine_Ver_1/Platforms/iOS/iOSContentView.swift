#if canImport(UIKit) && !os(watchOS)
import UIKit
import MetalKit

final class iOSMTKContentView: MTKView {
    weak var ingress: InputIngressPort?

    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device)
        isMultipleTouchEnabled = true

        // Purpose: 双指缩放（pinch）用于 zoom（camera distance）
        // Note: 通过 InputIngressPort 进入引擎输入系统，保持平台层只做事件采集/转发
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        addGestureRecognizer(pinch)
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

    @objc private func handlePinch(_ gr: UIPinchGestureRecognizer) {
        guard let ingress else { return }
        guard gr.state == .changed else {
            if gr.state == .ended || gr.state == .cancelled || gr.state == .failed {
                gr.scale = 1
            }
            return
        }

        // Purpose: 增量 magnification（>0 pinch out, <0 pinch in）
        let delta = gr.scale - 1
        if delta != 0 {
            ingress.onZoomDelta(delta)
        }
        gr.scale = 1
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