20260108_152423

## 基于 git 状态的变更范围

```bash
# File: (git status)
# Command: git status -sb
# ## main
#  M GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift
#  M GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
```

```bash
# File: (git diff --stat)
# Command: git diff --stat
#  .../Platforms/iOS/iOSContentView.swift             |   7 +-
#  .../Platforms/macOS/macOSViewController.swift      | 218 +++++++++++++++++++--
#  2 files changed, 208 insertions(+), 17 deletions(-)
```

## 目的

- macOS：实现**推荐方案**——在“游戏 View”（`MTKView` 子类）上采集键盘、鼠标、滚轮事件，并转换成引擎统一输入事件 `ERawInputEvent`，喂给 `InputFrameSampler`。
- iOS：修复跨平台编译错误（macOS target 编译到了 iOS-only 源文件导致符号缺失）。

## macOS：输入采集（View 作为 NSResponder）

### 变更概览

- 文件：`GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift`
- 新增类型：`macOSMTKContentView: MTKView`
- 关键点：
  - 通过 `acceptsFirstResponder` + `window.makeFirstResponder(...)` 确保能收到键盘事件。
  - 通过 `window.acceptsMouseMovedEvents = true` + `NSTrackingArea(.mouseMoved)` 确保能收到 `mouseMoved`。
  - 将 `NSEvent` 转换为 `ERawInputEvent`：
    - `keyDown/keyUp/flagsChanged` → `.keyDown/.keyUp`
    - `mouseMoved/dragged` → `.pointerDelta` + `.pointerPosition`
    - `scrollWheel` → `.scrollDelta`

### 关键代码片段：采集与上报

```swift
// File: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Class: macOSMTKContentView
// Function: viewDidMoveToWindow / updateTrackingAreas / keyDown / keyUp / flagsChanged / ingestPointer / scrollWheel
final class macOSMTKContentView: MTKView {
    // Purpose: 输入事件出口（InputFrameSampler 实现了 PInputEventSink）
    private weak var sink: PInputEventSink?

    // Purpose: 通过 tracking area 在窗口内持续接收 mouseMoved
    private var tracking: NSTrackingArea?

    // Purpose: 将 flagsChanged（修饰键状态变化）还原为“按下/抬起”语义
    private var modifierKeyDown: Set<UInt16> = []

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        // Purpose: 允许窗口派发 mouseMoved
        window?.acceptsMouseMovedEvents = true

        // Purpose: 获取键盘焦点（否则 keyDown/keyUp 不会到达）
        window?.makeFirstResponder(self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()

        // Purpose: inVisibleRect + activeInKeyWindow：在可见区域内、窗口为 keyWindow 时持续跟踪鼠标移动
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(
            rect: .zero,
            options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(t)
        tracking = t
    }

    override func keyDown(with event: NSEvent) {
        // Purpose: macOS 键盘按下 → 引擎统一事件
        sink?.ingest(event: .keyDown(
            keyCode: Int(event.keyCode),
            device: .keyboard,
            timestamp: event.timestamp
        ))
    }

    override func keyUp(with event: NSEvent) {
        // Purpose: macOS 键盘抬起 → 引擎统一事件
        sink?.ingest(event: .keyUp(
            keyCode: Int(event.keyCode),
            device: .keyboard,
            timestamp: event.timestamp
        ))
    }

    override func flagsChanged(with event: NSEvent) {
        // Purpose: 修饰键（shift/ctrl/opt/cmd/caps/fn）通常走 flagsChanged，这里转换成 keyDown/keyUp
        // ... 具体实现见源文件 ...
    }

    private func ingestPointer(_ event: NSEvent) {
        // Purpose: 鼠标相对位移（FPS look 等）
        // Note: dy 做了符号翻转，使 y 方向统一成“向下为正”（更贴近 iOS 坐标习惯）
        sink?.ingest(event: .pointerDelta(
            dx: Double(event.deltaX),
            dy: -Double(event.deltaY),
            device: .mouse,
            timestamp: event.timestamp
        ))

        // Purpose: 鼠标绝对位置（更多用于 UI）
        // Note: 视图坐标从左下为原点翻转成左上为原点（y 向下）
        let p = convert(event.locationInWindow, from: nil)
        sink?.ingest(event: .pointerPosition(
            x: Double(p.x),
            y: Double(bounds.height - p.y),
            device: .mouse,
            timestamp: event.timestamp
        ))
    }

    override func scrollWheel(with event: NSEvent) {
        // Purpose: 滚轮 → 引擎统一滚动事件
        sink?.ingest(event: .scrollDelta(
            dx: Double(event.scrollingDeltaX),
            dy: Double(event.scrollingDeltaY),
            device: .mouse,
            timestamp: event.timestamp
        ))
    }
}
```

### 关键代码片段：驱动引擎帧循环 + 失焦清输入

```swift
// File: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Class: MainViewController
// Function: loadView / viewDidLoad / viewDidAppear / installFocusObserversIfNeeded
final class MainViewController: NSViewController {
    // Purpose: 输入汇聚器（平台事件 → InputFrameSampler → Engine 每帧 commit）
    private let input = InputFrameSampler()

    // Purpose: 引擎实例，消费 InputFrameSampler.commit() 的快照窗口语义
    private lazy var engine = Engine(input: input)

    // Purpose: MTKViewDelegate，驱动每帧 draw(in:)
    private var loop: EngineLoop?

    override func loadView() {
        // Purpose: 用 MTKView 承载渲染循环与输入采集
        let mtkView = macOSMTKContentView(
            frame: NSRect(x: 0, y: 0, width: 960, height: 540),
            device: MTLCreateSystemDefaultDevice(),
            sink: input
        )
        view = mtkView
        preferredContentSize = NSSize(width: 960, height: 540)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        // Purpose: 绑定 MTKViewDelegate（每帧 draw → Engine.tickRenderFrame）
        guard let mtkView = view as? MTKView else { return }
        loop = EngineLoop(engine: engine)
        mtkView.delegate = loop
        mtkView.enableSetNeedsDisplay = false
        mtkView.isPaused = false
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        // Purpose: 确保 firstResponder（避免键盘事件丢失）
        view.window?.makeFirstResponder(view)
    }

    private func installFocusObserversIfNeeded() {
        // Purpose: 窗口失焦时调用 engine.onFocusLost()，重置输入状态（避免 stuck keys）
        // ... 具体实现见源文件 ...
    }
}
```

## iOS：条件编译保护（修复 macOS target 编译错误）

### 变更概览

- 文件：`GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift`
- 变更：用 `#if canImport(UIKit) && !os(watchOS)` 包裹整个文件，避免 macOS target 编译到 `UIKit` / `iOSPlatformBackend` 等 iOS-only 符号。

### 关键代码片段

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift
// Function: (file scope) - 仅在可导入 UIKit 的平台编译
#if canImport(UIKit) && !os(watchOS)
import UIKit
import MetalKit

// ... iOSMTKContentView / TouchTestView ...

#endif
```

## 验证建议（手动）

- macOS target：
  - Build & Run 后点击窗口内容区，按键/按修饰键/移动鼠标/滚轮滚动。
  - 观察控制台：`InputFrameSampler` 会打印 `ingest(event:)` 收到的事件；`Engine` 会每帧 `commit()` drain 输入窗口。


