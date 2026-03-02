import Foundation
import MetalKit

final class RenderSurface {
    init(mtkView: MTKView, events: EventBus) {
        events.subscribe(PresentationSystem.PresentationChanged.self) { [weak mtkView] e in
            guard let mtkView else { return }
            let newSize = e.new.windowPixelSize
            guard newSize.width > 1, newSize.height > 1 else { return }
            if mtkView.drawableSize != newSize {
                mtkView.drawableSize = newSize
            }
        }
    }
}
