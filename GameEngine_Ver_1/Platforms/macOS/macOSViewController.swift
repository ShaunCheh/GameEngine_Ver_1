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
/// - 将 NSEvent 转成引擎统一的 ERawInputEvent，喂给 PInputEventSink
final class macOSMTKContentView: MTKView {
    private weak var sink: PInputEventSink?
    private var tracking: NSTrackingArea?
    private var modifierKeyDown: Set<UInt16> = []

    init(frame: CGRect, device: MTLDevice?, sink: PInputEventSink) {
        self.sink = sink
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
        sink?.ingest(event: .keyDown(
            keyCode: Int(event.keyCode),
            device: .keyboard,
            timestamp: event.timestamp
        ))
    }

    override func keyUp(with event: NSEvent) {
        sink?.ingest(event: .keyUp(
            keyCode: Int(event.keyCode),
            device: .keyboard,
            timestamp: event.timestamp
        ))
    }

    /// 修饰键（shift/ctrl/opt/cmd/caps/fn）通常走这里，不走 keyDown/keyUp。
    override func flagsChanged(with event: NSEvent) {
        let code = event.keyCode
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isDown = isModifierDown(keyCode: code, flags: flags)

        if isDown {
            if modifierKeyDown.insert(code).inserted {
                sink?.ingest(event: .keyDown(
                    keyCode: Int(code),
                    device: .keyboard,
                    timestamp: event.timestamp
                ))
            }
        } else {
            if modifierKeyDown.remove(code) != nil {
                sink?.ingest(event: .keyUp(
                    keyCode: Int(code),
                    device: .keyboard,
                    timestamp: event.timestamp
                ))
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

    private func ingestPointer(_ event: NSEvent) {
        // 1) 相对位移（用于 FPS Look 等）
        sink?.ingest(event: .pointerDelta(
            dx: Double(event.deltaX),
            dy: -Double(event.deltaY), // y 统一成“向下为正”，更贴近 iOS 坐标系
            device: .mouse,
            timestamp: event.timestamp
        ))

        // 2) 绝对位置（更多用于 UI）
        let p = convert(event.locationInWindow, from: nil)
        let x = Double(p.x)
        let y = Double(bounds.height - p.y) // 翻转成 y 向下
        sink?.ingest(event: .pointerPosition(
            x: x,
            y: y,
            device: .mouse,
            timestamp: event.timestamp
        ))
    }

    override func scrollWheel(with event: NSEvent) {
        sink?.ingest(event: .scrollDelta(
            dx: Double(event.scrollingDeltaX),
            dy: Double(event.scrollingDeltaY),
            device: .mouse,
            timestamp: event.timestamp
        ))
    }
}

final class MainViewController: NSViewController {
    private let input = InputFrameSampler()
    private lazy var engine = Engine(input: input)
    private var loop: EngineLoop?
    private var focusObservers: [NSObjectProtocol] = []

    override func loadView() {
        let mtkView = macOSMTKContentView(
            frame: NSRect(x: 0, y: 0, width: 960, height: 540),
            device: MTLCreateSystemDefaultDevice(),
            sink: input
        )
        mtkView.wantsLayer = true
        mtkView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        view = mtkView
        preferredContentSize = NSSize(width: 960, height: 540)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        guard let mtkView = view as? MTKView else { return }

        loop = EngineLoop(engine: engine)
        mtkView.delegate = loop
        mtkView.enableSetNeedsDisplay = false
        mtkView.isPaused = false
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        installFocusObserversIfNeeded()
        view.window?.makeFirstResponder(view)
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
            self?.engine.onFocusLost()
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


