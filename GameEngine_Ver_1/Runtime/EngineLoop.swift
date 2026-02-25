import Foundation
import MetalKit

final class EngineLoop: NSObject, MTKViewDelegate {
    private let runtime: EngineRuntime

    init(runtime: EngineRuntime) {
        self.runtime = runtime
        super.init()
    }

    func draw(in view: MTKView) {
        runtime.tickRenderFrame()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        runtime.refreshPresentationSample()
    }
}
