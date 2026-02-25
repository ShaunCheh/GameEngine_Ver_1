---
name: ios_metal_scissor_viewport_mismatch_fix
overview: 修复 iOS 前后台切换/强制横屏过程中，`ViewportLayout.windowPixelSize` 与 Metal render pass 实际尺寸短暂不同步导致的半屏黑与 `setScissorRect` 校验断言；从根因上让引擎窗口像素尺寸以 `MTKView.drawableSize` 为准，并在 Renderer 侧以 render pass 尺寸做鲁棒 clamp。
todos:
  - id: ios-feed-drawableSize
    content: 在 `GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift` 的 `IOSPresentationFeedBackend.refreshSample()`：优先用 `MTKView.drawableSize` 推导 windowPixelSize，并过滤 0/无效尺寸，避免过渡帧写入错误 display state
    status: pending
  - id: render-surface-guard
    content: 在 `GameEngine_Ver_1/Rendering/RenderSurface.swift`：仅当 newSize 有效且与当前 drawableSize 不同才写入，避免回写 0/错向尺寸
    status: pending
  - id: renderer-clamp-to-renderpass
    content: 在 `GameEngine_Ver_1/Rendering/Renderer.swift`：以 render pass texture 的实际 `rtW/rtH` 计算 viewport/scissor，并对 pass rect 与 UI scissor 做 intersection/clamp，杜绝越界 setScissorRect
    status: pending
  - id: drawableSizeWillChange-refresh
    content: 在 `GameEngine_Ver_1/Runtime/EngineLoop.swift` 的 `drawableSizeWillChange`：调用 `runtime.refreshPresentationSample()`，让 Presentation/Viewport 尺寸快速与 drawable 同步
    status: pending
  - id: validate-repro
    content: 跑 `swiftc -typecheck`，并按“白屏切走再切回”路径验证：不再断言、无半屏黑、windowPx 与 drawableSize 同步
    status: pending
isProject: false
---

# iOS Metal scissor/viewport 尺寸不同步修复计划

## 现象与结论

你遇到的断言：

- `rect.y(0) + rect.height(2868) must be <= render pass height(1320)`

说明 **Renderer 在某一帧把 scissor height 设成了 2868**，但当帧 render pass 的实际高度只有 1320。

代码路径上，UI overlay 的 scissor/viewport 使用的是 `ViewportSystem.layout.windowPixelSize`：

```915:959:GameEngine_Ver_1/Rendering/Renderer.swift
// 4) UI overlay (optional): drawn once in full-window pixel space.
if let ui, !ui.drawList.isEmpty {
    let W = layout.windowPixelSize.width
    let H = layout.windowPixelSize.height
    // ...
    let fullScissor = MTLScissorRect(x: 0, y: 0, width: max(0, Int(W)), height: max(0, Int(H)))
    // ... enc.setScissorRect(scissor)
}
```

而 render pass 实际尺寸来自 `MTKView.currentRenderPassDescriptor`/`currentDrawable` 的 texture（等价于 `mtkView.drawableSize`）。在“白屏阶段切走再切回”这种生命周期边界，`**PresentationFeedBackend` 采样到的 `view.bounds` 可能短暂为 0 或宽高互换**，导致 `PresentationSystem.DisplayState.windowPixelSize`（进而 `ViewportLayout.windowPixelSize`）与真实 drawable 尺寸不同步。

## 根因修复策略（两层防线）

- **根因层（同步）**：让 `PresentationSystem.DisplayState.windowPixelSize` 优先由 `MTKView.drawableSize` 推导，避免用 `view.bounds * scale` 在过渡帧采到 0/错向；并忽略无效尺寸更新。
- **渲染层（鲁棒）**：Renderer 只信任 render pass 的实际尺寸来计算 viewport/scissor（并 clamp），即使上游短暂不同步也不崩溃、不触发断言。

## 具体修改点

### A) iOS 采样端：用 `drawableSize` 驱动 windowPixelSize（并过滤 0 尺寸）

目标文件：`GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift`

当前采样来自 `view.bounds.size`：

```22:52:GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift
func refreshSample() {
    guard let view else { return }

    let logical = view.bounds.size
    let scale = view.window?.screen.scale ?? UIScreen.main.scale
    // ... store.write(windowLogicalSize: logical, scale: scale, ...)
}
```

计划改为：

- 若 `view as? MTKView` 成功且 `drawableSize` 有效（宽高 > 1），则：
  - `pixelSize = mtkView.drawableSize`
  - `logicalSize = CGSize(width: pixelSize.width / scale, height: pixelSize.height / scale)`
- 否则 fallback 到 `view.bounds.size`
- 若最终 `pixelSize` 仍无效（0 或极小），**不写入 store、不 publish PresentationDirty**（保持 last-good，避免 viewports 变成 0 导致 skip pass）

### B) RenderSurface：避免把无效尺寸写回 MTKView（并避免重复写）

目标文件：`GameEngine_Ver_1/Rendering/RenderSurface.swift`

当前无条件写：

```4:9:GameEngine_Ver_1/Rendering/RenderSurface.swift
events.subscribe(PresentationSystem.PresentationChanged.self) { [weak mtkView] e in
    mtkView?.drawableSize = e.new.windowPixelSize
}
```

计划改为：

- `newSize` 无效（<=1）则跳过
- `mtkView.drawableSize` 已等于 `newSize` 则跳过

这样避免在过渡帧把 drawableSize 写成 0/错向，减少“系统更新 vs 我们回写”打架。

### C) Renderer：以 render pass 实际尺寸为准计算 viewport/scissor，并 clamp

目标文件：`GameEngine_Ver_1/Rendering/Renderer.swift`

计划改动要点：

- 在 `drawFrame(...)` 拿到 `rpd` 后，读取 `rpd.colorAttachments[0].texture?.width/height`（或 `drawable.texture.width/height`）作为 `rtW/rtH`
- 将当前使用 `layout.windowPixelSize` 的关键地方替换为 `rtW/rtH`：
  - `windowPxH`（用于 top-left -> Metal viewport Y 的转换）
  - UI overlay 的 `enc.setViewport` 宽高、`UIUniforms(viewportSizePx:)`、`fullScissor`
  - 每条 UI cmd 的 scissor clamp 上界（从 `[0..W/H]` 改为 `[0..rtW/rtH]`）
- 对每个 pass 的 `rectPxTopLeft` 做 `intersection` 到 render target bounds（`CGRect(x:0,y:0,width:rtW,height:rtH)`），交集为空则 skip

这能确保即使 `ViewportLayout.windowPixelSize` 一帧短暂错误，也不会 setScissorRect 越界，更不再出现 debug 断言；同时 viewport Y 转换基于 `rtH` 可显著降低“半屏黑”。

### D) 尺寸变化钩子：drawableSize 变化时立即 refresh presentation

目标文件：`GameEngine_Ver_1/Runtime/EngineLoop.swift`

目前 `drawableSizeWillChange` 是空实现：

```4:19:GameEngine_Ver_1/Runtime/EngineLoop.swift
final class EngineLoop: NSObject, MTKViewDelegate {
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        // optional
    }
}
```

计划改为：当 drawableSize 变化（典型发生在旋转/前后台切换）时，调用 `runtime.refreshPresentationSample()`，让 A) 的采样逻辑尽快把 `PresentationSystem` 与 `ViewportSystem` 同步到新尺寸。

（可选增强）iOS 前后台通知：在 `iOSViewController` 监听 `UIApplication.didBecomeActiveNotification`，补一次 `runtime.refreshPresentationSample()`，确保从别的 App 切回时不会停留在过渡尺寸。

## 验证方案

- **断言复现路径验证**：按你描述流程（Xcode 调试启动→白屏阶段切回 AppA→再切回本 App）重复多次，确认：
  - 不再出现 `setScissorRect` 断言
  - `viewports windowPx` 不再出现长时间 `(0,0)` 或与 `drawableSize` 宽高互换的滞留
  - 不再出现“右半边黑”
- **静态验证**：`swiftc -typecheck GameEngine_Ver_1/**/*.swift`

## 风险与回退

- 若某些机型/系统上 `drawableSize` 在特定时刻仍为 0：A) 的“过滤无效尺寸”会保留 last-good，避免把 layout 变 0；同时 C) 的 clamp 作为兜底不会崩。
- 若你未来要支持“离屏渲染/固定分辨率缩放”：B) 的 guard 需要再评估是否仍要由 Presentation 驱动 drawableSize；当前计划优先保证稳定与正确。

