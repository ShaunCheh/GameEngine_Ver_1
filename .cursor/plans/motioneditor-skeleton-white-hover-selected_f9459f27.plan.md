---
name: motioneditor-skeleton-white-hover-selected
overview: 在 MotionEditor 中把骨骼从“绿色粗圆柱”改为“更细的 3D 白色骨骼 + 端点球”，并加入 hover（偏蓝）/selected（偏黄）状态指示；hover 使用 CPU picking，选择最近骨骼段（考虑骨骼遮挡，不考虑模型遮挡）。
todos:
  - id: toolstate-skeleton-style-toggle
    content: 在 `MotionEditorToolState` 增加骨骼样式枚举（Legacy vs White+Spheres）与 observer/get/set，并在 iOS/macOS 面板增加切换控件双向绑定。
    status: pending
  - id: add-style-rods-spheres
    content: 给 `RenderDebugSkeletonStyle` 增加 `.rods3DJointSpheres(...)` 并补齐所有 switch 分支。
    status: pending
  - id: renderitem-hover-colors
    content: 扩展 `RenderItem`：hovered joint index + base/hover/selected 三色字段（默认不影响现有 scene）。
    status: completed
  - id: renderer-colored-rods
    content: 实现按 segment 着色的 `makeSkeletonRodTriangleVerticesColored`，并在 skeleton debug draw 中使用。
    status: pending
  - id: renderer-joint-spheres
    content: 实现 joint spheres（lat-long）三角形生成，并在 `.rods3DJointSpheres` 中叠加绘制。
    status: pending
  - id: motioneditor-hover-pick
    content: 在 `MotionEditorPhase1Runtime.tick` 增加 hover CPU picking，维护 `hoveredChildJointIndex`（最近命中）。命中几何必须随骨骼样式切换，并在 White 样式下支持 rods + 两端球共同命中。
    status: pending
  - id: motioneditor-click-pick-style
    content: 让 click pick 也使用与 hover 相同的“随样式切换”的命中几何（White 样式 rods + 两端球），避免 WYSIWYG 不一致。
    status: pending
  - id: motioneditor-style-switch
    content: 在 `MotionEditorPhase1Runtime` 每帧从 ToolState 读取骨骼样式开关：Legacy(现有绿 rods3D) vs White(细白 rods+spheres)；同时写入 hovered/selected 颜色与 RenderItem 字段。
    status: pending
  - id: sanity-lints
    content: 对修改文件跑 `ReadLints`，修掉新增问题。
    status: completed
isProject: false
---

# MotionEditor 骨骼样式（方案二：3D 细白 + 端点球 + hover/selected）

## 目标行为

- **默认**：3D 骨骼（rods）改为更细、颜色为白色；每段骨骼两端显示球（joint sphere）。
- **hover 命中**：该骨骼段（parent->child）变为偏蓝（同时端点球也变色）。
- **selected**：该骨骼段变为偏黄（优先级高于 hover）。
- **命中随样式切换（WYSIWYG）**：hover/click 的命中几何必须与当前显示一致；White 样式下 **圆柱段 + 两端球** 都可命中。
- **遮挡规则**：
  - 不考虑模型遮挡（与现有 CPU picking 一致）
  - 但要考虑骨骼遮挡：hover 取 ray 方向上最近命中的骨骼段（A1 已按最小 t 选中）。

## 方案核心

- 继续用 `RenderItem.debugDrawSkeleton` 的 3D debug skeleton 通道。
- 增加一个 **面板样式开关**：允许在 MotionEditor 内切换骨骼显示风格（Legacy vs White+Spheres），便于对比与回退。
- 在 `RenderItem` 中新增“hover/selected 颜色配置 + hovered joint index”等字段。
- 在 `Renderer` 的骨骼生成函数中按 segment 的 child joint index 选择颜色，并额外生成 joint spheres。
- MotionEditor runtime 每帧（非拖拽/非面板操作时）做一次 **CPU hover picking**，把 `hoveredChildJointIndex` 写入 `RenderItem`。

## 需要改动的文件与要点

### 0) MotionEditor panel 增加“骨骼样式切换”开关（ToolState 驱动）

文件：

- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift`

改动要点：

- ToolState 新增枚举（示例）：
  - `enum MotionEditorSkeletonStyleMode { case legacyGreenRods, whiteRodsWithSpheres }`
- 增加状态与 observer：
  - `get/setSkeletonStyleMode(...)`
  - `onSkeletonStyleModeChanged`
- 面板增加控件：
  - iOS：`UISegmentedControl(["Legacy","White"])` 或开关（推荐 segmented，语义更明确）
  - macOS：`NSSegmentedControl` 或 checkbox（推荐 segmented）
- runtime 每帧读取该状态决定输出哪种 `debugSkeletonStyle` 与颜色策略（见第 4 节）。

### 1) 扩展 `RenderDebugSkeletonStyle`

文件：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`

- 在 `enum RenderDebugSkeletonStyle` 增加新 case（示例）：
  - `.rods3DJointSpheres(radiusModel: Float, rodSides: Int, sphereSlices: Int, sphereStacks: Int)`
- `Renderer` 两处 skeleton debug 绘制（main pass + overlay pass）都要在 switch 中处理这个新 case。

### 2) 扩展 `RenderItem` 以携带 hover/selected 状态与颜色

文件：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`

- 给 `struct RenderItem` 增加字段（提供默认值，避免影响现有 scene）：
  - `debugHoveredSkeletonBone: Int? = nil`
  - `debugSkeletonBaseColor: SIMD3<Float> = SIMD3<Float>(0,1,0)`（保持其它地方默认还是绿色）
  - `debugSkeletonHoverColor: SIMD3<Float> = SIMD3<Float>(0.10,0.80,1.0)`
  - `debugSkeletonSelectedColor: SIMD3<Float> = SIMD3<Float>(1.0,0.92,0.10)`

### 3) Renderer：按 segment/joint 着色，并生成 joint spheres

文件：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`

- 新增/改造骨骼几何生成 helper：
  - `makeSkeletonRodTriangleVerticesColored(...)`：对每个 child joint index `i` 选择颜色（selected > hover > base），并生成圆柱三角形。
  - `makeSkeletonJointSphereTriangleVertices(...)`：对每个 joint 生成球面三角形（lat-long），颜色按是否属于 selected/hover segment 决定（selected > hover > base）。
- 在 `.rods3DJointSpheres` 分支中：
  - 先生成 rod triangles（半径用 `radiusModel`，端面 cap 可不画或保留；建议不画 cap 由球覆盖）
  - 再生成 joint spheres（球半径建议 = `radiusModel * 1.2` 或直接等于 `radiusModel`）
- 确保使用当前 pose：沿用现有 `jointMatricesModel` 对 bind joint positions 的变换路径。

### 4) MotionEditor runtime：增加 hover 计算与 RenderItem 写入

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

- 增加状态：`hoveredChildJointIndex: Int?`
- 每帧更新 hover（条件：有 pointer、未在 ringDragState/panelDragState 中、且不在 suppressPickOneFrame）：
  - 调用 `gizmoController.cpuPickJointIndexDetailed(...)`（使用当前工具的 pickingStrategy，返回 hit 即 hover）
  - **命中区域随样式切换**：
    - Legacy：沿用现有 rods3D 的命中（可保留旧半径或稍调小）
    - White：命中几何包含 **圆柱段 + 两端球**，并与渲染半径一致（建议 rodsRadiusModel≈0.012；sphereRadiusModel≈rodsRadiusModel*1.2）
  - hover 与 click 必须共用同一套 pick 配置（样式 -> pickGeometry），避免“看起来变细但仍按旧粗半径命中”的错觉。
- 构建 `RenderItem` 时：
  - 根据 ToolState 的 `SkeletonStyleMode` 切换：
    - `legacyGreenRods`：保持当前 `.rods3D(...)`（半径可保留旧值）+ baseColor=绿（不启用端点球）
    - `whiteRodsWithSpheres`：使用 `.rods3DJointSpheres(...)` + baseColor=白 + hover/selected 蓝/黄
  - 写入 `debugHoveredSkeletonBone = hoveredChildJointIndex`
  - 现有 `debugSelectedSkeletonBone` 继续用于 selected。

### 5) MotionEditor 的“点击选中”与 hover 共存规则

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

- 保持 click pick 的逻辑不变（press edge 时选中）。
- hover 只用于视觉指示，不改变 selection。
- 颜色优先级：selected > hover > base。

## 验收点

- 骨骼常态为细白 rods，端点球可见，整体不再“粗大挡模型”。
- 鼠标在骨骼段上移动：段与端点球变蓝；移开恢复白。
- 点击选中：段与端点球变黄；继续 hover 其它段时黄不被蓝覆盖。
- 多骨骼重叠处：hover 指示随最近段切换（骨骼遮挡生效）。

