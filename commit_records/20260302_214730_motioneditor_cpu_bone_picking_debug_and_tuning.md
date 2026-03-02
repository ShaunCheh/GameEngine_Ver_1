# 20260302_214730_motioneditor_cpu_bone_picking_debug_and_tuning

## 背景 / 现象

在 MotionEditor 中出现 **“特定角度/距离下点击骨骼无法选中”** 的问题：

- 鼠标明显落在绿色骨骼 rod 上，但点击后：
  - `selected` 仍为 `-`
  - 不出现旋转 gizmo
  - Orbit camera 仍然响应拖拽（说明 pick 未命中，未进入编辑态）

为排查该问题，我们做了两类工作：

- **编译错误修复**：为新增日志/诊断能力补齐编译依赖与返回值类型。
- **运行期诊断 + 原因分析 + 方案迭代**：打印 CPU picking 的“最近骨骼段距离/阈值”，验证数据源一致性，并对命中半径做可用性调参。

## 诊断结论（基于日志）

用户提供的 miss 日志（示例）：

```text
[PickDbg][cpuBonePick miss] usedLines=true jointCount=99 pointerPx=(1005.0, 697.0) vpPx=(1920x1080) closestJoint=90 dist=0.03447 radius=0.03000
[PickDbg][cpuBonePick miss] usedLines=true jointCount=99 pointerPx=(922.0, 696.0) vpPx=(1920x1080) closestJoint=94 dist=0.03146 radius=0.03000
```

可以得出两个强结论：

- **数据源一致性已满足**：`usedLines=true` 表示 CPU picking 使用的是 `SkeletonLines`（与渲染端 debug skeleton rods 相同的数据源），不是“渲染/拾取两套骨骼位置数据不一致”导致的偏移。
- **主要问题是阈值过紧**：多数 miss 的 `dist` 仅略大于 `radius`（例如 0.034 > 0.030），说明命中半径对用户点击容错不足，导致“看起来点在骨骼上”仍然 miss。

因此修改方向聚焦为：**在不破坏骨骼相对结构的前提下，提高 CPU picking 的可用性（更宽松的阈值/更稳定的屏幕尺度）**。

---

## 修改 1：为 CPU picking 增加“可解释”的诊断结果

### 目标

当点击 miss 时，不仅知道“没选中”，还要能看到：

- 最近的骨骼段（`closestJointIndex`）
- 最近距离（`closestDistModel` -> `dist`）
- 本次采用的命中半径（`closestRadiusModel` -> `radius`）
- 是否使用了 `SkeletonLines` 数据（`usedSkeletonLines`）
- 关节数量（`jointCount`）

### 代码位置

- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- **函数**：
  - `cpuPickJointIndex(...)`（保持原接口，内部转调）
  - `cpuPickJointIndexDetailed(...)`（新增：返回 `(hit, diag)`）
  - `CpuPickDiagnostics`（新增：诊断结构体）

### Before（只返回命中的 jointIndex，无法解释 miss）

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
func cpuPickJointIndex(...) -> Int? {
    // ... build ray + iterate segments ...
    return bestJ
}
```

### After（新增 detailed 版本 + diag）

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
struct CpuPickDiagnostics: Equatable {
    var closestJointIndex: Int?
    var closestDistModel: Float
    var closestRadiusModel: Float
    var hitJointIndex: Int?
    var hitT: Float
    var usedSkeletonLines: Bool
    var jointCount: Int
}

func cpuPickJointIndex(...) -> Int? {
    cpuPickJointIndexDetailed(...).hit
}

func cpuPickJointIndexDetailed(...) -> (hit: Int?, diag: CpuPickDiagnostics) {
    // ... 返回 (bestJ, diag)，并在 miss 时也保留 closest 信息 ...
}
```

---

## 修改 2：优先使用与渲染端一致的骨骼线数据（排除数据源偏移）

### 目标

渲染端 debug skeleton rods 使用的是 `AssetManager.getOrLoadSkeletonLines(...)` 的 `jointPositionsModel/jointParents`。  
CPU picking 若使用另一套数据（例如 debug loader 的 bind positions），可能在某些角度产生微偏移并放大 miss。

因此 CPU picking 侧增加 `cachedSkeletonLines` 并优先使用之。

### 代码位置

- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- **函数**：
  - `ensureSkeletonLinesLoadedIfNeeded(assets:resourceName:)`（新增）
  - `cpuPickJointIndexDetailed(...)`（优先选择 `cachedSkeletonLines`）

### Before

```swift
let bindPos = skel.jointBindPositionsModel
let parents = skel.jointParents
```

### After

```swift
let (bindPos, parents, usedLines): ([SIMD3<Float>], [Int], Bool) = {
    if let lines = cachedSkeletonLines,
       lines.jointPositionsModel.count == palette.count,
       lines.jointParents.count == palette.count {
        return (lines.jointPositionsModel, lines.jointParents, true)
    }
    return (skel.jointBindPositionsModel, skel.jointParents, false)
}()
diag.usedSkeletonLines = usedLines
diag.jointCount = bindPos.count
```

同时在 runtime 初始化阶段确保加载：

- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- **函数**：`tick(ctx:)`

```swift
_ = gizmoController.ensureSkeletonLoadedIfNeeded(assets: ctx.assets, resourceName: "fbx-nier")
_ = gizmoController.ensureSkeletonLinesLoadedIfNeeded(assets: ctx.assets, resourceName: "fbx-nier")
```

---

## 修改 3：将 miss 变成“可读”的日志（并补充相机条件）

### 目标

你希望进一步关联 miss 与相机状态（角度/距离）。这里采用了“可直接打印”的 proxy：

- `camDist`: `OrbitCameraRig.distance`
- `camEye`: `OrbitCameraRig.eye`
- `camFwd`: `OrbitCameraRig.forward`

### 代码位置

- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- **函数**：`tick(ctx:)` 中 bone pick press-edge 分支

### After（DEBUG only）

```swift
// MotionEditorPhase1Runtime.tick(ctx:)
let pick = gizmoController.cpuPickJointIndexDetailed(...)
if let j = pick.hit { ... } else {
    #if DEBUG
    // 打印 usedLines / jointCount / pointerPx / vpPx / closestJoint / dist / radius / camDist / camEye / camFwd
    #endif
}
```

同时为 `String(format:)` 补齐 `Foundation` 依赖：

```swift
// MotionEditorPhase1Runtime.swift
import Foundation
```

---

## 修改 4：命中阈值调参（从“模型半径”改为“像素下限 + slack”）

### 现象驱动

大量 miss 的特征是 `dist` 略大于 `radius`（例如 0.034 > 0.030），说明 **阈值偏紧**。  
且在不同角度/距离下，模型空间半径投影到屏幕可能只有很少像素，导致可用性差。

### 方案

为 CPU picking 增加“屏幕像素最小命中宽度”，并额外乘以 slack：

- `desiredPickRadiusPx = 10.0`（目标：至少 ~10px 的可点击宽度）
- `pickSlack = 1.6`（额外容错：更像 DCC 工具手感）

实现方式：

1. 用当前 `mvp` 投影估算 `pxPerModel`（在骨骼段中点处）
2. 将 `desiredPickRadiusPx` 换算为 `radiusPx(model)`
3. `radiusBase = max(radiusRod, radiusPx)`
4. `radius = min(radiusBase * pickSlack, len * 0.45)`

### 代码位置

- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- **函数**：`cpuPickJointIndexDetailed(...)`

---

## 编译错误与修复记录（本次排查过程中的“硬问题”）

### 1) Unterminated string literal

- **现象**：在拼接日志字符串时，`String(format:)` 的 format 字符串写成了转义形式 `\"%.5f\"`，导致字符串字面量未闭合。
- **修复**：改为 `String(format: "%.5f", ...)`。
- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- **函数**：`tick(ctx:)`（DEBUG miss log）

### 2) 缺少 Foundation 导致 `String(format:)` 不可用

- **现象**：`init(format:_:) is not available due to missing import of defining module 'Foundation'`
- **修复**：补 `import Foundation`
- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

### 3) `cpuPickJointIndexDetailed` 返回类型不匹配

- **现象**：函数声明返回 `(hit: Int?, diag: CpuPickDiagnostics)`，但中途仍有 `return nil`
- **修复**：统一将早退改为 `return (nil, diag)`
- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`

### 4) `diag` 被错误带入 `gizmoRayModel`（作用域/返回类型混淆）

- **现象**：`gizmoRayModel(...) -> (ro, rd)?` 中出现 `return (nil, diag)`，导致：
  - `'nil' requires a contextual type`
  - `Cannot find 'diag' in scope`
- **修复**：`gizmoRayModel` 内全部早退恢复为 `return nil`
- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- **函数**：`gizmoRayModel(...)`

---

## 完整差异（git diff 摘录）

> 以下 diff 片段来自当前工作区（仅包含与骨骼命中相关的两个文件）。

```diff
diff --git a/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift b/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
index 59b0135..a3ef05d 100644
--- a/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
+++ b/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
@@ -1,3 +1,4 @@
+import Foundation
 import CoreGraphics
 import simd
@@ -63,6 +64,7 @@
  _ = gizmoController.ensureSkeletonLoadedIfNeeded(assets: ctx.assets, resourceName: "fbx-nier")
+ _ = gizmoController.ensureSkeletonLinesLoadedIfNeeded(assets: ctx.assets, resourceName: "fbx-nier")
@@ -243,16 +245,51 @@
- if let j = gizmoController.cpuPickJointIndex(...)
+ let pick = gizmoController.cpuPickJointIndexDetailed(...)
+ if let j = pick.hit { ... } else { /* DEBUG logs + camera info */ }
```

```diff
diff --git a/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift b/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
index 32df6f0..81327d7 100644
--- a/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
+++ b/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
@@ -23,6 +23,7 @@
  private var cachedSkeleton: GltfSkeletonDebugLoader.SkeletonDebugData? = nil
+ private var cachedSkeletonLines: GltfSkeletonLoader.SkeletonLines? = nil
@@ -44,6 +45,13 @@
+ func ensureSkeletonLinesLoadedIfNeeded(...)
@@ -539,17 +547,60 @@
- func cpuPickJointIndex(...) -> Int?
+ func cpuPickJointIndexDetailed(...) -> (hit: Int?, diag: CpuPickDiagnostics)
+ struct CpuPickDiagnostics { ... }
@@ -594,6 +645,47 @@
+ // desiredPickRadiusPx + pickSlack + projection helper
@@ -635,16 +727,29 @@
- let radius = min(baseRadius, len*0.45)
+ let radius = min(max(radiusRod, radiusPx) * pickSlack, len*0.45)
```

---

## 备注 / 后续建议

- 如果仍然存在 “dist 明显大于 radius” 的大量 miss：
  - 可继续增大 `desiredPickRadiusPx` 或 `pickSlack`
  - 或将 pick 半径改为完全由像素主导（radiusRod 只做下限），获得更接近 DCC 的命中手感
- 现在日志已包含 `camDist/camEye/camFwd`，可用于进一步定位 “远距离/特定方向” 的 miss 模式。

