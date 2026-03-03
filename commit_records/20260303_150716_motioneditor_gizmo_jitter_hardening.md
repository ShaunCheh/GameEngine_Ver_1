20260303_150716_motioneditor_gizmo_jitter_hardening

## 背景 / 现象（关联日志）

在 MotionEditor 中拖动 gizmo 旋转环时，骨骼姿态会在“原始姿态/目标姿态”之间来回跳变（抖动）。此前的排查日志表现为：

- `angleLive` 在两值间反复切换，`delta` 正负成对出现（同一指针位置附近角度解翻转）
- `frameDot(x,y,z)` 逐步下降，说明拖拽过程中用于角度映射的 gizmo frame/basis 发生变化（形成反馈回路）

本记录用于说明：**为彻底免疫此类抖动**，在 `decouple-3d-editor` 分支上补齐未实现的“多道防线”，并如实展示修改前后代码差异（不含 gif diff）。

## 改动概览

- **改动文件**
  - `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
  - `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- **核心目标**
  - **拖拽期间冻结交互配置快照**（避免拖拽中途切换 facing/target/fixedSize 等导致映射突变）
  - **角度求解稳健化**（ray-plane 求交优先；近平行/奇异点返回 nil，本帧不更新角度）
  - **拖拽期间输入解耦**（ring drag 时丢弃 panel slider 事件，避免双通路同时写姿态）
  - **DEBUG 回归护栏**（ring drag 期间误用 live-frame API 直接 assertionFailure）

---

## 1) 拖拽期间冻结交互配置快照（facing/target/fixedSize/snap/dragMode）

### 修改前

`tick(ctx:)` 每帧都会把 `gizmoController` 的配置从 `ctx.tools` 写回；拖拽中途若 UI 切换配置，会导致交互映射和渲染发生突变。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Func: tick(ctx:)
// Before: 每帧刷新 gizmo 配置（拖拽中途切换会影响映射/渲染）

// Defaults (align with Nier2B viewer).
gizmoController.dragMode = .delta
gizmoController.targetJoint = .parent
gizmoController.facingMode = ctx.tools.getGizmoFacingMode()
gizmoController.snapStepDeg = 15.0
gizmoController.fixedSizeEnabled = ctx.tools.getGizmoFixedSizeEnabled()
gizmoController.fixedDiameterPx = ctx.tools.getGizmoFixedDiameterPx()
```

### 修改后

- `RingDragState` 新增 latched 字段，并在 `dragStart` 时采样。
- 拖拽期间（`ringDragState != nil`）强制使用 latched 配置写回 `gizmoController`，保证**拖拽期间交互与渲染一致**；松手后才恢复从 `ctx.tools` 读取。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Func: tick(ctx:)
// After: ring drag 期间冻结配置快照，避免拖拽中途切换导致映射突变

private struct RingDragState {
    // ... existing drag fields ...

    // Latched config snapshot at drag start.
    var latchedFacingMode: RenderGizmoFacingMode
    var latchedTargetJoint: MotionEditorSkeletonGizmoController.GizmoTargetJoint
    var latchedDragMode: MotionEditorSkeletonGizmoController.GizmoDragMode
    var latchedSnapStepDeg: Float
    var latchedFixedSizeEnabled: Bool
    var latchedFixedDiameterPx: Float
}

// Defaults (align with Nier2B viewer), but freeze the interaction config while dragging.
if let st = ringDragState {
    gizmoController.dragMode = st.latchedDragMode
    gizmoController.targetJoint = st.latchedTargetJoint
    gizmoController.facingMode = st.latchedFacingMode
    gizmoController.snapStepDeg = st.latchedSnapStepDeg
    gizmoController.fixedSizeEnabled = st.latchedFixedSizeEnabled
    gizmoController.fixedDiameterPx = st.latchedFixedDiameterPx
} else {
    gizmoController.dragMode = .delta
    gizmoController.targetJoint = .parent
    gizmoController.facingMode = ctx.tools.getGizmoFacingMode()
    gizmoController.snapStepDeg = 15.0
    gizmoController.fixedSizeEnabled = ctx.tools.getGizmoFixedSizeEnabled()
    gizmoController.fixedDiameterPx = ctx.tools.getGizmoFixedDiameterPx()
}
```

拖拽开始时采样（仅展示新增字段部分）：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Func: tick(ctx:) - dragStart
// After: dragStart 时写入 latched 配置快照

ringDragState = RingDragState(
    // ... existing fields ...
    startExtraRot: gizmoController.getExtraLocalRotation(jointIndex: gizmoJoint),

    latchedFacingMode: gizmoController.facingMode,
    latchedTargetJoint: gizmoController.targetJoint,
    latchedDragMode: gizmoController.dragMode,
    latchedSnapStepDeg: gizmoController.snapStepDeg,
    latchedFixedSizeEnabled: gizmoController.fixedSizeEnabled,
    latchedFixedDiameterPx: gizmoController.fixedDiameterPx
)
```

---

## 2) 拖拽期间输入解耦：ring drag 时丢弃 panel slider 事件

### 修改前

`ctx.tools.drainEvents()` 的 slider 事件始终会被处理；如果拖拽环的同时面板仍在发事件，会出现“双通路写姿态”的竞争风险。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Func: tick(ctx:)
// Before: 总是处理 slider 事件

let toolEvents = ctx.tools.drainEvents()
for e in toolEvents {
    switch e {
    case .gizmoSliderBegan(let axis):
        // ...
    case .gizmoSliderChanged(let axis, let valueDeg):
        // ...
    case .gizmoSliderEnded(let axis):
        // ...
    }
}
```

### 修改后

ring drag 期间不处理 slider 事件，并显式清空 `panelDragState`，确保 ring drag 独占姿态编辑通路。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Func: tick(ctx:)
// After: ring drag 时丢弃 slider 事件，避免双通路同时写姿态

let toolEvents = ctx.tools.drainEvents()
if ringDragState == nil {
    for e in toolEvents {
        switch e {
        case .gizmoSliderBegan(let axis):
            // ...
        case .gizmoSliderChanged(let axis, let valueDeg):
            // ...
        case .gizmoSliderEnded(let axis):
            // ...
        }
    }
} else {
    // Drop slider events during ring drag to avoid concurrent pose writes.
    panelDragState = nil
}
```

---

## 3) DEBUG 回归护栏：拖拽期间误用 live-frame API 直接断言

### 修改前

`gizmoAngleAtPointerPx(... jointIndex ...)` 是 live-frame 版本：内部会重算 frame。若拖拽期间误用这个 API，容易把“反馈回路”重新引入。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// Func: gizmoAngleAtPointerPx(positionPxTopLeft:viewportRectPxTopLeft:lens:viewMatrix:modelMatrix:jointIndex:axis:)
// Before: 无防护（拖拽期间也可能被误用）

func gizmoAngleAtPointerPx(
    positionPxTopLeft p: CGPoint,
    viewportRectPxTopLeft vp: CGRect,
    lens: PerspectiveLens,
    viewMatrix: simd_float4x4,
    modelMatrix: simd_float4x4,
    jointIndex: Int,
    axis: GizmoAxis
) -> Float? {
    guard let ray = gizmoRayModel(...) else { return nil }
    guard let frame = gizmoFrameForJoint(jointIndex, viewMatrix: viewMatrix, modelMatrix: modelMatrix) else { return nil }
    return gizmoAngleAtPointer(ray: ray, frame: frame, axis: axis)
}
```

### 修改后

- controller 增加 `debugRingDragActive` 标志位（仅 DEBUG）。\n
- ring drag 期间若有人调用 live-frame API，直接 `assertionFailure(...)`。\n
- runtime 在 dragStart/dragEnd/onFocusLost 维护该标志位。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// Func: gizmoAngleAtPointerPx(...)
// After: DEBUG 回归护栏（ring drag 期间禁止调用 live-frame 版本）

#if DEBUG
/// Runtime may latch drag frame; while active, callers should not use the live-frame API.
var debugRingDragActive: Bool = false
#endif

func gizmoAngleAtPointerPx(
    positionPxTopLeft p: CGPoint,
    viewportRectPxTopLeft vp: CGRect,
    lens: PerspectiveLens,
    viewMatrix: simd_float4x4,
    modelMatrix: simd_float4x4,
    jointIndex: Int,
    axis: GizmoAxis
) -> Float? {
#if DEBUG
    if debugRingDragActive {
        assertionFailure("gizmoAngleAtPointerPx(... jointIndex ...) must not be used during ring drag; use gizmoAngleAtPointerPxUsingLatchedFrame(... frame ...).")
    }
#endif
    guard let ray = gizmoRayModel(...) else { return nil }
    guard let frame = gizmoFrameForJoint(jointIndex, viewMatrix: viewMatrix, modelMatrix: modelMatrix) else { return nil }
    return gizmoAngleAtPointer(ray: ray, frame: frame, axis: axis)
}
```

runtime 侧维护标志位（片段）：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Func: tick(ctx:) / onFocusLost()
// After: 维护 debugRingDragActive 生命周期

// dragStart
gizmoController.debugRingDragActive = true

// dragEnd
gizmoController.debugRingDragActive = false

// onFocusLost
gizmoController.debugRingDragActive = false
```

---

## 4) 角度求解稳健化：ray-plane 求交优先 + 退化拒绝更新

### 修改前

角度使用“ray 到 center 最近点”再投影到平面求 `atan2`。当几何条件退化（近平行/数值不稳定）时更容易产生抖动输入。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// Func: gizmoAngleAtPointer(ray:frame:axis:)
// Before: closest-point 投影方案

let t = max(0, simd_dot(rd, (frame.center - ro)))
let hit = ro + rd * t
let v = hit - frame.center
let vPlane = v - normal * simd_dot(normal, v)
if simd_length_squared(vPlane) < 1e-10 { return nil }
// atan2(...)
```

### 修改后

- 先对 `normal` 做安全归一化。\n
- **优先使用 ray-plane intersection**：若 `abs(dot(rd, normal)) < eps`（近平行）或 `t < 0`，直接返回 `nil`。\n
- 返回 `nil` 的含义是：runtime 的拖拽逻辑本帧不会更新 `prevAngle/accum`，从机制上避免“抖动帧产生反向 delta”。\n
- `atan2` 使用归一化后的 `frame` basis，减少数值漂移。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// Func: gizmoAngleAtPointer(ray:frame:axis:)
// After: ray-plane 求交优先；近平行/奇异点返回 nil（本帧不更新）

@inline(__always)
func safeNormalize(_ v: SIMD3<Float>) -> SIMD3<Float>? {
    let l2 = simd_length_squared(v)
    if l2 < 1e-12 { return nil }
    return v / sqrt(l2)
}

guard let normal = safeNormalize(normalRaw) else { return nil }

let denom = simd_dot(rd, normal)
if abs(denom) < 1e-6 { return nil }          // 近平行：拒绝更新
let t = simd_dot((frame.center - ro), normal) / denom
if t < 0 { return nil }                       // 交点在射线后方：拒绝更新

let hit = ro + rd * t
let v = hit - frame.center
let vPlane = v - normal * simd_dot(normal, v)
if simd_length_squared(vPlane) < 1e-10 { return nil } // 奇异点：拒绝更新

let fx = safeNormalize(frame.x) ?? SIMD3<Float>(1, 0, 0)
let fy = safeNormalize(frame.y) ?? SIMD3<Float>(0, 1, 0)
let fz = safeNormalize(frame.z) ?? SIMD3<Float>(0, 0, 1)
// atan2 使用 fx/fy/fz
```

---

## 验证建议（不依赖肉眼）

- 拖拽环旋转时不应再出现“角度翻转导致的正负 delta 成对出现”的抖动。\n
- 拖拽中途切换 `facingMode/fixedSize` 等配置：拖拽期间应保持一致（latched），松手后才生效。\n
- Debug 下若有人误用 live-frame 角度 API：应触发断言提示，避免回归引入反馈回路。

