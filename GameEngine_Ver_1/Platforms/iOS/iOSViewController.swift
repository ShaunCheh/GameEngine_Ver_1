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
    private let input = InputFrameSampler()
    private lazy var engine = Engine(input: input)
    private var loop: EngineLoop!

    override func loadView() {
        let mtkView = iOSMTKContentView(frame: .zero, device: MTLCreateSystemDefaultDevice(), sink: input)
        mtkView.isUserInteractionEnabled = true
        view = mtkView
//        view = TouchTestView(frame: .zero)
        print("iOSViewController loadView")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()

        // guard let mtkView = view as? MTKView else { return }

        // loop = EngineLoop(engine: engine)
        // mtkView.delegate = loop
        // mtkView.enableSetNeedsDisplay = false
        // mtkView.isPaused = false
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
    }
}
#endif


