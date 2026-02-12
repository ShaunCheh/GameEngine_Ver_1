import Foundation
import MetalKit

final class RenderSurface {
    init(mtkView: MTKView, events: EventBus) {
        events.subscribe(PresentationSystem.PresentationChanged.self) { [weak mtkView] e in
            mtkView?.drawableSize = e.new.windowPixelSize
        }
    }
}
