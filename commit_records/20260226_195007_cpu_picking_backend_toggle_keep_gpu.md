20260226_195007

## 目标

在现有 **GPU picking**（离屏 ID buffer + readback）不删除的前提下，新增 **CPU picking** 并做成可切换选项，用于排查/规避“鼠标在某个骨骼范围内但总命中相邻骨骼”的问题。

要求：

- 保留 GPU picking 代码路径（不破坏现有 gizmo / HUD / 高亮段逻辑）。
- CPU picking 与 GPU picking 的命中语义一致：**以 child jointIndex 表示骨骼段（parent→child）**。

## 修改点总览

- `Nier2BSkeletonViewerScene` 增加 DebugMenu 选项：`Picking 后端 / Pick Backend`（GPU/CPU）
- `Nier2BSkeletonViewerScene` 实现 CPU picking：屏幕像素 → MODEL space 射线 → 射线-骨骼段胶囊体命中
- `SceneStackGameInstance` 根据后端分流：\n  - GPU：继续走 `ctx.requestPick(...)` → Renderer readback\n  - CPU：不发 GPU request，直接调用 scene 的 `cpuPickJointIndex(...)` 写回 hovered/selected\n- CPU 模式下忽略 GPU readback 结果，避免“旧 GPU 结果”串入 scene 状态

## 修改 1：新增后端切换选项（DebugMenu）

### 修改前

骨骼选择只有 GPU picking 一条路径，无法快速对比/验证命中算法。

### 修改后

在 `Nier2BSkeletonViewerScene` 增加：

- `enum DebugPickBackend { gpu, cpu }`
- DebugMenu `.selectOne`：\n  - `GPU (ID buffer)`\n  - `CPU (ray test)`

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: debugMenuSections()
@@
+ .selectOne(
+   id: "viewer.nier2b.skeleton.pickBackend",
+   title: "Picking 后端 / Pick Backend",
+   options: [ "gpu", "cpu" ],
+   get/set: debugPickBackend
+ )
```

## 修改 2：CPU picking（射线-骨骼段胶囊体）

### 核心思路

- 从屏幕像素（top-left）构造 NDC：\n  - `xNdc = 2*u - 1`\n  - `yNdc = 1 - 2*v`\n  - 采用 Metal 深度范围 \(z \\in [0,1]\)：near=0、far=1\n- 使用 `invMVP = inverse(P * V * M)` 反投影 near/far 两点，得到 MODEL 空间射线 `ro, rd`\n- 遍历骨骼段 `parent→child`，把每段视为 **胶囊体**（半径与 GPU picking 一致），用“射线-线段最近点”计算最小距离\n- 命中条件：`dist^2 <= radius^2`，取最小 `t` 的命中段返回 **child jointIndex**（与 GPU 语义对齐）

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: cpuPickJointIndex(positionPxTopLeft:viewportRectPxTopLeft:)
@@
+ // 1) load/cached skeleton debug data (bind positions + rest pose matrices)
+ // 2) build invMVP and unproject (near z=0, far z=1) to MODEL space ray
+ // 3) ray vs capsule (segment) test, return best child index
```

## 修改 3：按后端分流（SceneStackGameInstance）

### 修改前

点击/悬停统一发起 GPU request：`ctx.requestPick(...)`，并消费 `takeLatestPickResults()` 的结果写回 viewer。

### 修改后

在 `SceneStackGameInstance.tickFrame(ctx:)`：

- **消费 GPU 结果时**：只有当 `viewer.debugPickBackend == .gpu` 才应用（CPU 模式直接忽略）\n- **click 触发时**：\n  - GPU：保持原逻辑（清空 selection + requestPick）\n  - CPU：直接 `viewer.cpuPickJointIndex(...)` 并 `setSelectedSkeletonBone(j)`\n- **hover 触发时**：\n  - GPU：保持原逻辑（requestPick(kind:.hover)）\n  - CPU：直接 `cpuPickJointIndex` 并 `setHoveredPickJointIndex(j)`\n
```diff
// File: GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift
// Function: tickFrame(ctx:)
@@
+ if viewer.debugPickBackend == .gpu { apply gpu results } else { ignore }
@@
+ switch viewer.debugPickBackend { case .gpu: requestPick ... case .cpu: cpuPickJointIndex ... }
```

## 使用方法

进入 `角色骨架 / Character Skeleton` 场景 DebugMenu：

1. `Picking 后端 / Pick Backend` 选择 `CPU (ray test)` 或 `GPU (ID buffer)`\n2. 若要实时观察命中变化，打开 `Hover Pick（悬停取样）`\n3. 可配合 `高亮命中骨骼段 / Highlight Picked Segment` 与 `Pick HUD（指针标注）` 对比两种后端的命中差异

