20260227_181153_opt_unify_gizmo_highlight_write_and_remove_debug_logs

## 需求

进一步优化 gizmo 面板 hover 高亮的实现：

- 消除同一帧内 `hot=nil` 与 `hot=z` 反复覆盖写入造成的抖动/冗余写
- 同时移除刚刚为了定位加入的调试日志（Scene + Renderer）

## 修改前 / 修改后（如实说明）

- **修改前**
  - 高亮写入分散在多处，且存在覆盖链路：
    - `buildOverlayUI(...)`（面板 hover/active）会直接调用 `writeGizmoAxisHighlight(...)`
    - `update(...)`（macOS 环 hover 状态机）在 pointer 位于面板上时会落入“清空 hot”的路径，写入 `hot=nil`
    - 之后又通过 `panelApply` 再写回 `hot=z`
  - 结果：同一帧内多次写入 `world.renderables[ownerEntity].debugGizmoHotAxis/debugGizmoActiveAxis`，容易出现 `nil↔hot` 反复覆盖，造成不必要的状态抖动与日志噪声。
  - 为定位问题，额外加了多处 `print`（Scene: panelUI/panelApply/worldWrite，Renderer: gizmo pass 输出 hot/active）。

- **修改后**
  - 将高亮写入收敛为**一次权威写入**（在 `update(...)` 末尾统一写入）：\n
    - `buildOverlayUI(...)` 只计算并缓存面板意图 `gizmoPanelHotAxis/gizmoPanelActiveAxis`，不再直接写 world 高亮。\n
    - `update(...)` 末尾根据优先级（面板拖动 > 面板 hover > 环拖动 > 环 hover）计算 `desired(hot, active)`，并仅调用一次 `writeGizmoAxisHighlight(hot:active:)`。\n
    - 同时同步 `gizmoHotAxis = desired.hot`，保证本地状态与 world 状态一致。\n
  - 移除为定位添加的调试日志与 debug 状态字段（Scene + Renderer），保持输出干净。

## 关键改动（代码）

### 1) Scene：面板只产出意图，不直接写 world

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// buildOverlayUI(...): 只缓存面板 hover/active 意图，供 update(...) 统一写入
gizmoPanelActiveAxis = panelActiveAxis
gizmoPanelHotAxis = panelHotAxis
// 不再在这里调用 writeGizmoAxisHighlight(...)
```

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// startPanelDrag(axis:): 面板拖动开始不再直接写高亮，由 update(...) 统一处理
gizmoPanelDragState = GizmoPanelDragState(
    jointIndex: gizmoJoint,
    axis: axis,
    axisLocal: axisLocal,
    startExtraRot: startExtra,
    appliedAngleRad: 0
)
// 不再在这里调用 writeGizmoAxisHighlight(...)
```

### 2) Scene：`update(...)` 末尾统一一次写入（权威路径）

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// update(...): Unified gizmo highlight（单一写入点）
let desired: (hot: GizmoAxis?, active: GizmoAxis?) = {
    if let st = gizmoPanelDragState {
        return (hot: nil, active: st.axis)
    }
    if input.hasPointerPositionPx, gizmoPanelRectPxTopLeft.contains(input.pointerPositionPx) {
        if let a = gizmoPanelActiveAxis { return (hot: nil, active: a) }
        if let h = gizmoPanelHotAxis { return (hot: h, active: nil) }
        return (hot: nil, active: nil)
    }
    if let st = gizmoDragState { return (hot: nil, active: st.axis) }
    return (hot: gizmoHotAxis, active: nil)
}()

gizmoHotAxis = desired.hot
writeGizmoAxisHighlight(hot: desired.hot, active: desired.active)
```

### 3) 移除刚刚为定位添加的日志

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// 移除：panelUI/panelApply/worldWrite 的 print 以及对应的 debug 状态字段
```

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// 恢复 gizmo pass 的 debug print：不再额外打印 hot/active
print(\"[Gizmo] mainpass enter mesh=... selectedJoint=... verts=...\")
print(\"[Gizmo] overlaypass enter mesh=... selectedJoint=... verts=...\")
```

