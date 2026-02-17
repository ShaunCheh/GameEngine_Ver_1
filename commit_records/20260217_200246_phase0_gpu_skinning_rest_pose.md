20260217_200246

## 变更目标（XPBD 布娃娃计划 / Phase 0：打通 GPU Skinning 渲染通路）

为后续“ragdoll 刚体姿态 → jointMatrices → skinned mesh”做地基，本阶段先实现最小闭环：

- glb 读取 **skinning 必需数据**：`JOINTS_0` / `WEIGHTS_0` / `skins[0].joints` / `inverseBindMatrices`
- Renderer 新增 **skinned mesh 渲染管线**（unlit + lit 两套），并支持 **joint palette 上限 256**
- Scene 先用 `RenderSkinningMode.restPose` 验证：模型外观应与非 skinned 渲染一致（rest pose 不产生可见变形）

> 时间戳来自系统命令：`date +"%Y%m%d_%H%M%S"` → `20260217_200246`

## 文件变更清单

- **新增**
  - `GameEngine_Ver_1/Gltf/GltfSkinningLoader.swift`
  - `GameEngine_Ver_1/Gltf/GltfSkinnedMeshLoader.swift`
- **修改**
  - `GameEngine_Ver_1/Rendering/Renderer.swift`
  - `GameEngine_Ver_1/Rendering/Shaders.metal`
  - `GameEngine_Ver_1/World/World.swift`
  - `GameEngine_Ver_1/Systems/RenderGatherSystem.swift`
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

---

## 1) RenderItem/RenderableComponent：新增 skinningMode（none/restPose）

### Before

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: RenderItem
// Before: RenderItem 不携带 skinning 信息，只能走非 skinned 管线。

struct RenderItem: Equatable {
    var mesh: RenderMeshResource
    var shading: MeshShadingMode
    var modelMatrix: simd_float4x4
    var debugDrawAxes: Bool
    var debugDrawSkeleton: Bool
}
```

### After

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: RenderSkinningMode / RenderItem
// After:
// - RenderSkinningMode: .none / .restPose
// - RenderItem 增加 skinningMode，用于在 Renderer 内选择 skinned pipeline

enum RenderSkinningMode: Equatable {
    case none
    case restPose
}

struct RenderItem: Equatable {
    var mesh: RenderMeshResource
    var shading: MeshShadingMode
    var modelMatrix: simd_float4x4
    var skinningMode: RenderSkinningMode
    var debugDrawAxes: Bool
    var debugDrawSkeleton: Bool
}
```

同时让 World 侧 renderable 也具备该字段，并由 gather system 传递：

```swift
// File: GameEngine_Ver_1/World/World.swift
// Type: RenderableComponent
// After: renderable 组件增加 skinningMode（默认 .none）。

struct RenderableComponent: Equatable {
    var mesh: RenderMeshResource
    var shading: MeshShadingMode
    var skinningMode: RenderSkinningMode
    var debugDrawAxes: Bool
    var debugDrawSkeleton: Bool
}
```

```swift
// File: GameEngine_Ver_1/Systems/RenderGatherSystem.swift
// Function: gatherRenderItems(from:)
// After: 把 skinningMode 从 RenderableComponent 传到 RenderItem。

out.append(RenderItem(
    mesh: r.mesh,
    shading: r.shading,
    modelMatrix: t.matrix,
    skinningMode: r.skinningMode,
    debugDrawAxes: r.debugDrawAxes,
    debugDrawSkeleton: r.debugDrawSkeleton
))
```

---

## 2) glb：新增 skinning 数据读取（rest pose jointMatrices + skinned vertex attributes）

### 2.1 读取 skin0 joints + inverseBindMatrices，并计算 rest pose jointMatrices

#### Before

```swift
// File: GameEngine_Ver_1/Gltf/GltfSkinningLoader.swift
// Before: （文件不存在）
```

#### After

```swift
// File: GameEngine_Ver_1/Gltf/GltfSkinningLoader.swift
// Type: GltfSkinningLoader
// Function: loadSkinningDataFromGlb(resourceName:)
// Purpose:
// - 读取 `skins[0].joints` 与 `skins[0].inverseBindMatrices`
// - 计算 rest pose jointMatrices：jointGlobal * inverseBind

struct GltfSkinningLoader {
    static func loadSkinningDataFromGlb(resourceName: String) -> SkinningData? {
        // returns jointMatricesRestPose[]
    }
}
```

### 2.2 读取 skinned mesh：POSITION/NORMAL/JOINTS_0(U8)/WEIGHTS_0(Float)

#### Before

```swift
// File: GameEngine_Ver_1/Gltf/GltfSkinnedMeshLoader.swift
// Before: （文件不存在）
```

#### After

```swift
// File: GameEngine_Ver_1/Gltf/GltfSkinnedMeshLoader.swift
// Type: GltfSkinnedMeshLoader
// Function: loadMergedSkinnedTriangleMeshFromGlb(resourceName:)
// Purpose:
// - 在合并 mesh primitive 的同时，读取 JOINTS_0 / WEIGHTS_0
// - JOINTS_0 支持 componentType=5121 (U8)（当前 fbx-nier 即为 U8）

struct GltfSkinnedMeshLoader {
    static func loadMergedSkinnedTriangleMeshFromGlb(resourceName: String) -> SkinnedMeshData? {
        // positions/normals/joints0/weights0/indices
    }
}
```

---

## 3) Shaders：新增 skinned vertex shader（unlit/lit）

### Before

```metal
// File: GameEngine_Ver_1/Rendering/Shaders.metal
// Before: 只有 vertex_main / vertex_lit（非 skinned）。
vertex VertexOut vertex_main(...)
vertex VertexOutLit vertex_lit(...)
```

### After

```metal
// File: GameEngine_Ver_1/Rendering/Shaders.metal
// After:
// - 新增 vertex_main_skinned / vertex_lit_skinned
// - 4-bone LBS：pos = Σ (jointMatrix[j] * p) * w
// - JOINTS_0 以 uchar4 读取（匹配 glTF U8）

vertex VertexOut vertex_main_skinned(..., const device float4x4* jointMatrices [[buffer(3)]])
vertex VertexOutLit vertex_lit_skinned(..., const device float4x4* jointMatrices [[buffer(3)]])
```

---

## 4) Renderer：新增 skinned pipeline + jointMatrices 上传（palette=256）

### Before

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Before:
// - `.glb` 仅走 GltfMeshLoader（合并静态三角网格）\n
// - 无 jointMatrices 上传与 skinned pipeline

guard let data = GltfMeshLoader.loadMergedTriangleMeshFromGlb(resourceName: name) else { ... }
```

### After

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// After:
// - 新增 pipelineUnlitSkinned/pipelineLitSkinned
// - 新增 getOrLoadSkinnedMesh（用 GltfSkinnedMeshLoader）
// - 新增 getOrLoadRestPoseJointMatrices（用 GltfSkinningLoader）
// - jointMatrices 通过 shared MTLBuffer 上传（避免 setVertexBytes 4KB 限制）
// - joint palette 上限：256（满足当前 fbx-nier joints=198 且 JOINTS_0 为 U8）

private static let maxSkinJoints: Int = 256
```

---

## 5) Nier2BScene：角色 Renderable 开启 restPose skinning 验证

### Before

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// Before: 角色 renderable 没有 skinningMode（默认 none）。

w.renderables[character] = RenderableComponent(
    mesh: objectMesh,
    shading: objectShading,
    debugDrawAxes: true,
    debugDrawSkeleton: true
)
```

### After

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// After: 启用 restPose skinning，用于验证 GPU skinning pipeline。

w.renderables[character] = RenderableComponent(
    mesh: objectMesh,
    shading: objectShading,
    skinningMode: .restPose,
    debugDrawAxes: true,
    debugDrawSkeleton: true
)
```

---

## 行为验收点（本阶段）

- 控制台出现类似日志：`[Renderer] ... skin=restPose`，以及 `loadMesh ... skinned begin/ok`。
- 模型外观与非 skinned 渲染一致（rest pose 不出现明显变形）。\n
- joint palette 上限 256，可覆盖当前 `fbx-nier` 的 198 joints 与 U8 JOINTS_0。\n

