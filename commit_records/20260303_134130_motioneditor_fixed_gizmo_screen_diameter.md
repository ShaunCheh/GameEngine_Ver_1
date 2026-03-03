20260303_134130_motioneditor_fixed_gizmo_screen_diameter

## 目标

在 Motion Editor 的原生面板中提供 **Fixed Size** 选项，使 rotation gizmo 的大小固定为**屏幕空间直径（Ø px）**，不再随：

- 骨骼长度（不同骨骼）变化
- 相机远近（zoom in/out）变化

并且保证：

- **渲染与 CPU hit-test 使用同一套尺寸换算**（显示与可点区域一致）
- `Local/Screen` 两种 facing 模式都生效（只要开启 Fixed Size）

## 涉及文件

- `GameEngine_Ver_1/SharedHost/Rendering/GizmoSizing.swift`（新增）
- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift`
- `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 修改前（问题）

### 1) gizmo 环半径来自骨骼长度（会随骨骼变）

文件：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`  
函数：`makeSkeletonRotationGizmoRingTriangleVertices(...)`

```swift
// 功能：根据骨骼长度推导环半径（model space），导致不同骨骼环大小不同。
let boneLen = simd_length(posJ - posP)
let radius = clamp(boneLen * 0.35, minR...maxR)
```

### 2) CPU hit-test 也依赖同样的 model-space 半径（会随镜头远近在屏幕上变大/变小）

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`  
函数：`gizmoHitTestAxis(...)`

```swift
// 功能：hit-test 使用 GizmoFrame.radius（由 gizmoFrameForJoint() 决定，默认来自骨骼长度）。
guard let frame = gizmoFrameForJoint(...) else { return nil }
return gizmoHitTestAxis(ray: ray, frame: frame, ...)
```

### 3) 面板没有 Fixed Size 的 UI 与状态

- iOS：`GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift`
- macOS：`GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift`
- ToolState：`GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`

## 修改后（实现）

### 1) SharedHost 抽出统一尺寸换算：屏幕 Ø px -> model 半径

新增文件：`GameEngine_Ver_1/SharedHost/Rendering/GizmoSizing.swift`  
函数：`GizmoSizing.modelRadiusForScreenDiameterPx(...)`

```swift
// 功能：给定 gizmo 中心点（MODEL）、当前 pass 的 viewModel/proj/viewport，\n
// 计算“指定屏幕直径（px）”对应的 model-space 半径。\n
// 渲染与 CPU hit-test 共用，保证一致性。
static func modelRadiusForScreenDiameterPx(
    centerModel: SIMD3<Float>,
    diameterPx: Float,
    viewModel: simd_float4x4,
    proj: simd_float4x4,
    viewportRectPxTopLeft: CGRect,
    clampRadiusModel: ClosedRange<Float> = 0.02...0.60
) -> Float?
```

### 2) ToolState 增加固定尺寸状态（面板 <-> runtime）

文件：`GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`  
类：`MotionEditorToolState`

```diff
+private var gizmoFixedSizeEnabled: Bool = false
+private var gizmoFixedDiameterPx: Float = 160.0
+
+var onGizmoFixedSizeEnabledChanged: ((Bool) -> Void)?
+var onGizmoFixedDiameterPxChanged: ((Float) -> Void)?
+
+func getGizmoFixedSizeEnabled() -> Bool
+func setGizmoFixedSizeEnabled(_ on: Bool)
+func getGizmoFixedDiameterPx() -> Float
+func setGizmoFixedDiameterPx(_ px: Float)
```

### 3) iOS/macOS 面板加入 Fixed Size 开关 + Ø px 滑条

#### iOS

文件：`GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift`  
类：`MotionEditorGizmoPanelView_iOS`

```swift
// 功能：Fixed Size 开关 + 直径滑条（80~320 px），与 ToolState 双向绑定。
private let fixedSizeSwitch = UISwitch()
private let fixedSizeLabel = UILabel()
private let fixedSizeSlider = UISlider()
```

#### macOS

文件：`GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift`  
类：`MotionEditorGizmoPanelView_macOS`

```swift
// 功能：checkbox + slider，与 ToolState 双向绑定。
private let fixedSizeCheck = NSButton(checkboxWithTitle: \"Fixed Size\", target: nil, action: nil)
private let fixedSizeLabel = NSTextField(labelWithString: \"\")
private let fixedSizeSlider = NSSlider(value: 160, minValue: 80, maxValue: 320, target: nil, action: nil)
```

### 4) RenderItem 增加字段，把 fixed size 参数带到 Renderer

文件：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`  
结构体：`RenderItem`

```diff
+var debugSkeletonGizmoFixedSizeEnabled: Bool
+var debugSkeletonGizmoFixedDiameterPx: Float
```

并在 init 中提供默认值，避免影响其它 call sites：

```diff
+debugSkeletonGizmoFixedSizeEnabled: Bool = false,
+debugSkeletonGizmoFixedDiameterPx: Float = 160.0,
```

### 5) Renderer 在 fixedOn 时用 GizmoSizing 计算环半径

文件：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`  
函数：`makeSkeletonRotationGizmoRingTriangleVertices(...)`

```diff
let radius: Float = {
+   if fixedSizeEnabled {
+       if let r = GizmoSizing.modelRadiusForScreenDiameterPx(
+           centerModel: center,
+           diameterPx: fixedDiameterPx,
+           viewModel: viewModel,
+           proj: proj,
+           viewportRectPxTopLeft: viewportRectPxTopLeft,
+           clampRadiusModel: 0.03...0.60
+       ) { return r }
+   }
    // fallback：旧的 boneLen 半径
    let r = boneLen * 0.35
    return clamp(r)
}()
```

同时更新两处调用点传入新参数（从 `RenderItem` 读取）：

```diff
+fixedSizeEnabled: item.debugSkeletonGizmoFixedSizeEnabled,
+fixedDiameterPx: item.debugSkeletonGizmoFixedDiameterPx,
```

### 6) CPU hit-test 同步 fixed 半径（显示/可点一致）

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`  
类：`MotionEditorSkeletonGizmoController`

```diff
+var fixedSizeEnabled: Bool = false
+var fixedDiameterPx: Float = 160.0
```

在 wrapper `gizmoHitTestAxis(...)` 中，在进入内部 hit-test 前对 `frame.radius` 做 override：

```diff
-guard let frame = gizmoFrameForJoint(...) else { return nil }
+guard var frame = gizmoFrameForJoint(...) else { return nil }
+if fixedSizeEnabled {
+    let proj = lens.projectionMatrix(aspect: aspect)
+    if let r = GizmoSizing.modelRadiusForScreenDiameterPx(...){ frame.radius = r }
+}
```

### 7) runtime 每帧从 tools 读取 fixed size，并写入 controller + RenderItem

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`  
函数：`tick(ctx:)` / `makeFrame(...)`

```diff
+gizmoController.fixedSizeEnabled = ctx.tools.getGizmoFixedSizeEnabled()
+gizmoController.fixedDiameterPx = ctx.tools.getGizmoFixedDiameterPx()
```

```diff
+debugSkeletonGizmoFixedSizeEnabled: gizmoController.fixedSizeEnabled,
+debugSkeletonGizmoFixedDiameterPx: gizmoController.fixedDiameterPx,
```

## 结果

- 开启 Fixed Size 后，gizmo 的环直径按 **Ø px** 固定，不再随骨骼/相机远近改变。\n
- 由于渲染与命中共用 `GizmoSizing`，显示与可点区域保持一致。\n

