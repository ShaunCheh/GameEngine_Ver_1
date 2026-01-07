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
        // let mtkView = iOSMTKContentView(frame: .zero, device: MTLCreateSystemDefaultDevice(), sink: input)
        // mtkView.isUserInteractionEnabled = true
        // view = mtkView
        view = TouchTestView(frame: .zero)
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
        print("iOSViewController viewDidAppear")

        // if let w = self.view.window {
        //     let keyWindow = UIApplication.shared.connectedScenes
        //         .compactMap { $0 as? UIWindowScene }
        //         .flatMap { $0.windows }
        //         .first { $0.isKeyWindow }

        //     print("[iOSViewController] view.window.isKeyWindow=\(w.isKeyWindow)")
        //     print("[iOSViewController] view.window.windowScene=\(String(describing: w.windowScene))")
        //     print("[iOSViewController] UIApplication keyWindow=\(String(describing: keyWindow))")
        // } else {
        //     print("[iOSViewController] view.window is nil")
        // }
        
        let p = CGPoint(x: 20, y: 50)
        if let w = view.window {
            print("hitTest:", w.hitTest(p, with: nil) as Any)
        } else {
            print("view.window is nil")
        }
        
    }
}
#endif


