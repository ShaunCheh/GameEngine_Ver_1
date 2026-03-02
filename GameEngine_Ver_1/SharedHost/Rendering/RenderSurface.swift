import Foundation
import MetalKit

final class RenderSurface {
    init(mtkView: MTKView, events: EventBus) {
        events.subscribe(PresentationSystem.PresentationChanged.self) { [weak mtkView] e in
            guard let mtkView else { return }
            // When `autoResizeDrawable` is enabled (default), MTKView manages drawableSize based on its bounds.
            // In split layouts, forcing drawableSize manually can race with MTKView's internal MSAA targets and
            // trigger validation errors (resolveTexture size mismatch).
            guard mtkView.autoResizeDrawable == false else { return }
            let newSize = e.new.windowPixelSize
            guard newSize.width > 1, newSize.height > 1 else { return }
            if mtkView.drawableSize != newSize {
                mtkView.drawableSize = newSize
            }
        }
    }
}
