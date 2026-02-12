20260212_111816_refactor_modules_implementation

## 参考与目标

- 参考代码：`RefCodes/20270212_103637_engine.swift`
- 目标：按参考的模块划分重构当前工程（实现可调整但边界一致），落地以下层次：
  - Eventing（事件总线 + Dirty 去重）
  - Presentation（事实 SSOT + store + events + split ports）
  - Viewport（派生事实：policy -> layout）
  - Input（InputSystem + InputIngress，事件驱动）
  - Rendering（RenderSurface + Renderer）
  - Runtime（composition root + tick + MTKViewDelegate loop）
  - Platforms（iOS/macOS 壳层 + 平台后端）

## 时间戳来源（系统 date）

```bash
# File: (timestamp)
# Command: date +%Y%m%d_%H%M%S
20260212_111816
```

## 基于 git 状态的变更范围

```bash
# File: (git status)
# Command: git status -sb
# ## main
#  M .cursor/plans/模块化重构_453bb352.plan.md
#  M GameEngine_Ver_1/Engine/Engine.swift
#  M GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift
#  M GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
#  M GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
#  M GameEngine_Ver_1/Presentation/PresentationCore.swift
# ?? GameEngine_Ver_1/Eventing/
# ?? GameEngine_Ver_1/Input/InputSystem.swift
# ?? GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift
# ?? GameEngine_Ver_1/Platforms/macOS/MacPresentationBackends.swift
# ?? GameEngine_Ver_1/Rendering/
# ?? GameEngine_Ver_1/Runtime/
# ?? GameEngine_Ver_1/Viewport/
```

```bash
# File: (git diff --stat)
# Command: git diff --stat
# .../模块化重构_453bb352.plan.md" |   8 +-
# GameEngine_Ver_1/Engine/Engine.swift               |   2 +-
# .../Platforms/iOS/iOSContentView.swift             |  26 +--
# .../Platforms/iOS/iOSViewController.swift          |  60 +++++-
# .../Platforms/macOS/macOSViewController.swift      | 125 ++++++------
# .../Presentation/PresentationCore.swift            | 210 +++++++++++----------
# 6 files changed, 247 insertions(+), 184 deletions(-)
```

## 新增/重构后的模块落点（After）

- Eventing：`GameEngine_Ver_1/Eventing/EventBus.swift`
- Presentation（跨平台核心）：`GameEngine_Ver_1/Presentation/PresentationCore.swift`
- Presentation（iOS 平台后端）：`GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift`
- Presentation（macOS 平台后端）：`GameEngine_Ver_1/Platforms/macOS/MacPresentationBackends.swift`
- Viewport：`GameEngine_Ver_1/Viewport/ViewportSystem.swift`
- Input（参考风格）：`GameEngine_Ver_1/Input/InputSystem.swift`
- Rendering：`GameEngine_Ver_1/Rendering/RenderSurface.swift`、`GameEngine_Ver_1/Rendering/Renderer.swift`
- Runtime：`GameEngine_Ver_1/Runtime/EngineRuntime.swift`、`GameEngine_Ver_1/Runtime/EngineLoop.swift`
- Platforms（壳层已切换 Runtime）：
  - iOS：`GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift`、`GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift`
  - macOS：`GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift`

## 关键变更（Before vs After）

### 1) Eventing（EventBus + Dirty 去重 + drain）

#### Before

```swift
// File: GameEngine_Ver_1/Eventing/EventBus.swift
// Type: (N/A)
// Function: (N/A)
// Before: 文件不存在；工程内没有统一 EventBus / drain / Dirty 去重机制
```

#### After

```swift
// File: GameEngine_Ver_1/Eventing/EventBus.swift
// Type: EventBus
// Function: publish(_:), subscribe(_:_:), drain()
// Purpose: 事件队列 + 发布订阅 + drain；对 DeduplicatedEvent 按“事件类型”做同帧去重
import Foundation

protocol Event {}

/// Marker protocol for events that should be deduplicated within a single `drain()` window.
/// If multiple events of the same concrete type are published before draining, only the first is queued.
protocol DeduplicatedEvent: Event {}

final class EventBus {
    private var queue: [Event] = []
    private var handlers: [ObjectIdentifier: [(Event) -> Void]] = [:]
    private var dedup: Set<ObjectIdentifier> = []

    func publish(_ e: Event) {
        if e is DeduplicatedEvent {
            let k = ObjectIdentifier(type(of: e))
            if dedup.contains(k) { return }
            dedup.insert(k)
        }
        queue.append(e)
    }

    func subscribe<E: Event>(_ type: E.Type, _ handler: @escaping (E) -> Void) {
        handlers[ObjectIdentifier(type), default: []].append { evt in
            if let e = evt as? E { handler(e) }
        }
    }

    func drain() {
        guard !queue.isEmpty else { return }
        let pending = queue
        queue.removeAll(keepingCapacity: true)
        dedup.removeAll(keepingCapacity: true)

        for evt in pending {
            handlers[ObjectIdentifier(type(of: evt))]?.forEach { $0(evt) }
        }
    }
}
```

### 2) Presentation（Facts SSOT + Store + Events + Split Ports）

#### Before（跨平台核心与 iOS UIKit 后端混在一起）

```swift
// File: GameEngine_Ver_1/Presentation/PresentationCore.swift
// Type: PresentationSystem
// Function: update(_:)
// Purpose: 直接持有 DisplayState 并 update；同文件内包含 iOS-only 的 UIKit backend（会污染 macOS 编译）
import Foundation
import UIKit

struct EdgeInsets2D: Equatable {
    var top: CGFloat=0,
        left: CGFloat=0,
        bottom: CGFloat=0,
        right: CGFloat=0
}

enum Orientation2D: Equatable {
    case unkown, portrait, landscape
}

struct DisplayState: Equatable {
    var windowLogicalSize: CGSize
    var scale: CGFloat
    var safeAreaInsets: EdgeInsets2D
    var orientation: Orientation2D
}

final class PresentationSystem {
    private(set) var state: DisplayState
    init(state: DisplayState) { self.state = state }

    func update(_ newState: DisplayState) {
        guard newState != state else { return }
        let old = state
        state = newState
        print("new state\\(state)")
    }
}

// MARK: Protocol（iOS-only）
enum RequestResult { case ok, unsupported, failed(String) }
enum OrientationLock { case unlock, portraitOnly, landscapeOnly }
protocol OrientationHost: AnyObject { func requestSupportOrientationsUpdate() }
protocol iOSPresentationBackend: AnyObject {
    func bind(view: UIView, orientationHost: OrientationHost?)
    func unbind()
    func onViewDidLayout()
    func requestOrientationLock(_ lock: OrientationLock) -> RequestResult
}
```

#### After（纯跨平台核心 + store + events + split ports + command queue）

```swift
// File: GameEngine_Ver_1/Presentation/PresentationCore.swift
// Type: PresentationSystem
// Function: flushControlCommands()
// Purpose: 平台写入 LatestDisplayStateStore 并 publish PresentationDirty；engine drain 时对比并发布 PresentationChanged；
//          engine 下发请求通过 PresentationControlPort，并使用命令队列避免重入（re-entrancy）
import Foundation
import CoreGraphics

final class PresentationSystem {
    // MARK: Facts

    enum Orientation2D: Equatable { case unknown, portrait, landscape }

    struct EdgeInsets2D: Equatable {
        var top: CGFloat = 0
        var left: CGFloat = 0
        var bottom: CGFloat = 0
        var right: CGFloat = 0
    }

    struct DisplayState: Equatable {
        var windowLogicalSize: CGSize
        var scale: CGFloat
        var safeAreaInsets: EdgeInsets2D
        var orientation: Orientation2D

        var windowPixelSize: CGSize {
            .init(width: windowLogicalSize.width * scale,
                  height: windowLogicalSize.height * scale)
        }
    }

    // MARK: Store (platform writes, engine reads)

    final class LatestDisplayStateStore {
        private var latest: DisplayState
        init(initial: DisplayState) { self.latest = initial }
        func write(_ s: DisplayState) { latest = s }
        func read() -> DisplayState { latest }
    }

    // MARK: Events

    struct PresentationDirty: DeduplicatedEvent {}
    struct PresentationChanged: Event { let old: DisplayState; let new: DisplayState }

    // MARK: Split Ports

    protocol PresentationFeedPort: AnyObject {
        func refreshSample()
        func unbind()
    }

    enum OrientationLock: Equatable { case unlock, portraitOnly, landscapeOnly }
    enum RequestResult: Equatable { case ok, unsupported, failed(String) }

    protocol PresentationControlPort: AnyObject {
        func requestOrientationLock(_ lock: OrientationLock) -> RequestResult
        func requestWindowLogicalSize(_ size: CGSize) -> RequestResult
    }

    // MARK: Control commands (queued to avoid re-entrancy)

    enum ControlCommand: Equatable {
        case setOrientationLock(OrientationLock)
        case setWindowLogicalSize(CGSize)
    }

    // MARK: State + deps

    private(set) var state: DisplayState
    private let store: LatestDisplayStateStore
    private let events: EventBus

    private weak var controlPort: PresentationControlPort?
    private var pendingCommands: [ControlCommand] = []
    private var lastEnqueued: ControlCommand? = nil

    init(initial: DisplayState, store: LatestDisplayStateStore, events: EventBus) {
        self.state = initial
        self.store = store
        self.events = events

        events.subscribe(PresentationDirty.self) { [weak self] _ in
            self?.applyLatestIfChanged()
        }
    }

    func bindControlPort(_ port: PresentationControlPort?) {
        self.controlPort = port
    }

    private func applyLatestIfChanged() {
        let candidate = store.read()
        guard candidate != state else { return }
        let old = state
        state = candidate
        events.publish(PresentationChanged(old: old, new: candidate))
    }

    func enqueueOrientationLock(_ lock: OrientationLock) { enqueue(.setOrientationLock(lock)) }
    func enqueueWindowLogicalSize(_ size: CGSize) { enqueue(.setWindowLogicalSize(size)) }

    private func enqueue(_ cmd: ControlCommand) {
        if lastEnqueued == cmd { return }
        lastEnqueued = cmd
        pendingCommands.append(cmd)
    }

    func flushControlCommands() {
        guard let controlPort else {
            pendingCommands.removeAll(keepingCapacity: true)
            lastEnqueued = nil
            return
        }
        guard !pendingCommands.isEmpty else { return }

        let cmds = pendingCommands
        pendingCommands.removeAll(keepingCapacity: true)
        lastEnqueued = nil

        for c in cmds {
            switch c {
            case .setOrientationLock(let lock):
                _ = controlPort.requestOrientationLock(lock)
            case .setWindowLogicalSize(let size):
                _ = controlPort.requestWindowLogicalSize(size)
            }
        }
    }
}
```

### 3) Presentation 平台后端（Feed/Control 分离）

#### Before（仅 iOS backend，且与核心耦合）

```swift
// File: GameEngine_Ver_1/Presentation/PresentationCore.swift
// Type: DefaultiOSPresentationBackend
// Function: resampleAndUpdate()
// Purpose: 直接从 UIView 采样并调用 presentationSystem.update(...)
final class DefaultiOSPresentationBackend: iOSPresentationBackend {
    private weak var view: UIView?
    private weak var orientationHost: OrientationHost?
    private let presentationSystem: PresentationSystem

    init(presentationSystem: PresentationSystem) {
        self.presentationSystem = presentationSystem
    }

    func bind(view: UIView, orientationHost: OrientationHost?) {
        self.view = view
        self.orientationHost = orientationHost
        resampleAndUpdate()
    }

    func onViewDidLayout() {
        resampleAndUpdate()
    }

    private func resampleAndUpdate() {
        guard let view else { return }
        let logical = view.bounds.size
        let scale = view.window?.screen.scale ?? UIScreen.main.scale
        let safe = view.safeAreaInsets

        let o: Orientation2D = {
            let ws = view.window?.windowScene
            switch ws?.interfaceOrientation {
            case .some(.portrait), .some(.portraitUpsideDown):  return .portrait
            case .some(.landscapeLeft), .some(.landscapeRight): return .landscape
            default: return .unkown
            }
        }()

        let state = DisplayState(
            windowLogicalSize: logical,
            scale: scale,
            safeAreaInsets: .init(top: safe.top, left: safe.left, bottom: safe.bottom, right: safe.right),
            orientation: o
        )

        presentationSystem.update(state)
    }
}
```

#### After（iOS：feed 写 store + publish dirty；control 接收请求）

```swift
// File: GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift
// Type: IOSPresentationFeedBackend
// Function: refreshSample()
// Purpose: 采样 UIView/scene -> 写入 LatestDisplayStateStore，并 publish PresentationDirty（DeduplicatedEvent）
#if canImport(UIKit) && !os(watchOS)
import UIKit

final class IOSPresentationFeedBackend: PresentationSystem.PresentationFeedPort {
    private let store: PresentationSystem.LatestDisplayStateStore
    private let events: EventBus

    private weak var view: UIView?
    private weak var scene: UIWindowScene?

    init(store: PresentationSystem.LatestDisplayStateStore, events: EventBus) {
        self.store = store
        self.events = events
    }

    func bind(view: UIView, scene: UIWindowScene?) {
        self.view = view
        self.scene = scene
        refreshSample()
    }

    func refreshSample() {
        guard let view else { return }

        let logical = view.bounds.size
        let scale = view.window?.screen.scale ?? UIScreen.main.scale
        let safe = view.safeAreaInsets

        let orientation: PresentationSystem.Orientation2D = {
#if os(iOS)
            let ws = view.window?.windowScene ?? scene
            switch ws?.interfaceOrientation {
            case .some(.portrait), .some(.portraitUpsideDown):
                return .portrait
            case .some(.landscapeLeft), .some(.landscapeRight):
                return .landscape
            default:
                return .unknown
            }
#else
            return .unknown
#endif
        }()

        store.write(.init(
            windowLogicalSize: logical,
            scale: scale,
            safeAreaInsets: .init(top: safe.top, left: safe.left, bottom: safe.bottom, right: safe.right),
            orientation: orientation
        ))
        events.publish(PresentationSystem.PresentationDirty())
    }

    func unbind() {
        view = nil
        scene = nil
    }
}

final class IOSPresentationControlBackend: PresentationSystem.PresentationControlPort {
    private weak var scene: UIWindowScene?

    func bind(scene: UIWindowScene?) { self.scene = scene }

    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock) -> PresentationSystem.RequestResult {
#if os(iOS)
        guard let scene else { return .failed("No UIWindowScene bound") }

        if #available(iOS 16.0, *) {
            let mask: UIInterfaceOrientationMask = {
                switch lock {
                case .unlock:
                    return .all
                case .portraitOnly:
                    return .portrait
                case .landscapeOnly:
                    return .landscape
                }
            }()

            let prefs = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: mask)
            scene.requestGeometryUpdate(prefs) { error in
                print("requestGeometryUpdate failed: \(error)")
            }
            return .ok
        } else {
            return .unsupported
        }
#else
        return .unsupported
#endif
    }

    func requestWindowLogicalSize(_ size: CGSize) -> PresentationSystem.RequestResult {
        .unsupported
    }
}
#endif
```

#### After（macOS：window resize 采样 + setContentSize 控制窗口）

```swift
// File: GameEngine_Ver_1/Platforms/macOS/MacPresentationBackends.swift
// Type: MacPresentationFeedBackend
// Function: windowDidResize(_:) / refreshSample()
// Purpose: 监听窗口 resize；采样 NSView/NSWindow -> 写入 store 并 publish PresentationDirty
#if os(macOS)
import AppKit

final class MacPresentationFeedBackend: NSObject, PresentationSystem.PresentationFeedPort, NSWindowDelegate {
    private let store: PresentationSystem.LatestDisplayStateStore
    private let events: EventBus

    private weak var view: NSView?
    private weak var window: NSWindow?

    init(store: PresentationSystem.LatestDisplayStateStore, events: EventBus) {
        self.store = store
        self.events = events
        super.init()
    }

    func bind(view: NSView, window: NSWindow) {
        self.view = view
        self.window = window
        window.delegate = self
        refreshSample()
    }

    func refreshSample() {
        guard let view, let window else { return }

        let logical = view.bounds.size
        let scale = CGFloat(window.backingScaleFactor)
        let orientation: PresentationSystem.Orientation2D = (logical.width >= logical.height) ? .landscape : .portrait

        store.write(.init(
            windowLogicalSize: logical,
            scale: scale,
            safeAreaInsets: .init(),
            orientation: orientation
        ))
        events.publish(PresentationSystem.PresentationDirty())
    }

    func unbind() {
        window?.delegate = nil
        view = nil
        window = nil
    }

    func windowDidResize(_ notification: Notification) {
        refreshSample()
    }
}

final class MacPresentationControlBackend: PresentationSystem.PresentationControlPort {
    private weak var window: NSWindow?

    func bind(window: NSWindow?) { self.window = window }

    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock) -> PresentationSystem.RequestResult {
        .unsupported
    }

    func requestWindowLogicalSize(_ size: CGSize) -> PresentationSystem.RequestResult {
        guard let window else { return .failed("No NSWindow bound") }
        window.setContentSize(size)
        return .ok
    }
}
#endif
```

### 4) Viewport（Derived Facts / Policy）

#### Before

```swift
// File: GameEngine_Ver_1/Viewport/ViewportSystem.swift
// Type: (N/A)
// Function: (N/A)
// Before: 文件不存在；没有从 DisplayState 派生 ViewportLayout 的策略层
```

#### After

```swift
// File: GameEngine_Ver_1/Viewport/ViewportSystem.swift
// Type: ViewportSystem
// Function: init(initialDisplay:policy:events:)
// Purpose: 订阅 PresentationChanged，按 policy 计算 ViewportLayout；变化时 publish ViewportLayoutChanged
import Foundation
import CoreGraphics

final class ViewportSystem {

    struct ViewportId: Hashable { let raw: String }
    enum ContentMode { case fitNoCrop, fillCrop, stretch }

    enum ViewportPolicy: Equatable {
        case singleFullScreen(ContentMode)
        case splitVertical(leftRatio: CGFloat, leftMode: ContentMode, rightMode: ContentMode)
    }

    struct Viewport: Equatable {
        let id: ViewportId
        let rectPxTopLeft: CGRect
        let contentMode: ContentMode
    }

    struct ViewportLayout: Equatable {
        let windowPixelSize: CGSize
        let viewports: [Viewport]
    }

    struct ViewportLayoutChanged: Event { let layout: ViewportLayout }

    private(set) var policy: ViewportPolicy
    private(set) var layout: ViewportLayout
    private let events: EventBus

    init(initialDisplay: PresentationSystem.DisplayState, policy: ViewportPolicy, events: EventBus) {
        self.policy = policy
        self.events = events
        self.layout = Self.compute(display: initialDisplay, policy: policy)

        events.subscribe(PresentationSystem.PresentationChanged.self) { [weak self] e in
            guard let self else { return }
            let newLayout = Self.compute(display: e.new, policy: self.policy)
            if newLayout != self.layout {
                self.layout = newLayout
                self.events.publish(ViewportLayoutChanged(layout: newLayout))
            }
        }
    }

    private static func compute(display: PresentationSystem.DisplayState, policy: ViewportPolicy) -> ViewportLayout {
        let W = display.windowPixelSize.width
        let H = display.windowPixelSize.height

        switch policy {
        case .singleFullScreen(let mode):
            return .init(
                windowPixelSize: display.windowPixelSize,
                viewports: [
                    .init(
                        id: .init(raw: "main"),
                        rectPxTopLeft: .init(x: 0, y: 0, width: W, height: H),
                        contentMode: mode
                    )
                ]
            )
        case .splitVertical(let leftRatio, let leftMode, let rightMode):
            let leftW = max(0, min(W, W * leftRatio))
            let rightW = max(0, W - leftW)
            return .init(
                windowPixelSize: display.windowPixelSize,
                viewports: [
                    .init(id: .init(raw: "left"),
                          rectPxTopLeft: .init(x: 0, y: 0, width: leftW, height: H),
                          contentMode: leftMode),
                    .init(id: .init(raw: "right"),
                          rectPxTopLeft: .init(x: leftW, y: 0, width: rightW, height: H),
                          contentMode: rightMode),
                ]
            )
        }
    }
}
```

### 5) Input（InputSystem + InputIngress，事件驱动）

#### Before（平台 -> ERawInputEvent -> PInputEventSink(InputFrameSampler)）

```swift
// File: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Type: macOSMTKContentView
// Function: keyDown(with:)
// Purpose: NSEvent -> ERawInputEvent -> sink.ingest(...)
final class macOSMTKContentView: MTKView {
    private weak var sink: PInputEventSink?
    override func keyDown(with event: NSEvent) {
        sink?.ingest(event: .keyDown(keyCode: Int(event.keyCode), device: .keyboard, timestamp: event.timestamp))
    }
}
```

#### After（平台 -> InputIngressPort -> store + publish InputDirty（去重））

```swift
// File: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputIngress
// Function: onPointerDeltaLogical(_:)
// Purpose: logical -> px（乘 display.scale）写入 store；publish InputDirty（DeduplicatedEvent）
final class InputIngress: InputIngressPort {
    func onPointerDeltaLogical(_ d: CGPoint) {
        let s = scaleProvider()
        store.recordPointerDeltaPx(.init(x: d.x * s, y: d.y * s))
        events.publish(InputSystem.InputDirty())
    }
}
```

### 6) Rendering（RenderSurface + Renderer）

#### Before

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: (N/A)
// Function: (N/A)
// Before: 文件不存在；无 command buffer / encoder / viewport 设置的渲染链路
```

#### After

```swift
// File: GameEngine_Ver_1/Rendering/RenderSurface.swift
// Type: RenderSurface
// Function: init(mtkView:events:)
// Purpose: 订阅 PresentationChanged，把 MTKView.drawableSize 绑定到 windowPixelSize
import Foundation
import MetalKit

final class RenderSurface {
    init(mtkView: MTKView, events: EventBus) {
        events.subscribe(PresentationSystem.PresentationChanged.self) { [weak mtkView] e in
            mtkView?.drawableSize = e.new.windowPixelSize
        }
    }
}
```

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Function: drawFrame()
// Purpose: 每帧创建 command buffer + render encoder；按 ViewportLayout 设置 MTLViewport；present/commit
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
```

### 7) Runtime（composition root + tick + loop）

#### Before（EngineLoop 直接驱动 Engine.tickRenderFrame）

```swift
// File: GameEngine_Ver_1/Engine/Engine.swift
// Type: EngineLoop
// Function: draw(in:)
// Purpose: MTKViewDelegate 每帧调用 engine.tickRenderFrame(now:)
final class EngineLoop: NSObject, MTKViewDelegate {
    private let engine: Engine

    init(engine: Engine) {
        self.engine = engine
        super.init()
    }

    func draw(in view: MTKView) {
        engine.tickRenderFrame(now: CACurrentMediaTime())
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
}
```

#### After（EngineRuntime 组合系统；EngineLoop 驱动 runtime.tickRenderFrame）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Type: EngineRuntime
// Function: tickRenderFrame()
// Purpose: events.drain() -> presentation.flushControlCommands() -> renderer.drawFrame()
import Foundation
import MetalKit

final class EngineRuntime {
    typealias PresentationFeedFactory = (PresentationSystem.LatestDisplayStateStore, EventBus) -> PresentationSystem.PresentationFeedPort
    typealias PresentationControlFactory = (EventBus) -> PresentationSystem.PresentationControlPort?

    let events = EventBus()

    let displayStore: PresentationSystem.LatestDisplayStateStore
    let inputStore: InputSystem.InputAccumulatorStore

    let presentation: PresentationSystem
    let viewports: ViewportSystem
    let input: InputSystem

    let presentationFeed: PresentationSystem.PresentationFeedPort
    private let presentationControl: PresentationSystem.PresentationControlPort?

    let inputIngress: InputIngress

    let renderSurface: RenderSurface
    let renderer: Renderer

    init(
        mtkView: MTKView,
        viewportPolicy: ViewportSystem.ViewportPolicy,
        makePresentationFeed: PresentationFeedFactory,
        makePresentationControl: PresentationControlFactory
    ) {
        let initial = PresentationSystem.DisplayState(
            windowLogicalSize: .zero,
            scale: 1,
            safeAreaInsets: .init(),
            orientation: .unknown
        )

        self.displayStore = PresentationSystem.LatestDisplayStateStore(initial: initial)
        self.inputStore = InputSystem.InputAccumulatorStore()

        self.presentation = PresentationSystem(initial: initial, store: displayStore, events: events)
        self.viewports = ViewportSystem(initialDisplay: initial, policy: viewportPolicy, events: events)
        self.input = InputSystem(store: inputStore, events: events)

        self.inputIngress = InputIngress(store: inputStore, events: events, scaleProvider: { [weak presentation] in
            presentation?.state.scale ?? 1
        })

        self.presentationFeed = makePresentationFeed(displayStore, events)
        self.presentationControl = makePresentationControl(events)
        self.presentation.bindControlPort(presentationControl)

        self.renderSurface = RenderSurface(mtkView: mtkView, events: events)
        self.renderer = Renderer(mtkView: mtkView, viewports: viewports)
    }

    func refreshPresentationSample() {
        presentationFeed.refreshSample()
    }

    func tickRenderFrame() {
        events.drain()
        presentation.flushControlCommands()
        renderer.drawFrame()
    }

    func onFocusLost() {
        input.resetAll()
    }
}
```

```swift
// File: GameEngine_Ver_1/Runtime/EngineLoop.swift
// Type: EngineLoop
// Function: draw(in:)
// Purpose: MTKViewDelegate 每帧调用 runtime.tickRenderFrame()
import Foundation
import MetalKit

final class EngineLoop: NSObject, MTKViewDelegate {
    private let runtime: EngineRuntime

    init(runtime: EngineRuntime) {
        self.runtime = runtime
        super.init()
    }

    func draw(in view: MTKView) {
        runtime.tickRenderFrame()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        // optional
    }
}
```

### 8) Platforms 壳层切换到 Runtime（iOS/macOS）

#### iOSViewController

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Type: iOSViewController
// Function: viewDidLoad()
// Before: InputFrameSampler + Engine + EngineLoop(engine:)
final class iOSViewController: UIViewController {
    private let input = InputFrameSampler()
    private lazy var engine = Engine(input: input)
    private var loop: EngineLoop!

    override func loadView() {
        let mtkView = iOSMTKContentView(frame: .zero, device: MTLCreateSystemDefaultDevice(), sink: input)
        mtkView.isUserInteractionEnabled = true
        view = mtkView
        print("iOSViewController loadView")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        guard let mtkView = view as? MTKView else { return }

        loop = EngineLoop(engine: engine)
        mtkView.delegate = loop
        mtkView.enableSetNeedsDisplay = false
        mtkView.isPaused = false
    }
}
```

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Type: iOSViewController
// Function: viewDidLoad()
// After: EngineRuntime + EngineLoop(runtime:)；并绑定 IOSPresentationFeed/Control + mtkView.ingress
final class iOSViewController: UIViewController {
    private let mtkView: iOSMTKContentView = {
        let v = iOSMTKContentView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        v.isUserInteractionEnabled = true
        v.isPaused = false
        v.enableSetNeedsDisplay = false
        return v
    }()

    private var runtime: EngineRuntime!
    private var loop: EngineLoop!

    private var feedBackend: IOSPresentationFeedBackend!
    private var controlBackend: IOSPresentationControlBackend!

    override func loadView() {
        view = mtkView
    }

    override func viewDidLoad() {
        super.viewDidLoad()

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
}
```

#### iOSMTKContentView

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift
// Type: iOSMTKContentView
// Function: touchesBegan(_:with:)
// Before: Touches -> iOSPlatformBackend -> ERawInputEvent -> sink
final class iOSMTKContentView: MTKView {
    private var backend: iOSPlatformBackend!
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        print("iOSContentView touchesBegan")
        backend.handleTouchesBegan(touches, with: event)
    }
}
```

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift
// Type: iOSMTKContentView
// Function: touchesBegan(_:with:)
// After: Touches -> InputIngressPort（platform 只负责转发，ingress 决定如何累积/缩放/触发 InputDirty）
final class iOSMTKContentView: MTKView {
    weak var ingress: InputIngressPort?
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: .began)
    }

    private func forward(_ touches: Set<UITouch>, phase: InputSystem.TouchPhase) {
        guard let ingress else { return }
        for t in touches {
            let id = ObjectIdentifier(t).hashValue
            let p = t.location(in: self)
            ingress.onTouch(id: id, locationLogical: p, phase: phase)
        }
    }
}
```

#### macOS MainViewController / macOSMTKContentView

```swift
// File: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Type: MainViewController
// Function: viewDidLoad()
// Before: InputFrameSampler + Engine + EngineLoop(engine:)
final class MainViewController: NSViewController {
    private let input = InputFrameSampler()
    private lazy var engine = Engine(input: input)
    private var loop: EngineLoop?
    override func viewDidLoad() {
        super.viewDidLoad()
        loop = EngineLoop(engine: engine)
    }
}
```

```swift
// File: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Type: MainViewController
// Function: viewDidLoad()
// After: EngineRuntime + EngineLoop(runtime:)；并绑定 MacPresentationFeed/Control + mtkView.ingress
final class MainViewController: NSViewController {
    private var runtime: EngineRuntime!
    private var loop: EngineLoop!
    override func viewDidLoad() {
        super.viewDidLoad()
        runtime = EngineRuntime(
            mtkView: mtkView,
            viewportPolicy: .singleFullScreen(.fitNoCrop),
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

        loop = EngineLoop(runtime: runtime)
        mtkView.delegate = loop
    }
}
```

### 9) 兼容处理：旧 EngineLoop 改名避免重名冲突

```swift
// File: GameEngine_Ver_1/Engine/Engine.swift
// Type: LegacyEngineLoop
// Purpose: 避免与 Runtime/EngineLoop.swift 中的新 EngineLoop 重名
final class LegacyEngineLoop: NSObject, MTKViewDelegate {
    private let engine: Engine

    init(engine: Engine) {
        self.engine = engine
        super.init()
    }

    func draw(in view: MTKView) {
        engine.tickRenderFrame(now: CACurrentMediaTime())
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
}
```

## 编译验证（命令行）

```bash
# File: (build macOS)
# Function: (N/A)
# Purpose: 仅用于验证编译；此处禁用 codesign 以避免本机证书缺失导致的构建失败
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" \
xcodebuild -project "GameEngine_Ver_1.xcodeproj" -scheme "GameEngine_Ver_1" \
-destination 'platform=macOS' -configuration Debug -derivedDataPath ".derivedData" \
CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

```bash
# File: (build iOS Simulator)
# Function: (N/A)
# Purpose: iOS Simulator 编译验证（同样禁用 codesign）
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" \
xcodebuild -project "GameEngine_Ver_1.xcodeproj" -scheme "GameEngine_Ver_1" \
-sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
-configuration Debug -derivedDataPath ".derivedData" \
CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

## 备注

- `.cursor/plans/模块化重构_453bb352.plan.md` 的变更：仅为 todo 状态自动更新（不影响编译/运行逻辑）。
