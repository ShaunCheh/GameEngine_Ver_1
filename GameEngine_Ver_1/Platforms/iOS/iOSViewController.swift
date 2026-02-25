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
    private let mtkView: iOSMTKContentView = {
        let v = iOSMTKContentView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        v.isUserInteractionEnabled = true
        // Purpose: 让“无内容绘制时”也有可见输出（Renderer 目前只有清屏 + present，没有 draw call）。
        // Note: MTKView 默认 clearColor 为黑色，因此会表现为“黑屏”。
        v.clearColor = .init(red: 0.95, green: 0.96, blue: 0.98, alpha: 1.0)
        v.backgroundColor = .white
        v.isPaused = false
        v.enableSetNeedsDisplay = false
        return v
    }()

    private var runtime: EngineRuntime!
    private var loop: EngineLoop!

    private var feedBackend: IOSPresentationFeedBackend!
    private var controlBackend: IOSPresentationControlBackend!

#if os(iOS)
    @available(iOS 15.0, *)
    private var virtualController: IOSVirtualControllerManager?
#endif

    deinit {
#if os(iOS)
        if #available(iOS 15.0, *) {
            runtime?.onVirtualControllerVisibilityChanged = nil
            virtualController?.disconnect()
        }
#endif
        NotificationCenter.default.removeObserver(self)
    }

    override func loadView() {
        view = mtkView
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onAppDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
#if os(iOS)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onAppWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
#endif

        runtime = EngineRuntime(
            mtkView: mtkView,
            viewportPolicy: .singleFullScreen(.fitNoCrop),
            makePresentationFeed: { [weak self] store, events in
                let feed = IOSPresentationFeedBackend(store: store, events: events)
                self?.feedBackend = feed
                return feed
            },
            makePresentationControl: { [weak self] _events in
                let ctrl = IOSPresentationControlBackend()
                self?.controlBackend = ctrl
                return ctrl
            }
        )

        mtkView.ingress = runtime.inputIngress

        loop = EngineLoop(runtime: runtime)
        mtkView.delegate = loop
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
#if os(iOS)
        if #available(iOS 15.0, *) {
            runtime.onVirtualControllerVisibilityChanged = nil
            virtualController?.disconnect()
            virtualController = nil
        }
#endif
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        runtime.refreshPresentationSample()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        runtime.refreshPresentationSample()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.runtime.refreshPresentationSample()
        }
    }

    @objc private func onAppDidBecomeActive() {
        runtime.refreshPresentationSample()
    }

#if os(iOS)
    @objc private func onAppWillResignActive() {
        if #available(iOS 15.0, *) {
            virtualController?.clearAllMappedKeys()
        }
    }
#endif

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        feedBackend.bind(view: view, scene: view.window?.windowScene)
        controlBackend.bind(scene: view.window?.windowScene, rootViewController: self)

#if os(iOS)
        // Boot-time orientation lock is a PLATFORM concern:
        // - preference persisted in UserDefaults
        // - request is issued through PresentationSystem (engine->platform port)
        let lock: PresentationSystem.OrientationLock =
            IOSOrientationPolicy.forceLandscapeOnLaunch ? .landscapeOnly : .unlock
        runtime.presentation.enqueueOrientationLock(lock)
        runtime.presentation.flushControlCommands()

        if #available(iOS 15.0, *) {
            if virtualController == nil {
                virtualController = IOSVirtualControllerManager(
                    setKey: { [weak runtime] keyCode, isDown in
                        runtime?.inputStore.setKey(keyCode, isDown: isDown)
                    },
                    publishInputDirty: { [weak runtime] in
                        runtime?.events.publish(InputSystem.InputDirty())
                    }
                )
            }
            runtime.onVirtualControllerVisibilityChanged = { [weak self] visible in
                guard let self else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if visible {
                        self.virtualController?.connect()
                    } else {
                        self.virtualController?.disconnect()
                    }
                }
            }
        }
#endif

        runtime.refreshPresentationSample()
    }
}
#endif


