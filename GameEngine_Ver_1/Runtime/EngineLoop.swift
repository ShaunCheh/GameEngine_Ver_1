import Foundation
import MetalKit

protocol EngineLoopDriver: AnyObject {
    func engineLoopDraw(in view: MTKView)
    func engineLoop(_ view: MTKView, drawableSizeWillChange size: CGSize)
}

final class EngineLoop: NSObject, MTKViewDelegate {
    private weak var driver: EngineLoopDriver?

    init(driver: EngineLoopDriver) {
        self.driver = driver
        super.init()
    }

    convenience init(runtime: EngineRuntime) {
        self.init(driver: runtime)
    }

    func draw(in view: MTKView) {
        driver?.engineLoopDraw(in: view)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        driver?.engineLoop(view, drawableSizeWillChange: size)
    }
}

extension EngineRuntime: EngineLoopDriver {
    func engineLoopDraw(in view: MTKView) {
        _ = view
        tickRenderFrame()
    }

    func engineLoop(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        _ = view
        _ = size
        refreshPresentationSample()
    }
}
