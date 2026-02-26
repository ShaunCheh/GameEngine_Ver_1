20260226_154811_octahedral_bone_debug_selectone_menu

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260226_154811_octahedral_bone_debug_selectone_menu.md
# Command: date +%Y%m%d_%H%M%S
20260226_154811
```

## 背景 / 目标

### 背景（修改前）

- 骨架调试渲染只有两种样式：线段（`.lines`）与粗骨骼圆柱（`.rods3D`）。
- 骨架调试所用的 glb 数据来自 **两个 loader**：
  - `GltfSkeletonLoader`：只读出 `jointParents + jointPositionsModel`（没有关节朝向/basis/roll）
  - `GltfSkinningLoader`：读 inverseBind + restPose palette
- `Renderer` 渲染路径会分别走上述 loader，导致同一 glb 资源可能被 **重复解析**。
- 菜单 DebugMenu 只支持 `toggleBool/action/page`，没有“枚举/单选”节点；切换骨架样式只能用多个 toggle 组合（体验不佳）。

### 目标（修改后）

1. **方案 C**：统一 glb 骨架 debug 数据加载，一次 parse 拿齐：
   - `jointParents/jointBindPositionsModel/jointBindGlobalsModel/inverseBind/jointMatricesRestPose`
2. 新增骨架显示样式：**Octahedral bone（双棱锥，Blender 风格）**，并与 `.rods3D` 一样支持 overlay solids pass（穿模可见且自遮挡正确）。
3. **方案 M3**：DebugMenu 支持“单选枚举”，菜单中可选择：
   - `Lines`
   - `Rods3D`（保留现有粗骨骼）
   - `Octahedral`

## 变更范围

- **新增**
  - `GameEngine_Ver_1/Gltf/GltfSkeletonDebugLoader.swift`
- **修改**
  - `GameEngine_Ver_1/Rendering/Renderer.swift`
  - `GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuModel.swift`
  - `GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuRenderer.swift`
  - `GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

## 核心改动：修改前 / 修改后（代码对比）

### 1) 骨架样式枚举：新增 Octahedral

#### 修改前：`RenderDebugSkeletonStyle` 只有 `lines/rods3D`

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Symbol: RenderDebugSkeletonStyle —— 修改前
// 功能注释（文档补充）：骨架调试只支持线段与粗骨骼圆柱。
enum RenderDebugSkeletonStyle: Equatable {
    /// Classic parent->child line segments.
    case lines
    /// 3D bone rods (capped cylinder) built from triangles.
    ///
    /// Parameters are in MODEL space (same space as `GltfSkeletonLoader` joint positions).
    case rods3D(radiusModel: Float, sides: Int, capped: Bool)
}
```

#### 修改后：新增 `octahedral3D`

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Symbol: RenderDebugSkeletonStyle —— 修改后
// 功能注释（文档补充）：新增 Blender 风格 Octahedral bone（双棱锥）作为第三种骨架调试样式。
enum RenderDebugSkeletonStyle: Equatable {
    case lines
    case rods3D(radiusModel: Float, sides: Int, capped: Bool)
    /// Blender-like octahedral bones (two pyramids connected at the base), built from triangles.
    case octahedral3D(radiusModel: Float)
}
```

### 2) 方案 C：统一 glb 骨架 debug loader（一次 parse 拿齐）

#### 修改前：Renderer 缓存分离：`skeletonCache` + `restPoseJointMatricesCache`

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Symbol: Renderer caches —— 修改前
// 功能注释（文档补充）：渲染路径分别缓存 skeleton lines 与 rest pose palette，可能导致重复解析 glb。
private var skeletonCache: [RenderMeshResource: GltfSkeletonLoader.SkeletonLines] = [:]
private var restPoseJointMatricesCache: [String: [simd_float4x4]] = [:]
```

#### 修改后：Renderer 使用统一的 `skeletonDebugCache[name]`

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Symbol: Renderer caches —— 修改后
// 功能注释（文档补充）：统一缓存一份 SkeletonDebugData（含 parents/pos/bindGlobals/invBind/restPose）。
private var skeletonDebugCache: [String: GltfSkeletonDebugLoader.SkeletonDebugData] = [:]
```

#### 修改后：新增统一 loader `GltfSkeletonDebugLoader`

```swift
// File: GameEngine_Ver_1/Gltf/GltfSkeletonDebugLoader.swift
// Symbol: GltfSkeletonDebugLoader + SkeletonDebugData —— 新增
// 功能注释（文档补充）：一次解析 glb，输出骨架调试所需的“位置 + 朝向(basis) + inverseBind + restPose palette”。
struct GltfSkeletonDebugLoader {
    struct SkeletonDebugData {
        var jointNodes: [Int]
        var jointParents: [Int]
        var jointBindPositionsModel: [SIMD3<Float>]
        var jointBindGlobalsModel: [simd_float4x4]
        var inverseBindMatrices: [simd_float4x4]
        var jointMatricesRestPose: [simd_float4x4]
    }

    static func loadSkeletonDebugDataFromGlb(resourceName: String) -> SkeletonDebugData? {
        // Data(contentsOf:) + GlbParser.parse(json+bin)
        // JSON decode nodes/skins/accessors/bufferViews
        // compute node global matrices (bind pose)
        // build jointParents (climb to nearest joint ancestor)
        // read inverseBindMatrices (FLOAT MAT4 accessor from BIN)
        // jointMatricesRestPose = jointBindGlobal * inverseBind
        // ...
        return nil
    }
}
```

> 注：上面代码块为结构与职责说明；完整实现见源文件。

### 3) Renderer：骨架 debug 绘制从 `SkeletonLines` 切到 `SkeletonDebugData`，并支持 Octahedral

#### 修改前：骨架 debug switch 仅 `lines/rods3D`，且数据来自 `getOrLoadSkeletonLines()`

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(...) 内 skeleton debug —— 修改前
// 功能注释（文档补充）：骨架 debug 依赖 SkeletonLines（只有 parents+positions），无法稳定提供 Octahedral 的 roll。
if item.debugDrawSkeleton, let skel = getOrLoadSkeletonLines(item.mesh) {
    let skelColor = SIMD3<Float>(0, 1, 0)
    switch item.debugSkeletonStyle {
    case .lines:
        // ...
    case .rods3D(let radiusModel, let sides, let capped):
        // ...
    }
}
```

#### 修改后：使用 `getOrLoadSkeletonDebugData()`，并新增 `.octahedral3D`

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(...) 内 skeleton debug —— 修改后
// 功能注释（文档补充）：骨架 debug 使用 SkeletonDebugData（含 bindGlobals+invBind），可重建当前 jointGlobal 用于稳定 roll。
if item.debugDrawSkeleton, let skel = getOrLoadSkeletonDebugData(item.mesh) {
    let skelColor = SIMD3<Float>(0, 1, 0)
    let skelLines = GltfSkeletonLoader.SkeletonLines(
        jointParents: skel.jointParents,
        jointPositionsModel: skel.jointBindPositionsModel
    )

    switch item.debugSkeletonStyle {
    case .lines:
        // 使用 skelLines（用于线段渲染）
        // ...
    case .rods3D(let radiusModel, let sides, let capped):
        // 使用 skelLines（圆柱仍只需要 parents+pos）
        // ...
    case .octahedral3D(let radiusModel):
        // 使用 skel（需要 bindGlobals+invBind + palette 来稳定 roll）
        let octVertices = Self.makeSkeletonOctahedralTriangleVertices(
            skeleton: skel,
            color: skelColor,
            jointMatricesModel: skinMats,
            radiusModel: radiusModel
        )
        // pipelineLit + depthState（depthTest 或 overlay fallback）
        // ...
    }
}
```

#### 修改后：overlay solids pass 从“仅 rods”扩展到“所有 skeleton solids（rods + octahedral）”

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(...) overlay solids pass —— 修改后
// 功能注释（文档补充）：overlay solids pass 支持 rods3D + octahedral3D，保证 overlay 时穿模可见但自遮挡正确。
switch item.debugSkeletonStyle {
case .rods3D:
    // draw rods
case .octahedral3D:
    // draw octahedral
case .lines:
    break
}
```

### 4) 方案 M3：DebugMenu 增加单选枚举节点 `selectOne`

#### 修改前：`DebugMenuNode` 无单选枚举

```swift
// File: GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuModel.swift
// Symbol: DebugMenuNode —— 修改前
enum DebugMenuNode {
    case page(id: String, title: String, children: [DebugMenuNode])
    case action(id: String, title: String, run: () -> Void)
    case toggleBool(id: String, title: String, get: () -> Bool, set: (Bool) -> Void)
}
```

#### 修改后：新增 `DebugMenuOption` + `selectOne`

```swift
// File: GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuModel.swift
// Symbol: DebugMenuOption / DebugMenuNode.selectOne —— 修改后
// 功能注释（文档补充）：单选枚举以“可导航节点”的形式呈现；进入后展示选项列表，点击即 set(value)。
struct DebugMenuOption {
    let id: String
    let title: String
}

enum DebugMenuNode {
    case page(id: String, title: String, children: [DebugMenuNode])
    case action(id: String, title: String, run: () -> Void)
    case toggleBool(id: String, title: String, get: () -> Bool, set: (Bool) -> Void)
    case selectOne(id: String, title: String, options: [DebugMenuOption], get: () -> String, set: (String) -> Void)
}
```

#### 修改后：`DebugMenuRenderer` 支持渲染与导航

```swift
// File: GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuRenderer.swift
// Function: DebugMenuRenderer.renderContents(...) —— 修改后
// 功能注释（文档补充）：selectOne 在父层显示为“title: currentValue”，点击进入选项页。
case .selectOne(let id, let title, let options, let get, _):
    let selectedId = get()
    let selectedTitle = options.first(where: { $0.id == selectedId })?.title ?? "?"
    let label = "\(title): \(selectedTitle)##\(id)"
    if ui.button(label) { state.push(id) }
```

```swift
// File: GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuRenderer.swift
// Function: DebugMenuRenderer.findNavigable(...) —— 修改后
// 功能注释（文档补充）：进入 selectOne 后动态生成 children（action 列表），并用“✓”标记当前选中。
case .selectOne(let sid, let title, let options, let get, let set):
    if sid == id {
        let selected = get()
        let children = options.map { opt in
            let prefix = (opt.id == selected) ? "✓ " : "  "
            return DebugMenuNode.action(id: "\(sid).option.\(opt.id)", title: "\(prefix)\(opt.title)", run: { set(opt.id) })
        }
        return (sid, title, children)
    }
```

### 5) 菜单接入：在两个 Scene 的 DebugMenu 中添加“骨骼样式”单选

#### 修改前：Skeleton Viewer 只有“骨棒模式”toggle（rods vs lines）

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: debugMenuSections() —— 修改前
// 功能注释（文档补充）：只有 toggle，用于在 rods3D 与 lines 之间切换。
.toggleBool(
    id: \"viewer.nier2b.skeleton.rodStyle\",
    title: \"骨棒模式 / Bone Rods\",
    get: { /* debugSkeletonStyle 是否为 .rods3D */ },
    set: { /* 在 .rods3D 与 .lines 间切换 */ }
)
```

#### 修改后：Skeleton Viewer 使用 `selectOne`（Lines/Rods3D/Octahedral）

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: debugMenuSections() —— 修改后
// 功能注释（文档补充）：单选枚举切换骨骼样式（含 Octahedral），并保留 Rods3D 作为选项。
.selectOne(
    id: \"viewer.nier2b.skeleton.style\",
    title: \"骨骼样式 / Skeleton Style\",
    options: [
        DebugMenuOption(id: \"lines\", title: \"线段 / Lines\"),
        DebugMenuOption(id: \"rods3d\", title: \"粗骨骼 / Rods3D\"),
        DebugMenuOption(id: \"octahedral\", title: \"八面体 / Octahedral\"),
    ],
    get: { /* RenderDebugSkeletonStyle -> string */ },
    set: { /* string -> .lines/.rods3D/.octahedral3D */ }
)
```

#### 修改后：主世界 `Nier2BScene` 的 Render section 也加入同样单选

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: debugMenuRenderNodes() —— 修改后
// 功能注释（文档补充）：主世界同样可切换骨骼样式，便于在角色/动画上下文中观察效果。
.selectOne(
    id: \"nier2b.render.skeletonStyle\",
    title: \"骨骼样式 (Skeleton Style)\",
    options: [
        DebugMenuOption(id: \"lines\", title: \"线段 / Lines\"),
        DebugMenuOption(id: \"rods3d\", title: \"粗骨骼 / Rods3D\"),
        DebugMenuOption(id: \"octahedral\", title: \"八面体 / Octahedral\"),
    ],
    get: { /* RenderDebugSkeletonStyle -> string */ },
    set: { /* string -> style */ }
)
```

## 验证

- `swiftc -typecheck`（macOS）通过
- `swiftc -typecheck`（iOS Simulator target + SDK）通过

## 备注

- 本记录文件仅用于“改动说明与代码对照”，未做任何提交（commit/push）。\n
