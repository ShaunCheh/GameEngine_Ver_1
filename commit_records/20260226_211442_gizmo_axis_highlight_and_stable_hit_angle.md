20260226_211442

## 目标

补齐 gizmo 交互的两个体验缺口：

1) **环 hover/拖动高亮**：让用户明确当前命中/锁定的是 X/Y/Z 哪个轴。\n
2) **命中与角度计算稳定性**：避免射线与环平面近平行时命中/角度计算抖动或失效；让 hover 更稳定、拖动更连续。

## 修改点总览

- 在渲染数据结构中新增 gizmo 高亮状态透传：`hotAxis/activeAxis`
- Renderer 侧根据 `hotAxis/activeAxis` 调整三环颜色强度（高亮/变暗）
- Scene 侧在 `update(...)` 中维护 `hotAxis`（hover）与 `activeAxis`（dragging），并写回到 `RenderableComponent`
- 命中/角度计算从“射线-平面求交”改为“射线到 gizmo center 的最近点投影到环平面”，规避近平行退化

## 修改 1：新增 gizmo 轴高亮数据透传

### 修改前

Renderer 绘制 gizmo 时三环颜色固定（X红/Y绿/Z蓝），Scene 无法让某个轴“高亮/锁定”。

### 修改后

新增 `RenderGizmoAxis`，并在 `RenderableComponent` / `RenderItem` 增加两个字段：

- `debugGizmoHotAxis`: 当前 hover 命中的轴\n
- `debugGizmoActiveAxis`: 当前正在拖动锁定的轴

```diff
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: RenderItem / RenderGizmoAxis
@@
+ enum RenderGizmoAxis: String, Equatable { case x, y, z }
+ var debugGizmoHotAxis: RenderGizmoAxis?
+ var debugGizmoActiveAxis: RenderGizmoAxis?
```

```diff
// File: GameEngine_Ver_1/World/World.swift
// Type: RenderableComponent
@@
+ var debugGizmoHotAxis: RenderGizmoAxis?
+ var debugGizmoActiveAxis: RenderGizmoAxis?
```

并在 `RenderGatherSystem` 里把字段从 World 透传到 RenderItem：

```diff
// File: GameEngine_Ver_1/Systems/RenderGatherSystem.swift
// Function: gatherRenderItems(from:)
@@
+ debugGizmoHotAxis: r.debugGizmoHotAxis,
+ debugGizmoActiveAxis: r.debugGizmoActiveAxis
```

## 修改 2：Renderer 根据 hot/active axis 高亮 gizmo 环

### 修改前

`makeSkeletonRotationGizmoLineVertices(...)` 只按固定颜色绘制三环。

### 修改后

函数签名增加 `hotAxis/activeAxis`，并按规则调整颜色：

- **activeAxis 存在**：active 轴提亮，其它轴直接变暗\n
- **hotAxis 存在**：hot 轴稍微提亮，其它轴略微变暗\n
- 都不存在：保持默认颜色

```diff
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: makeSkeletonRotationGizmoLineVertices(...)
@@
- jointIndex: Int
+ jointIndex: Int, hotAxis: RenderGizmoAxis?, activeAxis: RenderGizmoAxis?
@@
+ func colorFor(...) -> SIMD3<Float> { ... }
+ let colX = colorFor(.x, base: ...)
+ let colY = colorFor(.y, base: ...)
+ let colZ = colorFor(.z, base: ...)
```

并在 gizmo 绘制入口把 `RenderItem.debugGizmoHotAxis/debugGizmoActiveAxis` 传入（main pass 与 overlay pass 各一处）。

## 修改 3：Scene 维护 hover/active axis 并写回 RenderableComponent

### 修改前

拖动过程中无法可视化“锁定轴”，hover 也没有高亮反馈。

### 修改后

在 `Nier2BSkeletonViewerScene.update(...)`：

- **拖动中**：持续写入 `activeAxis`（锁定）\n
- **非拖动**：根据鼠标位置更新 `hotAxis`（hover）\n
- **松开**：清除 `activeAxis`，保留/更新 `hotAxis`

写回通过一个统一函数：

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: writeGizmoAxisHighlight(hot:active:)
@@
+ r.debugGizmoHotAxis = ...
+ r.debugGizmoActiveAxis = ...
```

## 修改 4：命中与角度计算稳定化（规避近平行退化）

### 修改前

`gizmoHitTestAxis` / `gizmoAngleAtPointerPx` 使用“射线与环平面求交”：\n
当射线与平面近平行（`denom≈0`）时会返回 `nil`，造成 hover 抖动/拖动中断。

### 修改后

改为：

1) 取射线上离 gizmo center 最近点：\n
   \( t = max(0, dot(rd, (center - ro))) \)\n
2) 以该点为近似 hit 点，投影到环平面后计算半径/角度

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Functions: gizmoHitTestAxis / gizmoAngleAtPointerPx
@@
- // ray-plane intersection with denom check
+ // closest point on ray to center, then project into ring plane
+ let t = max(0, dot(rd, center-ro))
```

## 结果

- 现在鼠标 hover 到某环，会看到该环高亮反馈。\n
- 拖动过程中锁定轴会明显高亮，其它环变暗。\n
- 命中与角度计算在近平行视角下更稳定，拖动不再因为 denom≈0 而偶发失效。

