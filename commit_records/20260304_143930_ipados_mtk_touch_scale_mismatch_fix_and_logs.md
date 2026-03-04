20260304_143930_ipados_mtk_touch_scale_mismatch_fix_and_logs

## Summary

- **现象**：
  - iPadOS 上 Game 菜单点击出现错位/无法点击（手指点 A 但命中 B，或完全点不到）。
  - MotionEditor 里点击骨骼无法选中（Picking 也表现异常）。
- **初步结论（根因方向）**：触摸输入来自 `MTKView` 的 **logical(points)** 坐标，但引擎将其乘以 `display.scale` 转为 **pixel(px)**。在 iPadOS 上 `MTKView.drawableSize` 可能与 `bounds * screenScale` 不一致（例如 contentsScale/contentScaleFactor 异常或 resize/分屏/旋转阶段不同步），导致 **输入 px 与实际 render target 像素坐标不在同一尺度**，从而 UI hit-test 与 picking 全部错位或越界。
- **本次改动**：
  - 在 iOS Presentation 侧改为从 `drawableSize / bounds` 推导 `effectiveScale`，使 `display.scale` 与实际 drawable 像素对齐（同时加 mismatch 日志）。
  - 在 iOS 触摸入口、InputIngress、Renderer picking 边界处补齐关键日志，用于定位“scale/坐标系/viewport”是否一致。

## 变更文件

- `GameEngine_Ver_1/SharedHost/Presentation/Platforms/iOS/IOSPresentationBackends.swift`
- `GameEngine_Ver_1/Legacy/Platforms/iOS/iOSContentView.swift`
- `GameEngine_Ver_1/SharedHost/Input/InputSystem.swift`
- `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`

---

## 1) iOS Presentation：用 drawable/bounds 推导 effectiveScale（并加 scaleMismatch 日志）

### Before

```swift
// Path: GameEngine_Ver_1/SharedHost/Presentation/Platforms/iOS/IOSPresentationBackends.swift
// Type: IOSPresentationFeedBackend
// Function: refreshSample()
// Purpose:
// - display.scale 直接取 screen.scale
// - windowLogicalSize 由 pixelSize / scale 得到
// Risk:
// - 若 MTKView.drawableSize 与 bounds*screenScale 不一致，则 InputIngress 用这个 scale 计算出来的 px 会与实际 drawable 像素坐标不一致
func refreshSample() {
    guard let view else { return }

    let scale = max(1.0, view.window?.screen.scale ?? UIScreen.main.scale)
    let safe = view.safeAreaInsets

    let pixelSize: CGSize? = {
        if let mtk = view as? MTKView {
            let ds = mtk.drawableSize
            if ds.width > 1, ds.height > 1 { return ds }
        }
        let b = view.bounds.size
        let px = CGSize(width: b.width * scale, height: b.height * scale)
        if px.width > 1, px.height > 1 { return px }
        return nil
    }()
    guard let pixelSize else { return }
    let logical = CGSize(width: pixelSize.width / scale, height: pixelSize.height / scale)

    store.write(.init(windowLogicalSize: logical, scale: scale, safeAreaInsets: /*...*/, orientation: /*...*/))
    events.publish(PresentationSystem.PresentationDirty())
}
```

### After

```swift
// Path: GameEngine_Ver_1/SharedHost/Presentation/Platforms/iOS/IOSPresentationBackends.swift
// Type: IOSPresentationFeedBackend
// Function: refreshSample()
// Purpose:
// - 使用 drawableSize(像素) 与 bounds(点) 推导 effectiveScale，使 display.scale 与实际 render target 对齐
// - 当发现 drawable/bounds 与 screenScale 明显不一致时打印 scaleMismatch 日志（用于 iPadOS 点击错位定位）
func refreshSample() {
    guard let view else { return }

    let screenScale = max(1.0, view.window?.screen.scale ?? UIScreen.main.scale)
    let safe = view.safeAreaInsets

    let pixelSize: CGSize? = {
        if let mtk = view as? MTKView {
            let ds = mtk.drawableSize
            if ds.width > 1, ds.height > 1 { return ds }
        }
        let b = view.bounds.size
        let px = CGSize(width: b.width * screenScale, height: b.height * screenScale)
        if px.width > 1, px.height > 1 { return px }
        return nil
    }()
    guard let pixelSize else { return }

    let effectiveScale: CGFloat = {
        let b = view.bounds.size
        if b.width > 1, b.height > 1 {
            let sx = pixelSize.width / b.width
            let sy = pixelSize.height / b.height
            if sx.isFinite, sy.isFinite, sx > 0.25, sy > 0.25 {
                return max(1.0, (sx + sy) * 0.5)
            }
        }
        return max(1.0, view.contentScaleFactor)
    }()

#if DEBUG
    if let mtk = view as? MTKView {
        let b = view.bounds.size
        if b.width > 1, b.height > 1 {
            let sx = pixelSize.width / b.width
            let sy = pixelSize.height / b.height
            let ds = mtk.drawableSize
            if abs(sx - screenScale) > 0.01 || abs(sy - screenScale) > 0.01 {
                print("[Presentation.iOS] scaleMismatch screen=\\(screenScale) effective=\\(effectiveScale) bounds=\\(b) drawableSize=\\(ds) sx=\\(sx) sy=\\(sy) contentScaleFactor=\\(view.contentScaleFactor)")
            }
        }
    }
#endif

    let logical = CGSize(width: pixelSize.width / effectiveScale, height: pixelSize.height / effectiveScale)
    store.write(.init(windowLogicalSize: logical, scale: effectiveScale, safeAreaInsets: /*...*/, orientation: /*...*/))
    events.publish(PresentationSystem.PresentationDirty())
}
```

---

## 2) iOS 触摸入口：打印 bounds/drawableSize 与有效 scale（sx/sy）

### Before

```swift
// Path: GameEngine_Ver_1/Legacy/Platforms/iOS/iOSContentView.swift
// Type: iOSMTKContentView
// Function: forward(_:phase:)
// Purpose: 仅打印 logical touch 坐标（points），无法判断 drawable/bounds 是否匹配
if phase != .moved {
    print("[iOSMTKContentView] touch phase=\\(phase) id=\\(id) logical=(\\(p.x), \\(p.y)) ts=\\(t.timestamp))")
}
```

### After

```swift
// Path: GameEngine_Ver_1/Legacy/Platforms/iOS/iOSContentView.swift
// Type: iOSMTKContentView
// Function: forward(_:phase:)
// Purpose:
// - 记录点击错位定位信息：bounds(points)、drawableSize(pixels)、screenScale、contentScaleFactor
// - 计算 sx/sy = drawableSize / bounds，用于观察“有效像素密度”是否与 screenScale 一致
if phase != .moved {
    let b = bounds.size
    let ds = drawableSize
    let screenScale = window?.screen.scale ?? UIScreen.main.scale
    let sx = (b.width > 1) ? (ds.width / b.width) : 0
    let sy = (b.height > 1) ? (ds.height / b.height) : 0
    print("[iOSMTKContentView] touch phase=\\(phase) id=\\(id) logical=(\\(p.x), \\(p.y)) ts=\\(t.timestamp) bounds=\\(b) drawable=\\(ds) screenScale=\\(screenScale) contentScaleFactor=\\(contentScaleFactor) sx=\\(sx) sy=\\(sy)")
}
```

---

## 3) InputIngress：补齐触摸到鼠标映射状态日志（验证 click 序列是否被抑制）

### Before

```swift
// Path: GameEngine_Ver_1/SharedHost/Input/InputSystem.swift
// Type: InputIngress
// Function: onTouch(id:locationLogical:phase:)
// Purpose: 只打印 logical/scale/px，无法判断 multi-touch 是否抑制了 touch->mouse 映射
print("[InputIngress] touch phase=\\(phase) id=\\(id) logical=\\(locationLogical) scale=\\(s) px=\\(px)")
```

### After

```swift
// Path: GameEngine_Ver_1/SharedHost/Input/InputSystem.swift
// Type: InputIngress
// Function: onTouch(id:locationLogical:phase:)
// Purpose:
// - 额外打印 activeTouches / primaryTouchId / suppressed
// - 排查“触摸点击被多指/手势抑制”与“scale 错误”两类问题
print("[InputIngress] touch phase=\\(phase) id=\\(id) logical=\\(locationLogical) scale=\\(s) px=\\(px) activeTouches=\\(activeTouchIds.count) primary=\\(primaryTouchId.map(String.init) ?? \"nil\") suppressed=\\(touchToMouseSuppressed)")
```

---

## 4) Renderer picking：越界丢弃日志（判断输入 px 是否超出 drawable）

### Before

```swift
// Path: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Type: Renderer
// Function: drawFrame(camera:lighting:items:debugLineBatches:extraPasses:ui:)
// Purpose: 若 pickReq.positionPxTopLeft 越界，仅静默不处理，难定位输入 px 与 drawable 的关系
if x >= 0, x < W, yMetal >= 0, yMetal < H {
    // ... picking ...
}
```

### After

```swift
// Path: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Type: Renderer
// Function: drawFrame(camera:lighting:items:debugLineBatches:extraPasses:ui:)
// Purpose:
// - 当输入 px 超出 render target（drawable）像素范围时打印日志
// - 用于快速判断“scale/坐标系/viewport”是否一致（常见于 iPadOS 点击错位）
if x >= 0, x < W, yMetal >= 0, yMetal < H {
    // ... picking ...
} else {
#if DEBUG
    print("[Pick] drop request outOfBounds kind=\\(pickReq.kind) posTopLeft=\\(p) rtWH=(\\(W),\\(H)) x=\\(x) yTop=\\(yTop) yMetal=\\(yMetal) drawableSize=\\(v.drawableSize) viewports=\\(layout.viewports.count)")
#endif
}
```

---

## 使用这些日志定位的建议（手动）

- 复现点击错位时，重点看三处数值是否一致：\n
  - `[iOSMTKContentView] ... sx/sy`（有效像素密度）\n
  - `[Presentation.iOS] scaleMismatch ... screen vs effective`（若出现则基本锁定 scale 不一致）\n
  - `[InputIngress] ... scale=... px=...`（px 是否会超出 drawable）\n
- 若出现 `[Pick] drop request outOfBounds ...`，说明输入 px 坐标已经超出 drawable 像素范围，通常是 scale/坐标系不同步导致。

