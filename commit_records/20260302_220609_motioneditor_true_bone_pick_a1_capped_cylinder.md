# 20260302_220609_motioneditor_true_bone_pick_a1_capped_cylinder

## 目标

将 MotionEditor 的 **骨骼点击命中**从“中心线距离阈值近似”升级为 **方案 A1：对 `rods3D` 的真实相交测试（圆柱侧面 + 端盖）**，并在原生 gizmo 面板中提供 **策略枚举切换**（B/C 预留但不实现）。

关键约束（按你的选择）：

- **命中半径严格匹配渲染**：`radius = min(radiusModel, len * 0.45)`，不额外做像素膨胀/手感放大。
- **切换入口在原生面板**：iOS/macOS 都加 `A1/B/C` 切换控件，其中 B/C 禁用（reserved）。

---

## 背景：为什么要做“真实相交”

此前 CPU picking 是“射线到骨骼段中心线的最近距离 + 半径阈值”的近似，容易出现：

- 视觉上鼠标在绿色骨骼 rod 上，但点击 miss（尤其在特定角度/距离）；
- 因为渲染的绿色骨骼是**三角形网格实体**（圆柱/棱柱），而近似法是“中心线 + 半径”；
- 两者几何不一致时，边缘像素/透视缩小会放大误差。

因此改用方案 A1：**Ray vs 圆柱侧面 + 端盖**，让命中几何与 `rods3D` 显示形状一致。

---

## 修改点总览

### 1) 新增“骨骼 picking 策略枚举”

- **文件**：`GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift`
- **新增**：`MotionEditorBonePickingStrategy`

```swift
// MotionEditorToolEvents.swift
enum MotionEditorBonePickingStrategy: String, Equatable, CaseIterable {
    case rayCappedCylinderA1 = "A1"
    case triangleMeshReserved = "B" // reserved
    case gpuPickReserved = "C"      // reserved
}
```

用途：

- A1：本次实现的真实相交
- B/C：仅预留枚举值，用于后续方案 B/C（不实现）

---

### 2) ToolState 增加策略状态与监听

- **文件**：`GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- **新增字段/接口**：
  - `bonePickingStrategy`
  - `getBonePickingStrategy()` / `setBonePickingStrategy(_:)`
  - `onBonePickingStrategyChanged`

```swift
// MotionEditorToolState.swift
private var bonePickingStrategy: MotionEditorBonePickingStrategy = .rayCappedCylinderA1
var onBonePickingStrategyChanged: ((MotionEditorBonePickingStrategy) -> Void)?

func getBonePickingStrategy() -> MotionEditorBonePickingStrategy { ... }
func setBonePickingStrategy(_ s: MotionEditorBonePickingStrategy) { ... }
```

---

### 3) iOS/macOS 原生面板加入 A1/B/C 切换控件（B/C 禁用）

#### iOS

- **文件**：`GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift`
- **新增**：`UISegmentedControl(items: ["A1","B","C"])`
  - `B/C` 通过 `setEnabled(false, ...)` 禁用
  - 通过 `tools.setBonePickingStrategy(...)` 写入状态
  - 通过 `tools.onBonePickingStrategyChanged` 同步 UI

#### macOS

- **文件**：`GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift`
- **新增**：`NSSegmentedControl(labels: ["A1","B","C"], ...)`
  - `B/C` 禁用（reserved）
  - 同 iOS：绑定 tools 状态与监听

---

### 4) A1：Ray vs Capped Cylinder 相交实现（严格匹配 rods3D）

- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- **函数**：`cpuPickJointIndexDetailed(...)`

#### Before（近似：中心线距离阈值）

```swift
// 旧逻辑要点（简化概述）：
// - closestRaySegment(ro, rd, a, b) -> dist2
// - dist2 <= radius^2 即命中
```

#### After（A1：真实相交）

新增 `rayHitCappedCylinder(...) -> Float?`：

- **圆柱侧面**：在与轴向垂直的平面里解二次方程，得到 t0/t1，检查轴向坐标 y∈[0,len]。
- **端盖**（capped=true）：ray 与端盖平面求交，检查 disk 半径 ≤ r。
- 返回最小正 `t` 作为命中深度；在全骨架上取最小 t。

同时把 `cpuPickJointIndexDetailed` 增加参数 `pickingStrategy`：

```swift
func cpuPickJointIndexDetailed(
    ...,
    skeletonStyle: RenderDebugSkeletonStyle,
    pickingStrategy: MotionEditorBonePickingStrategy = .rayCappedCylinderA1
) -> (hit: Int?, diag: CpuPickDiagnostics)
```

并在循环中按策略选择：

- `.rayCappedCylinderA1`：使用 `rayHitCappedCylinder(...)`
- `.triangleMeshReserved/.gpuPickReserved`：暂时回退到原先的“中心线距离阈值”行为（保证安全不崩溃）

> 命中半径严格匹配渲染：`radius = min(baseRadius, len * 0.45)`，其中 `baseRadius` 来自 `skeletonStyle.rods3D(radiusModel, ...)`。

---

### 5) Runtime 接线：读取策略并传给 controller，同时在 PickDbg 打印 strategy

- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- **函数**：`tick(ctx:)`

改动：

- 点击时读取 `ctx.tools.getBonePickingStrategy()`
- 调用 `cpuPickJointIndexDetailed(..., pickingStrategy: pickStrategy)`
- miss 日志增加 `strategy=A1/B/C`

---

## 完整差异（git diff 摘录）

> 以下 diff 片段来自当前工作区，仅包含本次 A1 真相交 + 面板切换相关文件。

```diff
diff --git a/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift b/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
@@
 let pickStyle: RenderDebugSkeletonStyle = .rods3D(radiusModel: 0.03, sides: 10, capped: true)
+let pickStrategy = ctx.tools.getBonePickingStrategy()
 let pick = gizmoController.cpuPickJointIndexDetailed(
@@
-    skeletonStyle: pickStyle
+    skeletonStyle: pickStyle,
+    pickingStrategy: pickStrategy
 )
@@
+ + \" strategy=\\(pickStrategy.rawValue)\"
```

```diff
diff --git a/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift b/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
@@
-    skeletonStyle: RenderDebugSkeletonStyle
+    skeletonStyle: RenderDebugSkeletonStyle,
+    pickingStrategy: MotionEditorBonePickingStrategy = .rayCappedCylinderA1
@@
+func rayHitCappedCylinder(...) -> Float?
@@
-// 近似：dist2 <= radius^2
+// A1：side + caps 相交，取最小正 t
+switch pickingStrategy { ... }
```

```diff
diff --git a/GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift b/GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
@@
+enum MotionEditorBonePickingStrategy: String, Equatable, CaseIterable {
+    case rayCappedCylinderA1 = \"A1\"
+    case triangleMeshReserved = \"B\"
+    case gpuPickReserved = \"C\"
+}
```

```diff
diff --git a/GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift b/GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
@@
+private var bonePickingStrategy: MotionEditorBonePickingStrategy = .rayCappedCylinderA1
+var onBonePickingStrategyChanged: ((MotionEditorBonePickingStrategy) -> Void)?
+func getBonePickingStrategy() -> MotionEditorBonePickingStrategy { ... }
+func setBonePickingStrategy(_ s: MotionEditorBonePickingStrategy) { ... }
```

```diff
diff --git a/GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift b/GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift
@@
+private let pickingControl = UISegmentedControl(items: [\"A1\", \"B\", \"C\"])
+pickingControl.setEnabled(false, forSegmentAt: 1) // B reserved
+pickingControl.setEnabled(false, forSegmentAt: 2) // C reserved
```

```diff
diff --git a/GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift b/GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift
@@
+private let pickingControl = NSSegmentedControl(labels: [\"A1\", \"B\", \"C\"], trackingMode: .selectOne, target: nil, action: nil)
+pickingControl.setEnabled(false, forSegment: 1) // B reserved
+pickingControl.setEnabled(false, forSegment: 2) // C reserved
```

---

## 验证方法（手动）

- 在 Editor 模式，面板应出现 `A1/B/C` 切换（B/C 置灰）。\n- 在之前容易 miss 的相机角度下，点击绿色骨骼 rod：\n  - A1 应更贴近“看到即命中”的实体相交效果。\n  - 若 miss，控制台 `[PickDbg]` 会输出 `strategy=A1` 便于对比与定位。\n\n*** End Patch
