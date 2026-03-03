20260303_121954_motioneditor_gizmo_facing_local_screen_toggle

## 目标

在 MotionEditor 的原生工具面板中新增 **Gizmo 朝向模式**切换：`Local / Screen`。

- **Local**：gizmo 的朝向跟随选中骨骼的局部坐标系
- **Screen**：gizmo 的朝向始终朝向屏幕（billboard）

并且保持当前架构边界：**面板只改 `MotionEditorToolState`，runtime 每帧读取 tool state 驱动 gizmoController**（不在 runtime 内硬编码 `.screen`）。

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 修改前（行为与原因）

### 1) Runtime 写死 gizmo 朝向（无法从面板切换）

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`  
函数：`tick(ctx:)`（每帧）

```diff
// 功能：为 gizmoController 设置每帧默认值（旧行为：朝向被写死为 screen）
gizmoController.dragMode = .delta
gizmoController.targetJoint = .parent
-gizmoController.facingMode = .screen
gizmoController.snapStepDeg = 15.0
```

### 2) ToolState 没有 gizmoFacingMode（UI 无状态承载）

文件：`GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`  
类：`MotionEditorToolState`

```swift
// 功能：旧版本只承载 pick strategy / selected joint / event queue
// 没有 gizmoFacingMode，因此原生面板无法对 gizmo 朝向做双向绑定。
```

### 3) iOS/macOS 面板没有 Local/Screen 控件

文件：

- iOS：`GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift`
- macOS：`GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift`

```swift
// 功能：旧版本面板仅包含 A1/B/C picking segmented + XYZ sliders
// 不包含 Local/Screen 的 segmented control。
```

## 修改后（实现与代码要点）

### 1) ToolState 增加 gizmoFacingMode（含 observer、getter/setter）

文件：`GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`  
类：`MotionEditorToolState`

```diff
// 功能：承载 “gizmo 朝向模式” 的跨线程安全状态，供面板写入 / runtime 读取
+private var gizmoFacingMode: RenderGizmoFacingMode = .screen
+var onGizmoFacingModeChanged: ((RenderGizmoFacingMode) -> Void)?
+
+func getGizmoFacingMode() -> RenderGizmoFacingMode
+func setGizmoFacingMode(_ m: RenderGizmoFacingMode)
```

### 2) iOS 面板新增 Local/Screen segmented，并与 ToolState 双向绑定

文件：`GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift`  
类：`MotionEditorGizmoPanelView_iOS`  
函数：`buildUI()` / `onFacingChanged(_:)`

```diff
+private let facingControl = UISegmentedControl(items: ["Local", "Screen"])
...
// 功能：初始化面板时，将 ToolState -> UI（observer 回填 + 初值同步）
+tools.onGizmoFacingModeChanged = { [weak self] m in
+    self?.setFacingSelection(m, animated: false)
+}
+setFacingSelection(tools.getGizmoFacingMode(), animated: false)
...
// 功能：UI -> ToolState（用户点击 segmented 后写入 state）
+@objc private func onFacingChanged(_ sender: UISegmentedControl) {
+    let m: RenderGizmoFacingMode = (sender.selectedSegmentIndex == 0) ? .local : .screen
+    tools.setGizmoFacingMode(m)
+}
```

### 3) macOS 面板新增 Local/Screen segmented，并与 ToolState 双向绑定

文件：`GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift`  
类：`MotionEditorGizmoPanelView_macOS`  
函数：`buildUI()` / `onFacingChanged(_:)`

```diff
+private let facingControl = NSSegmentedControl(labels: ["Local", "Screen"], trackingMode: .selectOne, target: nil, action: nil)
...
// 功能：初始化面板时 ToolState -> UI（observer 回填 + 初值同步）
+tools.onGizmoFacingModeChanged = { [weak self] m in
+    self?.setFacingSelection(m)
+}
+setFacingSelection(tools.getGizmoFacingMode())
...
// 功能：UI -> ToolState
+@objc private func onFacingChanged(_ sender: NSSegmentedControl) {
+    let m: RenderGizmoFacingMode = (sender.selectedSegment == 0) ? .local : .screen
+    tools.setGizmoFacingMode(m)
+}
```

### 4) Runtime 每帧从 tools 读取 facingMode，不再硬编码 `.screen`

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`  
函数：`tick(ctx:)`

```diff
// 功能：每帧默认值由 ToolState 驱动（确保 UI 切换即时生效）
gizmoController.dragMode = .delta
gizmoController.targetJoint = .parent
-gizmoController.facingMode = .screen
+gizmoController.facingMode = ctx.tools.getGizmoFacingMode()
gizmoController.snapStepDeg = 15.0
```

## 结果

- **默认行为**：`Screen`
- **切换效果**：在 iOS/macOS 原生面板切换 `Local/Screen` 后，`MotionEditorPhase1Runtime.tick(ctx:)` 会在同一帧/下一帧将值写入 `gizmoController.facingMode`，从而影响 gizmo 的朝向与交互计算（由 `MotionEditorSkeletonGizmoController` 内部使用该 facingMode 参与 gizmo frame/axis 计算）。

