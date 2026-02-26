20260226_193051

## 目标

解决“**hover 在编号 A 上，但 pick chosen 却是编号 B**”这类问题的可视化定位困难：

- 让画面直接显示 **系统实际命中的骨骼段（parent→child）** 的屏幕投影高亮（线段 + 端点）。
- 结合 Pick HUD 的像素级数据，让“我点到谁”不再依赖主观判断（牌子遮挡、粗骨骼覆盖、深度遮挡都会误导肉眼）。

## 修改点总览

- `RenderUIBuilder` 新增 2D 线段绘制能力：`addLineSegment(from:to:thickness:color:)`
- `SceneStackGameInstance` 在 hover pick 结果到达时，把 jointIndex 传入 SkeletonViewer scene
- `Nier2BSkeletonViewerScene.buildOverlayUI` 新增“命中骨骼段高亮”绘制逻辑，并在 DebugMenu 增加开关

## 修改 1：UI 叠加层支持绘制 2D 线段

### 修改前

`RenderUIBuilder` 只有矩形、圆和文字，没有“线段”原语；无法在 overlay 上画出骨骼段投影线。

### 修改后

新增 `addLineSegment(...)`：用一个屏幕空间的细长四边形（2 个三角形）来表示线段，支持 thickness。

```diff
// File: GameEngine_Ver_1/Rendering/RenderUIBuilder.swift
// Function: RenderUIBuilder.addLineSegment(from:to:thickness:color:)
@@
+ /// Draw a 2D line segment as a thin quad (screen-space).
+ mutating func addLineSegment(from a: CGPoint, to b: CGPoint, thickness: CGFloat, color: SIMD4<Float>) {
+     // 计算法线并扩展成 quad（p0..p3），写入 RenderUIVertex + indices
+ }
```

## 修改 2：把 hover pick 的 jointIndex 传入 scene（用于高亮）

### 修改前

hover pick 的结果只在 `SceneStackGameInstance` 内部缓存用于 HUD 文本，scene 本身不知道当前 hover 命中的是哪个 joint。

### 修改后

- 消费到 `kind:.hover` 的 pick result 后，调用 `viewer.setHoveredPickJointIndex(pick.jointIndex)`
- 发起新的 hover request 之前先清空 `viewer.setHoveredPickJointIndex(nil)`，避免 miss 时残留旧高亮

```diff
// File: GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift
// Function: tickFrame(ctx:) consume picks + hover request
@@
+ viewer.setHoveredPickJointIndex(pick.jointIndex)
@@
+ viewer.setHoveredPickJointIndex(nil)
+ ctx.requestPick(... kind: .hover)
```

## 修改 3：SkeletonViewer overlay 高亮“命中骨骼段（parent→child）”

### 修改前

只有编号牌子与 Pick HUD 文本，用户看到“牌子 90”但 chosen=91 时，无法确定鼠标像素实际落在哪根骨骼段上。

### 修改后

在 `Nier2BSkeletonViewerScene.buildOverlayUI(ctx:)`：

- 新增 DebugMenu 开关：`高亮命中骨骼段 / Highlight Picked Segment`
- 维护 `debugHoveredPickJointIndex`（hover 命中）以及使用 `debugSelectedSkeletonBone`（click/selected）
- 将命中的 child joint `j` 映射成骨骼段：`parent = jointParents[j]`，高亮 `(parent → j)` 这条段
- 把 parent/child 两端点投影到屏幕，使用 `RenderUIBuilder.addLineSegment` 绘制：
  - hover：青色
  - selected：黄色
  - 同时加黑色阴影线 + 端点圆点增强可见性

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: debugMenuSections()
@@
+ .toggleBool(
+   id: "viewer.nier2b.skeleton.pickSegHighlight",
+   title: "高亮命中骨骼段 / Highlight Picked Segment",
+   ...
+ )
```

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: buildOverlayUI(ctx:)
@@
+ let selected = world.renderables[ownerEntity]?.debugSelectedSkeletonBone
+ let wantsSegmentHighlight = debugHighlightPickedSegment && (debugHoveredPickJointIndex != nil || selected != nil)
+ guard debugShowJointIndices || wantsSegmentHighlight else { return nil }
+
+ if wantsSegmentHighlight {
+   let j = debugHoveredPickJointIndex ?? selected
+   let pIdx = jointParents[j]
+   project(parent), project(child) -> screen points
+   draw shadow line + colored line + endpoint dots
+ }
```

## 使用方法

在 `角色骨架 / Character Skeleton` 场景 DebugMenu 中：

- 打开 `Hover Pick（悬停取样）`
- 打开 `Pick HUD（指针标注）`（可选，但建议开启）
- 打开 `高亮命中骨骼段 / Highlight Picked Segment`

此时，当你 hover 在某个编号附近时，屏幕上会高亮出**实际命中的那根骨骼段**，从而快速判断是否是：编号牌子遮挡、粗骨骼覆盖、或深度遮挡导致的“看起来像点 A 实际命中 B”。 

