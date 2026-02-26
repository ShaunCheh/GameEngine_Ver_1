---
name: OctahedralBoneDebug
overview: 合并 glb 骨架+蒙皮数据加载（一次 parse 拿到 parents/pos/bindGlobal/invBind），在渲染器中新增 Blender Octahedral（双棱锥）骨骼样式，并扩展 DebugMenu 支持枚举/单选以在菜单中切换骨骼显示样式（保留现有粗骨骼 rods3D 选项）。
todos:
  - id: gltf-skeleton-debug-loader
    content: 新增统一 loader：`GltfSkeletonDebugLoader` 一次解析 glb 输出 SkeletonDebugData（parents/pos/bindGlobal/invBind/restPose）。
    status: pending
  - id: renderer-octahedral-style
    content: 在 `Renderer` 中新增 `RenderDebugSkeletonStyle.octahedral3D`，并接入主 pass + overlay solids pass；替换 skeleton/skin 缓存为统一 debug cache。
    status: pending
  - id: debugmenu-selectone
    content: 扩展 DebugMenu：新增 `DebugMenuNode.selectOne` + renderer 支持导航与选项渲染（带当前选中标识）。
    status: pending
  - id: scene-menu-wiring
    content: 在 `Nier2BSkeletonViewerScene` 与 `Nier2BScene` 的 debug menu 中加入“骨骼样式”单选，包含 Lines/Rods3D/Octahedral，并保留现有粗骨骼作为选项。
    status: pending
  - id: verify-typecheck-runtime
    content: 完成 macOS+iOS simulator typecheck，并在运行时验证样式切换与 overlay 自遮挡表现。
    status: pending
isProject: false
---

# 方案C+M3：glb 骨架朝向读取 + Octahedral bone + 菜单枚举单选

## 目标

- **从 `.glb` 读出关节的朝向信息**（bind pose 的 joint global basis，必要时可在 current pose 下重建），用于稳定的 “Octahedral bone（双棱锥）” 显示。
- **方案 C（根因）**：在渲染侧把 “骨架线数据（parents/positions）” 和 “skinning 数据（inverseBind/restPose）” 合并成一次 glb 解析/读取，避免同一资源被重复 `Data(contentsOf:) + GlbParser.parse + JSONDecoder.decode`。
- **方案 M3**：扩展 DebugMenu 为一等的 “枚举/单选” 节点，替代当前靠多个 toggle 组合的做法。
- **菜单里新增骨骼显示栏目**：在当前场景的 DebugMenu section 中提供 **样式选择**（Lines / Rods3D / Octahedral），并保留现有粗骨骼（`rods3D`）作为一个选项。

## 不做/暂不覆盖

- 暂不把 `RagdollPoseSystem` / `LocomotionAnimationSystem` 等系统的 glb 读取也合并（它们当前各自缓存，涉及范围更大）。本计划先把“渲染器路径”的重复解析根因解决掉；后续可再把 runtime 系统逐步迁移到同一份 loader。

## 关键现状（便于对照落点）

- **当前骨架 debug 数据缺少朝向**：`GltfSkeletonLoader.SkeletonLines` 只有 `jointParents/jointPositionsModel`（无 basis/roll）。见 `[GameEngine_Ver_1/Gltf/GltfSkeletonLoader.swift](GameEngine_Ver_1/Gltf/GltfSkeletonLoader.swift)`。
- **渲染器当前 skeleton style**：`RenderDebugSkeletonStyle` 只有 `.lines/.rods3D`，并且 overlay solids pass 仅针对 `.rods3D`。见 `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`。
- **DebugMenu 目前无枚举/单选**：`DebugMenuNode` 只有 `.page/.action/.toggleBool`。见 `[GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuModel.swift](GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuModel.swift)`。

## 设计要点（方案 C：一次 glb 解析拿齐）

### 统一数据结构（新增）

在新文件 `[GameEngine_Ver_1/Gltf/GltfSkeletonDebugLoader.swift](GameEngine_Ver_1/Gltf/GltfSkeletonDebugLoader.swift)` 定义：

- `struct SkeletonDebugData`
  - `jointNodes: [Int]`
  - `jointParents: [Int]`
  - `jointBindPositionsModel: [SIMD3<Float>]`（bind/global 的 translation）
  - `jointBindGlobalsModel: [simd_float4x4]`（bind/global full matrix，用于提取 basis）
  - `inverseBindMatrices: [simd_float4x4]`（从 BIN accessor 读出）
  - `jointMatricesRestPose: [simd_float4x4]`（`jointBindGlobal * inverseBind`，供 `.restPose` skinning / skeleton debug 复用）

### Loader 行为（新增）

`static func loadSkeletonDebugDataFromGlb(resourceName:) -> SkeletonDebugData?`

- **读取与解析**
  - `Bundle.main.url(forResource:..., withExtension:"glb")` + fallback `subdirectory: "GameEngine_Ver_1"`（保持与现有 loader 一致）
  - `Data(contentsOf:)` → `GlbParser.parse`（拿到 `json` + `bin`）
  - `JSONDecoder().decode(MinRoot.self, from: glb.json)`：包含 nodes/skins/accessors/bufferViews
- **节点图**
  - 从 `nodes[].children` 构建 `nodeParent[]`
  - 计算 `localMatrix`（复用现有 TRS/matrix 逻辑）
  - memoize 计算 `globalMatrix`（bind pose）
- **joint 空间映射**
  - `jointNodes = skins[0].joints`
  - `nodeToJoint` map
  - `jointParents[j]`：向上爬到最近的 joint ancestor（与 `GltfSkeletonLoader` 相同规则）
- **bind pose 数据**
  - `jointBindGlobalsModel[j] = global[jointNodes[j]]`
  - `jointBindPositionsModel[j] = translation(jointBindGlobalsModel[j])`
- **inverseBind 读取（BIN）**
  - 读取 `skins[0].inverseBindMatrices` 对应 accessor（FLOAT + MAT4）
  - 使用 `bufferViews[].byteOffset/byteStride` 与 accessor `byteOffset` 读出列主序矩阵（复用 `GltfSkinningLoader.readMat4FloatAccessor` 逻辑）
- **rest pose palette**
  - `jointMatricesRestPose[j] = jointBindGlobalsModel[j] * inverseBindMatrices[j]`

> 结果：Renderer 只需要调用这一个 loader，就能同时得到 skeleton parents/positions、bind basis、inverseBind、restPose palette。

## 渲染侧改动（新增 Octahedral + 使用统一 loader）

目标文件：`[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`

### 1) 扩展骨架样式枚举

- 在 `enum RenderDebugSkeletonStyle` 增加：
  - `case octahedral3D(radiusModel: Float)`
- 同步影响：`World.RenderableComponent` 默认值仍为 `.lines`，但所有 `switch item.debugSkeletonStyle` 必须补齐新 case。

### 2) 合并缓存：用 SkeletonDebugData 替代 skeletonCache + restPoseJointMatricesCache

- 新增 `private var skeletonDebugCache: [String: GltfSkeletonDebugLoader.SkeletonDebugData] = [:]`（按 glb name 缓存）
- 新增 `getOrLoadSkeletonDebugData(_ resource: RenderMeshResource) -> SkeletonDebugData?`
- 重写 `getOrLoadRestPoseJointMatrices(_ resource:)`：直接从 `SkeletonDebugData.jointMatricesRestPose` 返回（fallback 仍提供 identity palette）。

### 3) Octahedral bone 顶点生成（新增）

新增函数（放在 `Renderer` 私有静态方法区域，与 `makeSkeletonRodTriangleVertices` 并列）：

- `makeSkeletonOctahedralTriangleVertices(   skel: SkeletonDebugData,   color: SIMD3<Float>,   jointMatricesModel: [simd_float4x4]?,   radiusModel: Float ) -> [VertexPCN]`

核心算法：对每条父子 joint（`p -> i`）

- **位置**
  - bind：用 `jointBindPositionsModel`
  - current：沿用现有逻辑 `p_current = jointMatrix[j] * p_bind`（用于 apex / 中点）
- **朝向/roll（关键）**
  - bind：从 `jointBindGlobalsModel[j]` 提取 basis（列向量 x/y/z），做一次正交归一化（Gram-Schmidt）
  - current：先重建 `jointGlobalCurrent = jointMatrix[j] * inverse(inverseBind[j])`，再提取 basis
  - 对 bone 轴 `w = normalize(b - a)`，选一个参考轴（优先 xAxis，其次 yAxis）投影到 `w` 的垂直平面得到 `u`，`v = cross(w, u)`
- **几何**
  - 中点 `m = (a + b) / 2`
  - 底面正方形 4 点：`m ± (u+v)*k`、`m ± (u-v)*k`，其中 `k = radius / sqrt(2)`
  - 三角面：上锥 4 + 下锥 4，共 8 个三角形（为 lit pipeline 计算 face normal，保持 outward）

### 4) 绘制路径接入 + overlay solids pass 扩展

- 主 pass 的 per-item skeleton debug：
  - `.lines`：保持现有（但 `skel` 改为 SkeletonDebugData 输出的 parents/bindPos）
  - `.rods3D`：保持现有
  - `.octahedral3D`：走 `pipelineLit`（和 rods 一样）
- overlay solids pass 触发条件：
  - 当前仅检查 `.rods3D`，需扩展到 `.octahedral3D`（只要是 3D solid skeleton）
  - 建议把变量/注释从 `wantsOverlaySkeletonRods` 泛化为 `wantsOverlaySkeletonSolids`
- overlay solids pass 绘制：
  - 新增对 `.octahedral3D` 的绘制分支（同 rods：`pipelineLit1x + depthStateOverlaySolids`）

## DebugMenu 改动（方案 M3：枚举/单选）

目标文件：

- `[GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuModel.swift](GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuModel.swift)`
- `[GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuRenderer.swift](GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuRenderer.swift)`

### 1) 新增模型节点

- 增加 `struct DebugMenuOption { let id: String; let title: String }`
- `enum DebugMenuNode` 增加：
  - `case selectOne(id: String, title: String, options: [DebugMenuOption], get: () -> String, set: (String) -> Void)`

### 2) Renderer 支持导航与渲染

- 在 `renderContents`：
  - `selectOne` 在父页面里表现为一个“可进入”的条目（类似 `.page`），显示当前选中值（例如：`骨骼样式：Octahedral`）。点击后 `state.push(id)`。
- 在 `resolveContext/findPage`：
  - 让 `findPage` 同时识别 `.page` 与 `.selectOne`。
  - 进入 `.selectOne` 时，动态生成 children：每个 option 生成一个 `.action` 节点；title 前缀使用 `✓/`   表示当前选中。

> 这样无需改 `ImmediateUI`（它没有圆角/圆形 primitive），但 DebugMenu 层拥有一等“单选枚举”能力。

## 菜单/场景接入（骨骼显示栏目）

### 1) Skeleton Viewer Scene

文件：`[GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)`

- 把当前 `骨棒模式 / Bone Rods` 的 `.toggleBool` 替换为 `.selectOne`：
  - options：`Lines` / `Rods3D(粗骨骼)` / `Octahedral(双棱锥)`
  - `get`：从 `world.renderables[owner].debugSkeletonStyle` 映射为字符串 id
  - `set`：写回对应 style（`lines` / `rods3D(...)` / `octahedral3D(radiusModel: ...)`）

### 2) Main World Scene（可在主世界直接切换）

文件：`[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`

- 在 `debugMenuRenderNodes()` 中新增 “骨骼样式 / Skeleton Style” 的 `.selectOne`（与 viewer scene 同 options），让主世界也能切换显示。

## 验证 / 回归

- **编译**：
  - `swiftc -typecheck`（macOS）
  - `swiftc -typecheck -target ... -sdk iPhoneSimulator.sdk`（iOS Simulator 分支，覆盖 `#if os(iOS)` 的 overlay solids pass/virtual controls 等条件编译）
- **运行行为**：
  - 菜单里能看到“骨骼样式”单选项，并能在 `Lines/Rods3D/Octahedral` 间切换。
  - Octahedral 不再出现“随机扭转”，并且在 `.overlay` 深度模式下：穿模可见但自遮挡正确（走 overlay solids pass）。

## 风险与缓解

- **glTF joint 轴系与 Blender 显示不完全一致**：Octahedral 只保证“稳定与一致”，不承诺 100% 复刻 Blender UI；如需更接近，可在 `SkeletonDebugData` 中增加可配置的“参考轴选择/roll 规则”。
- **性能**：每帧生成三角形顶点可能增加 CPU 开销；Octahedral（8 tris/骨）一般比圆柱（sides*N）更省。后续如需更省，可在骨架数据层缓存单位骨模板并实例化。

