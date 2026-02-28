---
name: central_asset_manager_schemeC
overview: 引入集中式资产管理（方案C）：以可扩展的资源定位/IO 接口为边界，先把 Mesh GPU 缓存从 Renderer 中抽离到 AssetManager（Bundle-only 实现），并预留本地文件系统与远端缓存（HTTP/CDN）扩展点；后续可按依赖图、异步加载、热重载逐步扩展。
todos:
  - id: assets-core-types
    content: 新增 AssetKey/MeshKey/MeshVariant + AssetLocator/AssetIO 协议与 Bundle 实现。
    status: pending
  - id: assetmanager-meshgpu-cache
    content: 实现 AssetManager（持有 MTLDevice），提供 getOrLoadMeshGPU，并缓存 MeshGPU（skinned/non-skinned）。
    status: pending
  - id: gltf-loaders-parse-data
    content: 为 GltfMeshLoader/GltfSkinnedMeshLoader 增加从 Data 解析入口，移除对 Bundle.main 的强耦合（保留兼容包装）。
    status: pending
  - id: renderer-inject-assets
    content: Renderer 移除 meshCache*，改为注入并调用 AssetManager 获取 MeshGPU。
    status: pending
  - id: runtime-wire-up
    content: EngineRuntime 创建 AssetManager（Bundle locator + file IO），注入 Renderer；保证现有 RenderFrame/SceneStack 无需改动即可工作。
    status: pending
isProject: false
---

## 目标与约束

- **目标**：增加一个“集中的资产管理（AssetManager）”，统一资源 key、加载、缓存与生命周期。
- **本阶段范围**：优先纳入 **Mesh GPU buffers（skinned/non-skinned）**，替代 `Renderer.meshCache`/`meshCacheSkinned`。
- **资产来源**：本阶段只实现 **Bundle 内置资源**；但设计上 **预留**：本地文件系统路径、远端下载缓存（HTTP/CDN）的扩展接口。
- **不做**：立刻把所有 glTF 派生数据（动画/骨架/碰撞）全部搬迁（留成下一阶段）。

## 现状（关键代码落点）

- `Renderer` 当前是 mesh cache owner：
  - `meshCache: [RenderMeshResource: MeshGPU]` / `meshCacheSkinned: [RenderMeshResource: MeshGPU]`（见 [GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)）
  - `getOrLoadMesh(_:)` / `getOrLoadSkinnedMesh(_:)` 内部调用 `GltfMeshLoader` / `GltfSkinnedMeshLoader` 等 loader。
- glTF loaders 直接 `Bundle.main.url(...)` + `Data(contentsOf:)`（见 [GameEngine_Ver_1/Gltf/GltfMeshLoader.swift](GameEngine_Ver_1/Gltf/GltfMeshLoader.swift) 等）。

## 方案C架构（可扩展边界）

### 1) 统一 Key 与 Handle

- 新增 `AssetKey`（强类型）：
  - `MeshKey(resource: RenderMeshResource, variant: MeshVariant)`
  - `MeshVariant`：`static` / `skinned`
- 新增 `AssetHandle<T>`（可选）：封装 key + generation，用于后续热重载/失效。

### 2) 可插拔的资源定位与 IO（预留扩展点）

- 定义协议：
  - `AssetLocator`: `resolve(key) -> URL?`（Bundle / 本地路径 / 远端缓存）
  - `AssetIO`: `read(url) -> Data`（同步版先行；后续可扩展 async）
  - `AssetDownloader`（预留）：`fetch(remoteURL) -> localCacheURL`
- 本阶段提供实现：
  - `BundleAssetLocator`（Bundle-only）
  - `FileAssetIO`（读取本地 URL；Bundle-only 也可用）

### 3) AssetManager：集中缓存与构建

- `AssetManager` 持有：
  - `MTLDevice`
  - `locator/io`（协议注入）
  - `meshGpuCache: [MeshKey: MeshGPU]`（可扩展为 LRU/引用计数）
- API（示例形状）：
  - `func getOrLoadMeshGPU(_ resource: RenderMeshResource, skinned: Bool) -> MeshGPU`
- 内部构建路径：
  - `.obj/.stl`：复用现有解析函数（或迁移到 AssetManager 内部静态 helper）
  - `.glb`：通过 locator->url->io->data，调用 `GltfMeshLoader/GltfSkinnedMeshLoader`（需要让 loader 支持从 `Data` 解析，避免 loader 再次读 Bundle）

### 4) Renderer：变为“纯消费者”，不再拥有 mesh cache

- 删除/弃用：`meshCache`/`meshCacheSkinned` 以及相应 `getOrLoad`*。
- `Renderer.drawFrame` 前或在 `drawRectPass` 内：通过 `AssetManager` 获取 `MeshGPU`。
- `Renderer` 的构造函数增加一个依赖注入：`assets: AssetManager`（或通过 `EngineRuntime`/`GameInstance` 持有并传入）。

## 需要改动的主要文件

- 新增（建议位置）：
  - `[GameEngine_Ver_1/Assets/AssetManager.swift](GameEngine_Ver_1/Assets/AssetManager.swift)`（AssetManager/Key/协议）
  - `[GameEngine_Ver_1/Assets/AssetLocator.swift](GameEngine_Ver_1/Assets/AssetLocator.swift)`（Bundle-only 实现 + 预留接口）
- 修改：
  - [GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)：移除 mesh cache，改为调用 AssetManager。
  - glTF loaders：为 `.glb` 路径增加 **Data 解析入口**（例如 `parse(data:)`），避免继续在 loader 内部硬编码 `Bundle.main`。
    - [GameEngine_Ver_1/Gltf/GltfMeshLoader.swift](GameEngine_Ver_1/Gltf/GltfMeshLoader.swift)
    - [GameEngine_Ver_1/Gltf/GltfSkinnedMeshLoader.swift](GameEngine_Ver_1/Gltf/GltfSkinnedMeshLoader.swift)
- 运行时注入：
  - [GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)：在创建 `Renderer` 时创建并注入 `AssetManager`（持有 `MTLDevice`）。

## 关键数据流（概览）

```mermaid
flowchart LR
  EngineRuntime["EngineRuntime"] --> Renderer["Renderer"]
  EngineRuntime --> AssetManager["AssetManager"]
  Renderer --> AssetManager
  AssetManager --> AssetLocator["AssetLocator (Bundle impl)"]
  AssetManager --> AssetIO["AssetIO (File read)"]
  AssetManager --> GltfLoader["Gltf*Loader (parse Data)"]
  GltfLoader --> MeshGPU["MeshGPU (MTLBuffer)"]
```



## 迭代路径（方案C后续扩展点）

- **异步加载**：在 AssetManager 中引入 job 队列（IO/parse/upload 分阶段），对外返回 handle/future。
- **依赖图**：Mesh -> Skeleton/Skinning/Animation/Texture 的依赖建模。
- **热重载**：为 key 增加 generation；本地文件系统 locator + watcher；替换 cache 并通知渲染。
- **远端缓存**：Downloader + 本地 cache 目录策略（接口已预留）。

## 验证点

- 现有场景（`Nier2BScene`/`Nier2BSkeletonViewerScene`/`CubeDemoScene`）渲染不回归。
- 同一个 `.glb(name:)` 多次请求不会重复解析/上传（命中 AssetManager cache）。
- Bundle-only 仍能正常加载；本地/远端仅存在接口占位，不影响现有行为。

