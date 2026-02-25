20260225_122914_ios_metal_scissor_assert_half_black_fix

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260225_122914_ios_metal_scissor_assert_half_black_fix.md
# Command: date +%Y%m%d_%H%M%S
20260225_122914
```

## 现象

在 Xcode 调试启动过程中（白屏阶段）切回其它 App，再切回本 App 后出现：

- App 维持横屏，但画面右半边（大约一半）是黑的
- 控制台触发 Metal 断言：

```text
# File: (iOS runtime log excerpt)
-[MTLDebugRenderCommandEncoder setScissorRect:]:4074: failed assertion `Set Scissor Rect Validation
(rect.y(0) + rect.height(2868))(2868) must be <= render pass height(1320)
```

同时日志中可观察到本帧（或相邻帧）出现 **drawableSize 与 windowPx 宽高互换/不同步** 的瞬态：

```text
# File: (iOS runtime log excerpt)
[Renderer] drawFrame first-success: ... drawableSize=(2868.0, 1320.0) ...
[Renderer] viewports windowPx=(1320.0, 2868.0) viewportCount=1
```

## 根因分析（为什么会半屏黑 + scissor 断言）

### 1) UI overlay 的 viewport/scissor 使用了 `ViewportLayout.windowPixelSize`

Renderer 的 UI overlay 以 `layout.windowPixelSize` 作为 \(W,H\) 来设置 viewport / scissor。

但 `layout.windowPixelSize` 来自 `PresentationSystem.DisplayState.windowPixelSize`（`view.bounds * scale` 的采样结果），在 **启动/旋转/前后台切换** 期间可能短暂为 0 或处于旧方向（宽高互换）。
此时 Metal 的 render pass 实际尺寸仍以 `MTKView.currentDrawable` / `drawable.texture` 为准，二者不一致会导致：

- scissor.height 按 windowPx 计算出 2868
- render pass height 仍是 drawable 的 1320
- `setScissorRect` 触发 Metal 校验断言并中断该帧渲染
- 同时一些 pass 会因为 viewportRect 变成 0 或不在有效范围而 skip，从而出现“半屏黑”

## 修复目标（从根因上解决，并提供渲染侧兜底）

- **根因层（采样同步）**：iOS presentation 采样优先使用 `MTKView.drawableSize` 作为像素真值，过滤无效尺寸，避免 windowPx 在过渡帧写入 0/错向
- **渲染层（鲁棒兜底）**：Renderer 的 viewport/scissor 以 render pass 的实际尺寸（`drawable.texture.width/height`）为准，并对 pass rect 做 intersection/clamp，确保不会再触发 scissor 断言
- **生命周期触发点**：在 `drawableSizeWillChange` 与 `didBecomeActive` 主动刷新 presentation sample，加快恢复同步

---

## 修改前/修改后（关键代码对照）

### A) iOS Presentation 采样：`refreshSample()` 改为优先使用 `MTKView.drawableSize`

#### 修改前

```swift
// File: GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift
// Type: IOSPresentationFeedBackend
// Function: refreshSample()
// 功能（修改前）：使用 view.bounds * scale 作为 windowPixelSize 的来源；在过渡帧可能采到 0 或旧方向尺寸。
func refreshSample() {
    guard let view else { return }

    let logical = view.bounds.size
    let scale = view.window?.screen.scale ?? UIScreen.main.scale
    let safe = view.safeAreaInsets

    // ... store.write(windowLogicalSize: logical, scale: scale, ...) ...
}
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift
// Type: IOSPresentationFeedBackend
// Function: refreshSample()
// 功能（修改后）：优先使用 MTKView.drawableSize（像素真值）推导 logical size，并过滤无效尺寸，避免过渡帧污染 display state。
func refreshSample() {
    guard let view else { return }

    let scale = max(1.0, view.window?.screen.scale ?? UIScreen.main.scale)
    let safe = view.safeAreaInsets

    let pixelSize: CGSize? = {
#if canImport(MetalKit)
        if let mtk = view as? MTKView {
            let ds = mtk.drawableSize
            if ds.width > 1, ds.height > 1 { return ds }
        }
#endif
        let b = view.bounds.size
        let px = CGSize(width: b.width * scale, height: b.height * scale)
        if px.width > 1, px.height > 1 { return px }
        return nil
    }()
    guard let pixelSize else { return }
    let logical = CGSize(width: pixelSize.width / scale, height: pixelSize.height / scale)

    // ... store.write(windowLogicalSize: logical, scale: scale, ...) ...
}
```

---

### B) RenderSurface：避免把无效 windowPixelSize 回写到 drawableSize

#### 修改前

```swift
// File: GameEngine_Ver_1/Rendering/RenderSurface.swift
// Type: RenderSurface
// Function: init(mtkView:events:)
// 功能（修改前）：无条件将 Presentation 的 windowPixelSize 写回 MTKView.drawableSize；过渡帧可能写入 0/错向尺寸。
events.subscribe(PresentationSystem.PresentationChanged.self) { [weak mtkView] e in
    mtkView?.drawableSize = e.new.windowPixelSize
}
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Rendering/RenderSurface.swift
// Type: RenderSurface
// Function: init(mtkView:events:)
// 功能（修改后）：过滤无效尺寸 + 尺寸未变时不回写，降低与系统 drawable 更新打架的概率。
events.subscribe(PresentationSystem.PresentationChanged.self) { [weak mtkView] e in
    guard let mtkView else { return }
    let newSize = e.new.windowPixelSize
    guard newSize.width > 1, newSize.height > 1 else { return }
    if mtkView.drawableSize != newSize {
        mtkView.drawableSize = newSize
    }
}
```

---

### C) Renderer：viewport/scissor 以 render pass 实际尺寸为准，并 clamp/intersection

#### 修改前（关键点）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Function: drawFrame(...)
// 功能（修改前）：windowPxH / UI overlay 的 W,H 取自 layout.windowPixelSize；在过渡帧与 drawableSize 不一致时可能导致 scissor 断言。
let layout = viewports.layout
let windowPxH = layout.windowPixelSize.height

// ...
// UI overlay
let W = layout.windowPixelSize.width
let H = layout.windowPixelSize.height
// fullScissor height = H
```

#### 修改后（关键点）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Function: drawFrame(...)
// 功能（修改后）：以 drawable.texture 尺寸作为 render pass 真值，用于 viewport/scissor 的上界，并对 pass rect 做 intersection。
let rtW: CGFloat = CGFloat(drawable.texture.width)
let rtH: CGFloat = CGFloat(drawable.texture.height)
let rtBoundsPxTopLeft = CGRect(x: 0, y: 0, width: rtW, height: rtH)

let layout = viewports.layout
let windowPxH = rtH

func drawRectPass(rectPxTopLeft r: CGRect, /* ... */) {
    let r = r.intersection(rtBoundsPxTopLeft)
    if r.size.width <= 0 || r.size.height <= 0 { return }
    // viewport Y 转换以 rtH 为准
}

// UI overlay
let W = rtW
let H = rtH
```

---

### D) 尺寸变化/回到前台时触发刷新：加快 Presentation 与 drawable 同步

#### 1) `drawableSizeWillChange` 触发刷新

```swift
// File: GameEngine_Ver_1/Runtime/EngineLoop.swift
// Type: EngineLoop
// Function: mtkView(_:drawableSizeWillChange:)
// 功能（修改后）：drawableSize 变化时立即刷新 presentation sample，减少错帧 windowPx。
func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
    runtime.refreshPresentationSample()
}
```

#### 2) didBecomeActive 触发刷新（覆盖“切回前台但不触发布局回调”的场景）

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Type: iOSViewController
// Function: onAppDidBecomeActive()
// 功能（修改后）：应用回到前台时补一次 refreshPresentationSample，避免过渡帧尺寸滞留。
@objc private func onAppDidBecomeActive() {
    runtime.refreshPresentationSample()
}
```

---

## 变更文件

- 修改：`GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift`
- 修改：`GameEngine_Ver_1/Rendering/RenderSurface.swift`
- 修改：`GameEngine_Ver_1/Rendering/Renderer.swift`
- 修改：`GameEngine_Ver_1/Runtime/EngineLoop.swift`
- 修改：`GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift`

## 验证

```bash
# File: (workspace)
# Command: swiftc -typecheck GameEngine_Ver_1/**/*.swift
# Result: success (warnings only)
```

## 手动复现/回归测试

- Xcode 调试启动 → 白屏阶段通过系统左上角返回其它 App → 再切回本 App
  - 期望：不再出现 `setScissorRect` 断言
  - 期望：不再出现半屏黑
  - 期望：`windowPx` 与 `drawableSize` 维持一致（或短暂不一致时也不会崩溃）

