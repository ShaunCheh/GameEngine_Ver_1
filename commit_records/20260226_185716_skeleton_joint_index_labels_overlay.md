20260226_185716

## 目标

在骨架查看场景里，**在每个骨骼（joint）位置上显示编号**，用于直观定位 GPU picking 命中的 jointIndex。

约束：

- 仅作为 Debug 功能，通过 DebugMenu 开关控制。
- 不依赖修改渲染管线，使用现有 UI overlay（`RenderUIBuilder` + `CoreTextFontAtlas`）绘制文本。

## 修改点总览

- **新增 DebugMenu 开关**：`显示骨骼编号 / Show Bone Indices`
- **在 Scene overlay 阶段做投影绘制**：把 joint 的 3D 位置投影到屏幕像素坐标，绘制编号文本。
- **补齐 overlay 需要的 viewport 信息**：`SceneOverlayUIContext` 增加 `mainViewportRectPxTopLeft`，让投影能落在正确的 viewport。

## 修改 1：为 overlay 提供 main viewport 矩形

### 修改前

`SceneOverlayUIContext` 没有提供 main viewport 的像素矩形，scene 的 `buildOverlayUI` 无法知道“把 3D 投影到哪块屏幕区域”。

### 修改后

在 `SceneOverlayUIContext` 增加 `mainViewportRectPxTopLeft`，并在 `SceneStackGameInstance` 构造 overlay ctx 时传入。

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/GameScene.swift
// Type: SceneOverlayUIContext
@@
 struct SceneOverlayUIContext {
     let display: PresentationSystem.DisplayState
     let windowSizePx: CGSize
+    /// Main viewport rect in window pixel coordinates (origin: top-left).
+    /// Used for projecting 3D points into the correct screen-space region.
+    let mainViewportRectPxTopLeft: CGRect
     let rawInput: InputSystem.InputSnapshot
 }
```

```diff
// File: GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift
// Function: tickFrame(ctx:) -> makeOverlayCtx()
@@
 SceneOverlayUIContext(
     display: display,
     windowSizePx: windowSizePx,
+    mainViewportRectPxTopLeft: mainViewportRectPx,
     rawInput: rawInput,
     ...
 )
```

## 修改 2：SkeletonViewer 场景绘制 joint 编号（投影到屏幕）

### 修改前

`Nier2BSkeletonViewerScene` 没有实现 `buildOverlayUI`，也没有任何“joint 编号”可视化。

### 修改后

1. 在 DebugMenu 增加开关 `显示骨骼编号 / Show Bone Indices`
2. 实现 `buildOverlayUI(ctx:)`：
   - 通过 `GltfSkeletonDebugLoader` 加载并缓存骨架数据（`SkeletonDebugData`）
   - 计算 \(MVP = P * V * M\)
   - 取每个 joint 的 MODEL 空间位置（bindPos），并在可用时应用 rest-pose joint matrix（与 Renderer picking 路径一致）
   - 投影到 NDC，再映射到 `mainViewportRectPxTopLeft`
   - 使用 `RenderUIBuilder` 绘制：半透明底 + 居中文本（编号）

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: debugMenuSections()
@@
+ .toggleBool(
+   id: "viewer.nier2b.skeleton.jointIndices",
+   title: "显示骨骼编号 / Show Bone Indices",
+   get: { self.debugShowJointIndices },
+   set: { self.debugShowJointIndices = $0 }
+ )
```

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: buildOverlayUI(ctx:)
@@
+ guard debugShowJointIndices else { return nil }
+ // 1) load/cached skeleton debug data
+ // 2) compute MVP from lens + orbit camera + model matrix
+ // 3) project each joint to screen px in main viewport
+ // 4) draw index label with RenderUIBuilder
```

### 性能注意（实现里已经处理）

- 文本测量 `fontAtlas.measure(text:)` 是有成本的，因此实现里按 `display.scale` 缓存了每个编号字符串的 `CGSize`，避免每帧重复测量。

## 使用方法

1. 进入 `角色骨架 / Character Skeleton` 场景
2. 打开 DebugMenu
3. 勾选 **`显示骨骼编号 / Show Bone Indices`**

启用后，每个 joint 会在屏幕上显示其 `jointIndex` 编号（用于对照 Pick HUD / gizmo 选择结果）。

