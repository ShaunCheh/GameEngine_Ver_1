20260212_115333_ios_touch_log_and_clearColor

## 目的

- **恢复 iOS 触摸日志可见性**：重构后输入链路改为 `iOSMTKContentView -> InputIngress -> InputSystem`，不再走旧的 `InputFrameSampler` 打印路径，因此“点屏幕不再有日志”。本次在新链路上补齐 DEBUG 日志，用于验证事件链路是否通畅。
- **避免“黑屏误判”**：当前 `Renderer` 尚未绘制任何几何内容，仅清屏 + present。`MTKView.clearColor` 默认黑色会让画面看起来像黑屏。本次显式设置浅色 `clearColor`，让渲染循环是否在跑更容易观察。

## 时间戳来源（系统 date）

```bash
# File: (timestamp)
# Command: date +%Y%m%d_%H%M%S
20260212_115333
```

## 基于 git diff 的变更范围

```bash
# File: (git diff --stat)
# Command: git diff --stat
# GameEngine_Ver_1/Input/InputSystem.swift                 | 13 ++++++++++---
# GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift      | 16 +++++++++++++++-
# GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift   |  4 ++++
# GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift|  3 +++
# 4 files changed, 32 insertions(+), 4 deletions(-)
```

## 修改点（Before vs After）

### 1) iOS 平台触摸入口：`iOSMTKContentView.forward(_:phase:)` 增加触摸日志

#### Before（无日志；ingress 为 nil 时静默丢弃）

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift
// Type: iOSMTKContentView
// Function: forward(_:phase:)
// Purpose: 仅转发触摸到 InputIngressPort；无任何打印，难以判断回调是否触发/ingress 是否绑定
private func forward(_ touches: Set<UITouch>, phase: InputSystem.TouchPhase) {
    guard let ingress else { return }
    for t in touches {
        let id = ObjectIdentifier(t).hashValue
        let p = t.location(in: self)
        ingress.onTouch(id: id, locationLogical: p, phase: phase)
    }
}
```

#### After（DEBUG：打印非 moved 的触摸；ingress nil 也打印一条）

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift
// Type: iOSMTKContentView
// Function: forward(_:phase:)
// Purpose: DEBUG 下打印触摸回调是否触发；避免 moved 刷屏；同时帮助排查 ingress 未绑定导致事件丢失
private func forward(_ touches: Set<UITouch>, phase: InputSystem.TouchPhase) {
    guard let ingress else {
    #if DEBUG
        print("[iOSMTKContentView] ingress is nil, phase=\(phase), touches=\(touches.count)")
    #endif
        return
    }
    for t in touches {
        let id = ObjectIdentifier(t).hashValue
        let p = t.location(in: self)

    #if DEBUG
        // Note: moved 事件非常频繁，这里默认只打印 began/ended/cancelled，避免刷屏
        if phase != .moved {
            print("[iOSMTKContentView] touch phase=\(phase) id=\(id) logical=(\(p.x), \(p.y)) ts=\(t.timestamp)")
        }
    #endif

        ingress.onTouch(id: id, locationLogical: p, phase: phase)
    }
}
```

### 2) 引擎输入入口：`InputIngress.onTouch(...)` 增加缩放/px 日志

#### Before（无日志；px 计算内联）

```swift
// File: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputIngress
// Function: onTouch(id:locationLogical:phase:)
// Purpose: logical 触摸位置乘以 display.scale 得到 px 并写入 store；无日志
func onTouch(id: Int, locationLogical: CGPoint, phase: InputSystem.TouchPhase) {
    let s = scaleProvider()
    store.recordTouch(.init(id: id,
                            positionPx: .init(x: locationLogical.x * s, y: locationLogical.y * s),
                            phase: phase))
    events.publish(InputSystem.InputDirty())
}
```

#### After（DEBUG：打印 logical/scale/px；先算 px 便于复用）

```swift
// File: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputIngress
// Function: onTouch(id:locationLogical:phase:)
// Purpose: DEBUG 下确认触摸事件已进入引擎输入系统，并校验 scale->px 逻辑
func onTouch(id: Int, locationLogical: CGPoint, phase: InputSystem.TouchPhase) {
    let s = scaleProvider()
    let px = CGPoint(x: locationLogical.x * s, y: locationLogical.y * s)

#if DEBUG
    if phase != .moved {
        print("[InputIngress] touch phase=\(phase) id=\(id) logical=\(locationLogical) scale=\(s) px=\(px)")
    }
#endif

    store.recordTouch(.init(id: id, positionPx: px, phase: phase))
    events.publish(InputSystem.InputDirty())
}
```

### 3) iOS 可见性：`iOSViewController` 设置 `MTKView.clearColor/backgroundColor`

#### Before（clearColor 默认黑；Renderer 尚无 draw call 时表现为黑屏）

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Type: iOSViewController
// Function: mtkView init closure
// Purpose: 创建 MTKView 并启动渲染循环；未显式设置 clearColor
private let mtkView: iOSMTKContentView = {
    let v = iOSMTKContentView(frame: .zero, device: MTLCreateSystemDefaultDevice())
    v.isUserInteractionEnabled = true
    v.isPaused = false
    v.enableSetNeedsDisplay = false
    return v
}()
```

#### After（设置浅色 clearColor，避免“黑屏误判”）

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Type: iOSViewController
// Function: mtkView init closure
// Purpose: Renderer 目前只有清屏 + present，未绘制几何内容；设置浅色 clearColor 便于验证渲染循环在跑
private let mtkView: iOSMTKContentView = {
    let v = iOSMTKContentView(frame: .zero, device: MTLCreateSystemDefaultDevice())
    v.isUserInteractionEnabled = true
    v.clearColor = .init(red: 0.95, green: 0.96, blue: 0.98, alpha: 1.0)
    v.backgroundColor = .white
    v.isPaused = false
    v.enableSetNeedsDisplay = false
    return v
}()
```

### 4) macOS 可见性（同步）：`MainViewController` 设置 `MTKView.clearColor`

#### Before

```swift
// File: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Type: MainViewController
// Function: mtkView init closure
// Purpose: 创建 macOS MTKView；未显式设置 clearColor
private let mtkView: macOSMTKContentView = {
    let v = macOSMTKContentView(frame: .init(x: 0, y: 0, width: 960, height: 540),
                                device: MTLCreateSystemDefaultDevice())
    v.wantsLayer = true
    v.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    v.isPaused = false
    v.enableSetNeedsDisplay = false
    return v
}()
```

#### After

```swift
// File: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Type: MainViewController
// Function: mtkView init closure
// Purpose: 与 iOS 同步：Renderer 尚无 draw call 时，用浅色 clearColor 便于判断渲染是否在跑
private let mtkView: macOSMTKContentView = {
    let v = macOSMTKContentView(frame: .init(x: 0, y: 0, width: 960, height: 540),
                                device: MTLCreateSystemDefaultDevice())
    v.wantsLayer = true
    v.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    v.clearColor = .init(red: 0.95, green: 0.96, blue: 0.98, alpha: 1.0)
    v.isPaused = false
    v.enableSetNeedsDisplay = false
    return v
}()
```

