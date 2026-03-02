20260302_174832_ios_split_container_and_msaa_resolve_mismatch_fix

## 目的

1) 在 iOS 上把 MotionEditor 的 panel 从“悬浮在 Metal View 上面（overlay）”改为 **与 Metal View 同级并列** 的布局：\n
   - 竖屏：panel 在 Metal View 下方\n
   - 横屏：panel 在 Metal View 右边\n
   - 支持拖拽分割线调整比例（ratio + min/max）\n
   - Game 模式隐藏 panel，Metal 全屏\n
\n
2) 记录并修复实施 split container 后出现的运行时错误：\n
   `MTLRenderPassDescriptor texture and resolveTexture size mismatch`\n
   并说明原因与解决方案。

## 背景（修改前的问题）

### A) Panel 以 overlay 方式挂在 root view 上

之前 `MotionEditorEngine.bind(view:...)` 会直接对传入的 `view` 进行 `addSubview(panel)`，这会导致 panel 必然是“悬浮在 Metal 之上”的 overlay，而不是与 `MTKView` 并列的 sibling。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// Class: MotionEditorEngine
// Function: bind(view:scene:rootViewController:)  (before)
// Purpose: 旧实现把 gizmo panel overlay 到传入的 view 上
func bind(view: UIView, scene: UIWindowScene?, rootViewController: UIViewController?) {
    // ...
    let panel = MotionEditorGizmoPanelView_iOS(tools: tools)
    view.addSubview(panel)
    // panel 约束到 safe area 的右上角（overlay）
}
```

### B) MainShell 的 MTKView 永远全屏

`MainShellViewController_iOS.loadView()` 中 `mtkView` 被直接约束到 root 的四边，因此没有“并列布局”的空间。

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Class: MainShellViewController_iOS
// Function: loadView()  (before)
// Purpose: mtkView 永远全屏
root.addSubview(mtkView)
NSLayoutConstraint.activate([
    mtkView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
    mtkView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
    mtkView.topAnchor.constraint(equalTo: root.topAnchor),
    mtkView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
])
```

## 修改后（实现 split container 方案 A）

### 1) 新增 iOS split 容器 view（可拖拽分割线）

新增：

```text
# File: GameEngine_Ver_1/MainShell/UI/iOS/EditorSplitContainerView_iOS.swift
# Purpose: iOS Editor split 布局容器：metalHostView + panelHostView + dividerView，竖屏上下/横屏左右，pan 拖拽调整 ratio
```

核心接口（after）：

```swift
// File: GameEngine_Ver_1/MainShell/UI/iOS/EditorSplitContainerView_iOS.swift
// Class: EditorSplitContainerView_iOS
// Purpose:
// - Portrait: Metal(top) + Panel(bottom)
// - Landscape: Metal(left) + Panel(right)
// - Divider draggable: ratio + min/max
final class EditorSplitContainerView_iOS: UIView {
    let metalHostView = UIView()
    let panelHostView = UIView()

    func setPanelVisible(_ visible: Bool, animated: Bool = false)
    func setPanelContentView(_ v: UIView?)
}
```

### 2) MainShell iOS 入口改用 split 容器承载 MTKView 与 panel

`mtkView` 不再直接全屏；改为放入 `splitView.metalHostView`。\n
Editor 模式把 `MotionEditorGizmoPanelView_iOS` 放入 `splitView.panelHostView`；Game 模式隐藏 panel。

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Class: MainShellViewController_iOS
// Function: loadView()  (after)
// Purpose: root 使用 splitView；mtkView 作为 metalHostView 的子视图
root.addSubview(splitView)
splitView.metalHostView.addSubview(mtkView)
```

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Function: bindPlatformBackendsForActiveMode()  (after)
// Purpose:
// - game: split 隐藏 panel
// - editor: split 显示 panel，并挂载 MotionEditorGizmoPanelView_iOS（不 overlay）
switch coordinator.activeMode {
case .game:
    splitView.setPanelVisible(false, animated: true)
case .editor:
    splitView.setPanelVisible(true, animated: true)
    if editorPanel == nil { editorPanel = MotionEditorGizmoPanelView_iOS(tools: eng.tools) }
    splitView.setPanelContentView(editorPanel)
}
```

### 3) MotionEditorEngine iOS 不再 overlay 创建 panel（改由 Shell 持有）

为了让 Shell 能创建 panel 并接入同一份 tools，给 engine 暴露只读 `tools`：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// Class: MotionEditorEngine
// Purpose: tools 由 engine 持有，但 UI 面板由 Shell 创建/承载
private let toolState = MotionEditorToolState()
var tools: MotionEditorToolState { toolState }
```

同时移除 iOS `bind/unbind` 内的 `addSubview(panel)` overlay 逻辑。

## 运行时错误：resolveTexture size mismatch

### 现象

在 split 布局下（拖拽分割线、或布局切换）出现 Metal 验证断言：

```text
MTLRenderPassDescriptor texture and resolveTexture size mismatch.
```

### 原因分析

- split 布局会使 `MTKView` 的 bounds 频繁变化。\n
- `MTKView` 默认 `autoResizeDrawable == true`，会根据自身 bounds 自动更新 `drawableSize`，并在内部维护 MSAA/resolve 相关纹理。\n
- 但现有 `RenderSurface` 订阅 `PresentationChanged` 后，**强行**执行：\n
  `mtkView.drawableSize = presentation.windowPixelSize`。\n
- 这会与 `autoResizeDrawable` 的内部更新产生竞态，导致某些帧出现 **MSAA texture** 与 **drawable resolveTexture** 尺寸不一致，从而触发断言。

### 解决方案

1) **bind 的 view 改为真实的渲染表面（mtkView）**\n
   让 Presentation 采样与 viewport 布局跟随 split 后的 Metal 区域，而不是 root 全屏 view。

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Function: bindPlatformBackendsForActiveMode()  (after)
// Purpose: bind 到 mtkView，避免 Presentation 采样尺寸与实际 drawable 不一致
eng.bind(view: mtkView, scene: scene, rootViewController: rootVC)
```

2) **当 autoResizeDrawable 开启时，不再强制写 drawableSize**\n
   让 `MTKView` 以 bounds 为准管理 drawable，避免与内部 MSAA target 重建竞态。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/RenderSurface.swift
// Class: RenderSurface
// Purpose: autoResizeDrawable==true 时不强制写 drawableSize（避免 resolveTexture mismatch）
events.subscribe(PresentationSystem.PresentationChanged.self) { [weak mtkView] e in
    guard let mtkView else { return }
    guard mtkView.autoResizeDrawable == false else { return }
    if mtkView.drawableSize != e.new.windowPixelSize { mtkView.drawableSize = e.new.windowPixelSize }
}
```

## 验收点

- iOS：Editor 模式 panel 与 Metal view 同级并列，竖屏下方、横屏右侧，可拖拽分割线调整比例。\n
- iOS：Game 模式隐藏 panel，Metal 全屏。\n
- 拖拽分割线/旋转切换时不再触发 `resolveTexture size mismatch` 断言。\n

