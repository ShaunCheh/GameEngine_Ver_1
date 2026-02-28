20260228_222826

## 目的（方案C Phase 1）

在引擎内引入**集中式资产管理（AssetManager）**，优先把 **Mesh GPU buffers（rigid/skinned）** 的加载与缓存，从 `Renderer` 中抽离出来（Bundle-only 作为第一阶段实现），同时为后续“本地文件系统路径 / 远端下载缓存”预留接口边界（locator/io 注入）。

本次记录包含：
- 方案C实施（MeshGPU 缓存抽离 + 依赖注入 + glTF Data 解析入口）。
- 实施过程中遇到的**编译错误**与修复（`RenderMeshResource` 没有 `.cube` case）。

## 修改前（问题/现状）

- **Renderer 既负责渲染又负责资产缓存**  
  `Renderer` 内部持有 `meshCache`/`meshCacheSkinned`，并在 `getOrLoadMesh(_:)` / `getOrLoadSkinnedMesh(_:)` 内直接读 Bundle、解析、创建 `MTLBuffer`。

- **glTF loaders 与 Bundle 强耦合**  
  `GltfMeshLoader` / `GltfSkinnedMeshLoader` 直接 `Bundle.main.url(...)` + `Data(contentsOf:)`，导致未来接入“本地路径/远端缓存”时，loader 需要被迫修改来源逻辑。

- **EngineRuntime 只创建 Renderer**  
  Runtime 层没有集中持有“资产系统”对象，Renderer 无法以依赖注入方式消费。

## 修改后（方案C Phase 1 落地）

### 1) 新增 `AssetLocator` / `AssetIO`（Bundle-only 实现，预留扩展接口）

```swift
// Path: GameEngine_Ver_1/Assets/AssetIO.swift
// Types: AssetLocator, AssetIO, BundleAssetLocator, DefaultAssetIO
import Foundation

protocol AssetLocator {
    func urlForBundleResource(name: String, ext: String) -> URL?
}

protocol AssetIO {
    func readData(url: URL) throws -> Data
    func readText(url: URL, encoding: String.Encoding) throws -> String
}

struct BundleAssetLocator: AssetLocator {
    func urlForBundleResource(name: String, ext: String) -> URL? {
        // Bundle root + "GameEngine_Ver_1" 子目录兜底，保持现有资源查找兼容。
        Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "GameEngine_Ver_1")
    }
}

struct DefaultAssetIO: AssetIO {
    func readData(url: URL) throws -> Data { try Data(contentsOf: url) }
    func readText(url: URL, encoding: String.Encoding = .utf8) throws -> String { try String(contentsOf: url, encoding: encoding) }
}
```

### 2) 新增 `MeshGPU/Vertex*` 共享类型（供 Renderer 与 AssetManager 共用）

```swift
// Path: GameEngine_Ver_1/Rendering/MeshTypes.swift
// Types: MeshGPU, VertexPCN, VertexSkinned
import Metal
import simd

struct MeshGPU {
    var vertexBuffer: MTLBuffer
    var indexBuffer: MTLBuffer
    var indexCount: Int
}

struct VertexPCN {
    var position: SIMD3<Float>
    var color: SIMD3<Float>
    var normal: SIMD3<Float>
}

struct VertexSkinned {
    var position: SIMD3<Float>
    var color: SIMD3<Float>
    var normal: SIMD3<Float>
    var joints0: SIMD4<UInt8>
    var weights0: SIMD4<Float>
}
```

### 3) 新增 `AssetManager`：集中缓存 MeshGPU（rigid/skinned）

关键点：
- `MeshGPUKey(resource, variant)` 作为缓存 key。
- `.glb` 通过 `locator -> url -> io -> data -> Gltf*Loader.parse(data:)` 走 Data 解析入口。
- `.obj/.stl` 当前仍复用 Renderer 的解析/构建路径（Phase 1 只先收敛 MeshGPU cache 的 owner；解析函数后续可进一步迁移出 Renderer）。

```swift
// Path: GameEngine_Ver_1/Assets/AssetManager.swift
// Type: AssetManager
// Function: getOrLoadMeshGPU(resource:variant:)
import Foundation
import Metal
import simd

enum MeshGPUVariant: Hashable { case rigid, skinned }
struct MeshGPUKey: Hashable { var resource: RenderMeshResource; var variant: MeshGPUVariant }

final class AssetManager {
    private let device: MTLDevice
    private let locator: AssetLocator
    private let io: AssetIO
    private var meshGpuCache: [MeshGPUKey: MeshGPU] = [:]
    private var meshGpuFailed: Set<MeshGPUKey> = []

    init(device: MTLDevice, locator: AssetLocator = BundleAssetLocator(), io: AssetIO = DefaultAssetIO()) {
        self.device = device
        self.locator = locator
        self.io = io
    }

    func getOrLoadMeshGPU(resource: RenderMeshResource, variant: MeshGPUVariant) -> MeshGPU? {
        let key = MeshGPUKey(resource: resource, variant: variant)
        if let cached = meshGpuCache[key] { return cached }
        if meshGpuFailed.contains(key) { return nil }

        let loaded: MeshGPU? = loadMeshGPU(resource: resource, variant: variant)
        if let loaded { meshGpuCache[key] = loaded; return loaded }
        meshGpuFailed.insert(key)
        return nil
    }
}
```

### 4) glTF loaders 增加 “从 Data 解析” 入口（解除 Bundle 耦合）

```swift
// Path: GameEngine_Ver_1/Gltf/GltfMeshLoader.swift
// Function: loadMergedTriangleMeshFromGlb(data:debugName:)
static func loadMergedTriangleMeshFromGlb(data: Data, debugName: String) -> MeshData? {
    // 解析 GLB：只依赖入参 data，不再依赖 Bundle.main
    // debugName 仅用于 DEBUG 日志，便于定位来源。
    // ...
    return nil
}
```

```swift
// Path: GameEngine_Ver_1/Gltf/GltfSkinnedMeshLoader.swift
// Function: loadMergedSkinnedTriangleMeshFromGlb(data:debugName:)
static func loadMergedSkinnedTriangleMeshFromGlb(data: Data, debugName: String) -> SkinnedMeshData? {
    // 解析 GLB：只依赖入参 data，不再依赖 Bundle.main
    // debugName 仅用于 DEBUG 日志，便于定位来源。
    // ...
    return nil
}
```

### 5) Renderer 变为“纯消费者”：注入 AssetManager，移除 meshCache*

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: init(mtkView:viewports:assets:)
init(
    mtkView: MTKView,
    viewports: ViewportSystem,
    assets: AssetManager
) {
    self.view = mtkView
    self.viewports = viewports
    self.assets = assets
    // ...
}
```

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: getOrLoadMesh(_:)
private func getOrLoadMesh(_ resource: RenderMeshResource) -> MeshGPU {
    if let mesh = assets.getOrLoadMeshGPU(resource: resource, variant: .rigid) { return mesh }
    // 若资产系统加载失败，继续使用 Renderer 内部 fallback cube（保持现有行为：不因资源缺失而崩溃）。
    return fallbackMesh
}
```

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: getOrLoadSkinnedMesh(_:)
private func getOrLoadSkinnedMesh(_ resource: RenderMeshResource) -> MeshGPU {
    guard case .glb = resource else { return getOrLoadMesh(resource) }
    if let mesh = assets.getOrLoadMeshGPU(resource: resource, variant: .skinned) { return mesh }
    // skinned 构建失败时退回 rigid（仍优于直接 cube），最终再由 rigid 的失败退回 fallback cube。
    return getOrLoadMesh(resource)
}
```

### 6) EngineRuntime：创建并持有 AssetManager，再注入 Renderer

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: init(mtkView:viewportPolicy:inputSamplingMode:game:makePresentationFeed:makePresentationControl:)
// Purpose: Runtime 统一创建资产系统，并注入渲染器。
let renderSurface: RenderSurface
let assets: AssetManager
let renderer: Renderer

// ...
guard let dev = mtkView.device else {
    fatalError("MTKView.device must be set before creating AssetManager / Renderer / UI font atlas")
}
self.assets = AssetManager(device: dev)
self.renderer = Renderer(mtkView: mtkView, viewports: viewports, assets: self.assets)
```

## 编译错误与修复

### 错误现象

报错：
- `AssetManager.swift:49:15 Type 'RenderMeshResource' has no member 'cube'`

根因：
- `RenderMeshResource` 实际只定义了 `.obj/.stl/.glb` 三种资源（没有 `.cube`）。  
  在实现 Phase 1 时，曾假设存在 `.cube` 资源 case，导致 `switch`/`if case` 里引用了不存在的成员，从而编译失败。

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: RenderMeshResource
enum RenderMeshResource: Hashable {
    case obj(name: String)
    case stl(name: String)
    case glb(name: String)
}
```

### 修复方式（保持语义不变）

- **删除** `AssetManager.loadMeshGPU` 中的 `case .cube` 分支（因为该 case 不存在）。
- **删除** `Renderer.getOrLoadMesh(_:)` 中的 `if case .cube = resource` 判断（同理）。

语义保持：
- “fallback cube” 依然由 `Renderer` 内部 `fallbackMesh` 兜底，不依赖 `RenderMeshResource` 枚举存在 `.cube` case。

## 文件清单（本次新增/修改）

- **新增**
  - `GameEngine_Ver_1/Assets/AssetIO.swift`
  - `GameEngine_Ver_1/Assets/AssetManager.swift`
  - `GameEngine_Ver_1/Rendering/MeshTypes.swift`
- **修改**
  - `GameEngine_Ver_1/Rendering/Renderer.swift`
  - `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
  - `GameEngine_Ver_1/Gltf/GltfMeshLoader.swift`
  - `GameEngine_Ver_1/Gltf/GltfSkinnedMeshLoader.swift`

