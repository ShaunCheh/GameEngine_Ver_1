//
//  ContentView.swift
//  GameEngine_Ver_1
//
//  macOS：
//  - 纯 AppKit 内容控制器（不依赖 SwiftUI）
//  - 提供 preferredContentSize，避免窗口内容区尺寸塌缩
//
//  Created by Shaun on 2026/1/7.
//

#if os(macOS)
import AppKit
import MetalKit

/// macOS 侧的“游戏视图”：
/// - 作为 firstResponder 接收键盘事件
/// - 通过 tracking area + window.acceptsMouseMovedEvents 接收鼠标移动
/// - 将 NSEvent 转成引擎统一的 InputIngress 事件，喂给 InputIngressPort
final class macOSMTKContentView: MTKView {
    weak var ingress: InputIngressPort?
    private var tracking: NSTrackingArea?
    private var modifierKeyDown: Set<UInt16> = []

#if DEBUG
    // Throttle debug logging to avoid console spam.
    private var debugScrollLogRemaining: Int = 25
#endif

    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device)
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
        window?.makeFirstResponder(self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()

        if let tracking {
            removeTrackingArea(tracking)
        }

        let t = NSTrackingArea(
            rect: .zero,
            options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(t)
        tracking = t
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        // 可选：忽略按住产生的重复 keyDown
        // if event.isARepeat { return }
        ingress?.onKey(Int(event.keyCode), isDown: true)
    }

    override func keyUp(with event: NSEvent) {
        ingress?.onKey(Int(event.keyCode), isDown: false)
    }

    /// 修饰键（shift/ctrl/opt/cmd/caps/fn）通常走这里，不走 keyDown/keyUp。
    override func flagsChanged(with event: NSEvent) {
        let code = event.keyCode
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isDown = isModifierDown(keyCode: code, flags: flags)

        if isDown {
            if modifierKeyDown.insert(code).inserted {
                ingress?.onKey(Int(code), isDown: true)
            }
        } else {
            if modifierKeyDown.remove(code) != nil {
                ingress?.onKey(Int(code), isDown: false)
            }
        }
    }

    private func isModifierDown(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        switch keyCode {
        case 56, 60: // L/R Shift
            return flags.contains(.shift)
        case 59, 62: // L/R Control
            return flags.contains(.control)
        case 58, 61: // L/R Option
            return flags.contains(.option)
        case 55, 54: // L/R Command
            return flags.contains(.command)
        case 57: // Caps Lock
            return flags.contains(.capsLock)
        case 63: // Fn
            return flags.contains(.function)
        default:
            return false
        }
    }

    // MARK: - Mouse / Pointer

    override func mouseMoved(with event: NSEvent) { ingestPointer(event) }
    override func mouseDragged(with event: NSEvent) { ingestPointer(event) }
    override func rightMouseDragged(with event: NSEvent) { ingestPointer(event) }
    override func otherMouseDragged(with event: NSEvent) { ingestPointer(event) }

    override func mouseDown(with event: NSEvent) { ingress?.onMouseButton(.left, isDown: true) }
    override func mouseUp(with event: NSEvent) { ingress?.onMouseButton(.left, isDown: false) }
    override func rightMouseDown(with event: NSEvent) { ingress?.onMouseButton(.right, isDown: true) }
    override func rightMouseUp(with event: NSEvent) { ingress?.onMouseButton(.right, isDown: false) }

    private func ingestPointer(_ event: NSEvent) {
        // 1) 相对位移（用于 FPS Look 等）
        ingress?.onPointerDeltaLogical(.init(x: event.deltaX,
                                            y: -event.deltaY)) // y 统一成“向下为正”，更贴近 iOS 坐标系

        // 2) 绝对位置（用于 grab-pan / picking 等需要屏幕点的功能）
        if let window, let contentView = window.contentView {
            let pInContent = contentView.convert(event.locationInWindow, from: nil)
            let pInSelf = convert(pInContent, from: contentView)
            // Convert to top-left origin, y down.
            let yDown = bounds.size.height - pInSelf.y
            ingress?.onPointerPositionLogical(.init(x: pInSelf.x, y: yDown))
        }
    }

    override func scrollWheel(with event: NSEvent) {
        // Update pointer position for scroll-driven interactions (e.g. two-finger pan around cursor).
        if let window, let contentView = window.contentView {
            let pInContent = contentView.convert(event.locationInWindow, from: nil)
            let pInSelf = convert(pInContent, from: contentView)
            let yDown = bounds.size.height - pInSelf.y
            ingress?.onPointerPositionLogical(.init(x: pInSelf.x, y: yDown))

#if DEBUG
            if debugScrollLogRemaining > 0 {
                debugScrollLogRemaining -= 1
                print("[PanDbg][macOS scrollWheel] rawDelta=(\(event.scrollingDeltaX), \(event.scrollingDeltaY))"
                      + " precise=\(event.hasPreciseScrollingDeltas)"
                      + " invertedFromDevice=\(event.isDirectionInvertedFromDevice)"
                      + " posSelfPoints=(\(pInSelf.x), \(pInSelf.y)) posTopLeftPoints=(\(pInSelf.x), \(yDown))")
            }
#endif
        }
        // Invert macOS scroll deltas for direct-manipulation grab-pan feel.
        // Note: horizontal/vertical can feel different on trackpad; tune signs here.
        ingress?.onScrollLogical(.init(x: event.scrollingDeltaX, y: -event.scrollingDeltaY))
    }

    // MARK: - Trackpad gestures

    /// Two-finger pinch / magnify gesture on trackpad.
    /// Note: `event.magnification` is a delta (dimensionless).
    override func magnify(with event: NSEvent) {
        ingress?.onMagnifyDeltaLogical(CGFloat(event.magnification))
    }

    /// Two-finger rotate gesture on trackpad.
    /// Note: `event.rotation` is reported in degrees; convert to radians.
    override func rotate(with event: NSEvent) {
        // NSEvent rotation direction is opposite of our desired "direct manipulation" feel.
        // Flip it here (macOS-only) so it matches iOS perception.
        let rad = -CGFloat(event.rotation) * (.pi / 180.0)
        ingress?.onRotateDeltaRadiansLogical(rad)
    }
}

final class MainViewController: NSViewController {
    private let mtkView: macOSMTKContentView = {
        let v = macOSMTKContentView(
            frame: NSRect(x: 0, y: 0, width: 960, height: 540),
            device: MTLCreateSystemDefaultDevice()
        )
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        // Purpose: 让“无内容绘制时”也有可见输出（Renderer 目前只有清屏 + present，没有 draw call）。
        // Note: MTKView 默认 clearColor 为黑色，因此会表现为“黑屏”。
        v.clearColor = .init(red: 0.95, green: 0.96, blue: 0.98, alpha: 1.0)
        v.isPaused = false
        v.enableSetNeedsDisplay = false
        return v
    }()

    private var runtime: EngineRuntime!
    private var coordinator: AppCoordinator!
    private var loop: EngineLoop!

    private var feedBackend: MacPresentationFeedBackend!
    private var controlBackend: MacPresentationControlBackend!

    private var focusObservers: [NSObjectProtocol] = []

    override func loadView() {
        view = mtkView
        preferredContentSize = NSSize(width: 960, height: 540)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        runtime = EngineRuntime(
            mtkView: mtkView,
            viewportPolicy: .singleFullScreen(.fitNoCrop),
            game: Nier2BGameInstance(),
            makePresentationFeed: { [weak self] store, events in
                let feed = MacPresentationFeedBackend(store: store, events: events)
                self?.feedBackend = feed
                return feed
            },
            makePresentationControl: { [weak self] _events in
                let ctrl = MacPresentationControlBackend()
                self?.controlBackend = ctrl
                return ctrl
            }
        )

        mtkView.ingress = runtime.inputIngress

        coordinator = AppCoordinator(gameRuntime: runtime)
        loop = EngineLoop(driver: coordinator)
        mtkView.delegate = loop
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        installFocusObserversIfNeeded()

        if let window = view.window {
            feedBackend.bind(view: view, window: window)
            controlBackend.bind(window: window, view: view)
            coordinator.refreshPresentationSample()
        }

        view.window?.makeFirstResponder(view)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        coordinator.refreshPresentationSample()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        uninstallFocusObservers()
    }

    deinit {
        uninstallFocusObservers()
    }

    private func installFocusObserversIfNeeded() {
        guard focusObservers.isEmpty else { return }
        guard let window = view.window else { return }

        focusObservers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.coordinator.onFocusLost()
        })
    }

    private func uninstallFocusObservers() {
        for o in focusObservers {
            NotificationCenter.default.removeObserver(o)
        }
        focusObservers.removeAll()
    }
}
#endif


