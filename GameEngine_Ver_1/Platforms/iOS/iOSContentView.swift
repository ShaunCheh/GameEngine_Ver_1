//
//  ContentView.swift
//  GameEngine_Ver_1
//
//  iOS / iPadOS / visionOS：
//  - 纯 UIKit 根界面控制器（不依赖 SwiftUI）
//
//  Created by Shaun on 2026/1/7.
//

#if canImport(UIKit) && !os(watchOS)
import UIKit
import MetalKit

final class iOSViewController: UIViewController {
    private let engine = Engine()
    private var loop: EngineLoop!
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        let mtkView = MTKView(frame: view.bounds, device: MTLCreateSystemDefaultDevice())
        mtkView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(mtkView)

        loop = EngineLoop(engine: engine)
        mtkView.delegate = loop
        mtkView.enableSetNeedsDisplay = false
        mtkView.isPaused = false
    }
}
#endif


