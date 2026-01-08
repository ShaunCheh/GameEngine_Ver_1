#if canImport(UIKit) && !os(watchOS)
import UIKit
import MetalKit

final class iOSMTKContentView: MTKView {
    private var backend: iOSPlatformBackend!

    init(frame: CGRect, device: MTLDevice?, sink: PInputEventSink) {
        super.init(frame: frame, device: device)
        self.backend = iOSPlatformBackend(view: self, sink: sink)
        isMultipleTouchEnabled = true
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        print("iOSContentView touchesBegan")
        backend.handleTouchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        print("iOSContentView touchesMoved")
        backend.handleTouchesMoved(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        print("iOSContentView touchesEnded")
        backend.handleTouchesEnded(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        print("iOSContentView touchesCancelled")
        backend.handleTouchesEnded(touches, with: event)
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