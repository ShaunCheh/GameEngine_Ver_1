import Foundation
import MetalKit

final class Renderer {
    private let queue: MTLCommandQueue
    private weak var view: MTKView?
    private let viewports: ViewportSystem

    init(mtkView: MTKView, viewports: ViewportSystem) {
        self.view = mtkView
        self.viewports = viewports
        guard let device = mtkView.device else {
            fatalError("MTKView.device must be set before creating Renderer")
        }
        guard let q = device.makeCommandQueue() else {
            fatalError("Failed to create MTLCommandQueue")
        }
        self.queue = q
    }

    func drawFrame() {
        guard let v = view,
              let drawable = v.currentDrawable,
              let rpd = v.currentRenderPassDescriptor,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

        let layout = viewports.layout
        let windowPxH = layout.windowPixelSize.height

        for vp in layout.viewports {
            let r = vp.rectPxTopLeft
            let metalY = Double(windowPxH - (r.origin.y + r.size.height))
            enc.setViewport(MTLViewport(
                originX: Double(r.origin.x),
                originY: metalY,
                width: Double(r.size.width),
                height: Double(r.size.height),
                znear: 0,
                zfar: 1
            ))

            // draw content for vp.id ...
        }

        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}
