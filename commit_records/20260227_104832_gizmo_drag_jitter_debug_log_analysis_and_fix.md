20260227_104832_gizmo_drag_jitter_debug_log_analysis_and_fix

## 背景 / 现象

在拖动 skeleton rotation gizmo 的环旋转骨骼时，骨骼会在“原始位置”和“目标位置”之间抖动（看起来像每帧在两种姿态间来回切换）。

## 目标

- 添加最小但足够的信息日志辅助定位抖动根因（不靠肉眼猜）
- 基于日志做因果分析，明确抖动来自哪里
- 进行根因修复，消除抖动
- 记录修复过程中出现的编译错误及其处理

## 第一步：添加日志（并可控触发，避免刷屏）

### 1) Debug Menu 添加一个 action：打印拖拽日志（120 帧）

- **文件路径**：`GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`
- **函数名**：`debugMenuSections()`
- **修改前**
  - 没有 gizmo 拖拽日志开关
  - 排查只能靠猜测或手动插 `print`（容易忘记删/刷屏）

- **修改后**
  - 增加 debug action：`打印 Gizmo 拖拽日志（120 帧）`
  - 点击后只打印 120 帧，自动停止

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// debugMenuSections(): 增加可控日志 action（并修复 #if DEBUG 插入数组字面量导致的编译问题，见后文）
let debugGizmoNodes: [DebugMenuNode] = {
#if DEBUG
    return [
        .action(
            id: "viewer.nier2b.skeleton.gizmoDragLog",
            title: "打印 Gizmo 拖拽日志（120 帧）/ Dump Gizmo Drag Log (120 frames)",
            run: { [weak self] in
                self?.debugGizmoDragLogRemaining = 120
            }
        ),
    ]
#else
    return []
#endif
}()

return [
    // ... 前置菜单项 ...
]
+ debugGizmoNodes
+ [
    // ... 后续菜单项 ...
]
```

### 2) 拖拽时打印关键变量（角度/增量/目标/已应用/选择关节等）

- **文件路径**：`GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`
- **函数名**：`update(input:viewportRectPxTopLeft:)`

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// update(): 拖拽时输出关键诊断字段（限额 120 帧）
#if DEBUG
if debugGizmoDragLogRemaining > 0 {
    debugGizmoDragLogRemaining -= 1
    let paletteCount = world.ragdolls.jointMatricesModel[ownerEntity]?.count ?? 0
    print("[GizmoDrag] ... angleRad/prev/delta/accum ... target/applied ... paletteCount=\(paletteCount)")
}
#endif
```

日志字段目的：

- `angleRad/prev/delta/accum`：确认角度输入是否连续、是否存在“二值跳变”
- `absWrapped/absCont`：验证抖动是否来自 \(±\pi\) wrap 分支翻转
- `target/applied`：确认是否存在“应用-回滚-再应用”的循环
- `paletteCount`：验证是否每帧 palette 被其它系统清空/覆盖导致姿态来回跳

## 第二步：日志分析（基于真实输出）

从实际日志可观察到：

- `paletteCount=99` 始终稳定：说明 palette 并没有被反复清空/覆盖（至少在该场景/路径下）
- `absWrapped == absCont`：说明当前抖动不是由 \(±\pi\) wrap 翻转造成
- 但 `angleRad` 在两个值之间来回跳（如 `1.123 ↔ 1.025`），并且 `deltaRad` 呈现 ±常量成对出现：
  - 这意味着“同一指针位置附近，角度解在两种状态间切换”，并且这种切换会直接推动姿态在两侧来回跳

据此推断根因更可能是：**角度测量所依赖的 gizmo frame（x/y/z）在拖拽过程中也在变化**（跟随骨骼旋转），形成反馈回路：

1. 用当前 frame 计算 angle
2. 用 angle 旋转关节
3. 下一帧 frame 从“已旋转的关节”再提取，frame 改变
4. angle 解发生切换 → 姿态来回跳（抖动）

## 第三步：根因修复（锁定拖拽期间的 frame）

### 修复策略

在“按下开始拖拽”那一刻捕获 gizmo 的 frame（center/x/y/z/radius），并在整个拖拽期间**使用这个锁定 frame**做 hit-test 和角度计算，避免 frame 跟随被旋转关节一起转。

### 关键改动

- **文件路径**：`GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`

#### 1) 新增 `GizmoFrame`，并把它写入 `GizmoDragState`

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// GizmoDragState: 新增 frame（拖拽开始时锁定）
private struct GizmoFrame {
    var center: SIMD3<Float>
    var x: SIMD3<Float>
    var y: SIMD3<Float>
    var z: SIMD3<Float>
    var radius: Float
}

private struct GizmoDragState {
    var jointIndex: Int
    var axis: GizmoAxis
    var frame: GizmoFrame   // Locked at drag start
    // ...
}
```

#### 2) Start drag：计算 frame + startAngle，并写入 `GizmoDragState(frame: ...)`

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// update(): Press edge 时锁定 frame，并用该 frame 计算 startAngle
if let frame = gizmoFrameForJoint(gizmoJoint) {
    let lockedFrame = GizmoFrame(center: frame.center, x: frame.x, y: frame.y, z: frame.z, radius: frame.radius)
    if let startAngle = gizmoAngleAtPointerPx(pointerPx, viewportRectPxTopLeft: viewportRectPxTopLeft, frame: lockedFrame, axis: axis) {
        gizmoDragState = GizmoDragState(
            jointIndex: gizmoJoint,
            axis: axis,
            frame: lockedFrame,
            startAngleRad: startAngle,
            prevAngleRad: startAngle,
            accumAngleRad: 0,
            appliedSnapAngleRad: 0,
            startExtraRot: startExtra
        )
    }
}
```

#### 3) Dragging：角度计算改为使用 `st.frame`（不再重算 joint frame）

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// update(): Dragging 时使用锁定 frame
if let angle = gizmoAngleAtPointerPx(pointerPx, viewportRectPxTopLeft: viewportRectPxTopLeft, frame: st.frame, axis: st.axis) {
    // ...
}
```

#### 4) 角度/命中测试函数增加以 `frame` 为输入的重载

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// gizmoAngleAtPointerPx(... frame: ...): 允许拖拽期间用锁定 frame 计算角度
private func gizmoAngleAtPointerPx(_ p: CGPoint, viewportRectPxTopLeft vp: CGRect, frame: GizmoFrame, axis: GizmoAxis) -> Float? {
    guard let ray = gizmoRayModel(positionPxTopLeft: p, viewportRectPxTopLeft: vp) else { return nil }
    return gizmoAngleAtPointerPx(p, viewportRectPxTopLeft: vp, ray: ray, frame: frame, axis: axis)
}
```

## 修复过程中遇到的编译错误（以及处理）

### 编译错误 1：`Expected expression in container literal`（数组字面量中插入 `#if DEBUG`）

- **报错**（示例）：
  - `Expected expression in container literal`
  - `#if DEBUG ^`
- **原因**
  - 在 Swift 的数组字面量 `[...]` 中间直接插入 `#if DEBUG`（在某些编译器/版本组合下）会导致解析器认为缺少数组元素表达式。
- **处理**
  - 把 debug 节点先构造为 `debugGizmoNodes: [DebugMenuNode]`，再用数组拼接 `+` 合并回去（见“第一步：添加日志”代码段）。

### 编译错误 2：`Cannot find 'rd' in scope`（拆分重载时漏了解包 `ray.rd`）

- **原因**
  - 新增 `gizmoAngleAtPointerPx(... ray: ...)` 重载后，在函数体里使用了 `rd/ro`，但遗漏 `let ro = ray.ro; let rd = ray.rd`。
- **处理**
  - 在该重载函数开头补齐解包：

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// gizmoAngleAtPointerPx(... ray: ...): 修复 rd/ro 未定义
let ro = ray.ro
let rd = ray.rd
```

## 结果（预期）

拖拽期间 gizmo 的参考 frame 不再随骨骼旋转而改变，反馈回路被切断：

- `angleRad` 不应再出现“无手输入也在两值间交替跳变”
- 骨骼不再在原始/目标姿态间抖动

