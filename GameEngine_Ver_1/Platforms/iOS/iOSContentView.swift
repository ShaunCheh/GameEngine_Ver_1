import MetalKit
final class iOSMTKContentView: MTKView {
    private let backend: iOSPlatformBackend

    init(frame: CGRect, device: MTLDevice?, backend: iOSPlatformBackend) {
        self.backend = backend
        super.init(frame: frame, device: device)
        isMultipleTouchEnabled = true
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        backend.handleTouchesBegan(touches, with: event)
    }
}
