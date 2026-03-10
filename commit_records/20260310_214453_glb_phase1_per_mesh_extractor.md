# 20260310_214453_glb_phase1_per_mesh_extractor

## 背景

这次修改对应 `GLB 多 mesh 角色化计划` 的 `方案2 Phase1`，目标是不再停留在 `Phase0` 的“只冻结 identity、几何仍走 merged fallback”，而是正式把 `GLB` 的提取链拆成真正的 `per-mesh / per-primitive extractor`。

这一阶段的重点有四个：

- 新增共享的 `GltfSubmeshCatalog`，把 `scene/node/mesh/primitive` 遍历和 accessor 读取集中到一处。
- 让 `GltfMeshLoader` / `GltfSkinnedMeshLoader` 提供真正的 `per-submesh` 提取接口。
- 让 `AssetManager` 的 `.glbSubmesh(...)` 从 `Phase0 merged fallback` 切到 `exact submesh GPU loading`。
- 让 `MotionEditor` 的 `GLB panel` 不再手写一套 glTF JSON 遍历，而是复用同一份 catalog 元信息。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次记录文件名使用的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260310_214453`

## 修改文件

- `GameEngine_Ver_1/SharedHost/Gltf/GltfSubmeshCatalog.swift`
- `GameEngine_Ver_1/SharedHost/Gltf/GltfMeshLoader.swift`
- `GameEngine_Ver_1/SharedHost/Gltf/GltfSkinnedMeshLoader.swift`
- `GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 修改 1：新增共享 `GltfSubmeshCatalog`，统一承接 GLB submesh 真相

### 修改前

```swift
// 文件路径: 无（新增文件）
// 函数: 无
// 作用: 修改前没有共享的 GLB submesh catalog；
//      scene 遍历、global transform 计算、primitive 元信息统计、accessor 读取，
//      分散在 GltfMeshLoader / GltfSkinnedMeshLoader / MotionEditorPhase1Runtime 各自实现
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Gltf/GltfSubmeshCatalog.swift
// 函数: GltfSubmeshCatalog.load(glb:assetName:debugName:), rigidPrimitiveData(for:), skinnedPrimitiveData(for:)
// 作用: 统一 default scene 遍历、稳定 submesh identity、primitive 元信息和 rigid/skinned accessor 解码
struct GltfSubmeshCatalog {
    struct Entry: Equatable {
        var key: RenderGlbSubmeshKey
        var nodeName: String
        var meshName: String
        var displayName: String
        var nodeIndex: Int
        var meshIndex: Int
        var primitiveIndex: Int
        var modelGlobal: simd_float4x4
        var positionAccessorIndex: Int
        var normalAccessorIndex: Int?
        var joints0AccessorIndex: Int?
        var weights0AccessorIndex: Int?
        var indicesAccessorIndex: Int?
        var vertexCount: Int
        var indexCount: Int

        var triangleCount: Int { indexCount / 3 }
        var meshResource: RenderMeshResource { .glbSubmesh(key) }
    }

    let assetName: String
    let debugName: String
    let rootCount: Int
    let visitedNodeCount: Int
    let entries: [Entry]

    static func load(glb: GlbParser.Glb, assetName: String, debugName: String) -> GltfSubmeshCatalog? {
        let root = try JSONDecoder().decode(GltfRoot.self, from: glb.json)
        // 1. 建 parent links
        // 2. 算 local/global matrix
        // 3. DFS default scene
        // 4. 为每个 triangle primitive 生成稳定 Entry
        // ... 省略中间实现 ...
    }

    func rigidPrimitiveData(for entry: Entry) -> GltfRigidPrimitiveData? {
        // 按 accessor 读取 POSITION / NORMAL / indices
        // 缺 NORMAL 时在 primitive 局部空间补 smooth normals
    }

    func skinnedPrimitiveData(for entry: Entry) -> GltfSkinnedPrimitiveData? {
        // 按 accessor 读取 POSITION / NORMAL / JOINTS_0 / WEIGHTS_0 / indices
    }
}
```

## 修改 2：`GltfMeshLoader` 从 merged-only 改为 `per-submesh rigid extractor + merged 兼容层`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Gltf/GltfMeshLoader.swift
// 函数: loadMergedTriangleMeshFromGlb(resourceName:), loadMergedTriangleMeshFromGlb(data:debugName:)
// 作用: 修改前 rigid loader 自己解析 GLB、自己遍历 scene/node/mesh/primitive，
//      最后把所有 triangle primitive 强制 merge 成一个 MeshData
struct GltfMeshLoader {
    struct MeshData: Equatable {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]
        var indices: [UInt32]
    }

    static func loadMergedTriangleMeshFromGlb(resourceName: String) -> MeshData? {
        let url = Bundle.main.url(forResource: resourceName, withExtension: "glb")
            ?? Bundle.main.url(forResource: resourceName, withExtension: "glb", subdirectory: "GameEngine_Ver_1")
        let data = try Data(contentsOf: url)
        return loadMergedTriangleMeshFromGlb(data: data, debugName: "\(resourceName).glb")
    }

    static func loadMergedTriangleMeshFromGlb(data: Data, debugName: String) -> MeshData? {
        let glb = try GlbParser.parse(data)
        let root = try JSONDecoder().decode(GltfRoot.self, from: glb.json)
        // ... 在这里自己算 parent/global、DFS default scene、逐 primitive 读 accessor ...
        // ... 最后把所有 triangle primitive merge 到一个 MeshData ...
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Gltf/GltfMeshLoader.swift
// 函数: loadTriangleMeshEntriesFromGlb(...), loadTriangleMeshEntryFromGlb(...), loadMergedTriangleMeshFromGlb(...)
// 作用: 修改后 rigid loader 先走共享 catalog，既能按 key 取单个 submesh，也保留 merged 兼容封装
struct GltfMeshLoader {
    struct MeshData: Equatable {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]
        var indices: [UInt32]
    }

    struct TriangleMeshEntry: Equatable {
        var key: RenderGlbSubmeshKey
        var displayName: String
        var nodeName: String
        var meshName: String
        var nodeIndex: Int
        var meshIndex: Int
        var primitiveIndex: Int
        var modelGlobal: simd_float4x4
        var meshData: MeshData

        var meshResource: RenderMeshResource { .glbSubmesh(key) }
    }

    static func loadTriangleMeshEntriesFromGlb(resourceName: String) -> [TriangleMeshEntry]? {
        guard let catalog = GltfSubmeshCatalog.load(resourceName: resourceName) else { return nil }
        return loadTriangleMeshEntries(from: catalog)
    }

    static func loadTriangleMeshEntryFromGlb(
        glb: GlbParser.Glb,
        assetName: String,
        key: RenderGlbSubmeshKey,
        debugName: String
    ) -> TriangleMeshEntry? {
        guard let catalog = GltfSubmeshCatalog.load(glb: glb, assetName: assetName, debugName: debugName) else {
            return nil
        }
        return loadTriangleMeshEntry(from: catalog, key: key)
    }

    static func loadMergedTriangleMeshFromGlb(
        glb: GlbParser.Glb,
        assetName: String,
        debugName: String
    ) -> MeshData? {
        guard let entries = loadTriangleMeshEntriesFromGlb(glb: glb, assetName: assetName, debugName: debugName) else {
            return nil
        }
        return mergeTriangleMeshEntries(entries, debugName: debugName)
    }
}
```

## 修改 3：`GltfSkinnedMeshLoader` 同步升级为 `per-submesh skinned extractor + merged 兼容层`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Gltf/GltfSkinnedMeshLoader.swift
// 函数: loadMergedSkinnedTriangleMeshFromGlb(resourceName:), loadMergedSkinnedTriangleMeshFromGlb(data:debugName:)
// 作用: 修改前 skinned loader 也把 scene 下所有 triangle primitive 全部 merge，
//      同时自己读取 JOINTS_0 / WEIGHTS_0 并在内部完成整包拼接
struct GltfSkinnedMeshLoader {
    struct SkinnedMeshData: Equatable {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]
        var joints0: [SIMD4<UInt8>]
        var weights0: [SIMD4<Float>]
        var indices: [UInt32]
    }

    static func loadMergedSkinnedTriangleMeshFromGlb(data: Data, debugName: String) -> SkinnedMeshData? {
        let glb = try GlbParser.parse(data)
        let root = try JSONDecoder().decode(GltfRoot.self, from: glb.json)
        // ... 在这里自己遍历 default scene，逐 primitive 读取 POSITION/NORMAL/JOINTS_0/WEIGHTS_0 ...
        // ... 最后把所有 skinned primitive 合并成一份 SkinnedMeshData ...
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Gltf/GltfSkinnedMeshLoader.swift
// 函数: loadSkinnedTriangleMeshEntriesFromGlb(...), loadSkinnedTriangleMeshEntryFromGlb(...), loadMergedSkinnedTriangleMeshFromGlb(...)
// 作用: 修改后 skinned loader 先走共享 catalog，支持按 key 精确提取单个 skinned submesh，并保留 merged 包装接口
struct GltfSkinnedMeshLoader {
    struct SkinnedMeshData: Equatable {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]
        var joints0: [SIMD4<UInt8>]
        var weights0: [SIMD4<Float>]
        var indices: [UInt32]
    }

    struct SkinnedTriangleMeshEntry: Equatable {
        var key: RenderGlbSubmeshKey
        var displayName: String
        var nodeName: String
        var meshName: String
        var nodeIndex: Int
        var meshIndex: Int
        var primitiveIndex: Int
        var modelGlobal: simd_float4x4
        var meshData: SkinnedMeshData

        var meshResource: RenderMeshResource { .glbSubmesh(key) }
    }

    static func loadSkinnedTriangleMeshEntriesFromGlb(resourceName: String) -> [SkinnedTriangleMeshEntry]? {
        guard let catalog = GltfSubmeshCatalog.load(resourceName: resourceName) else { return nil }
        return loadSkinnedTriangleMeshEntries(from: catalog)
    }

    static func loadSkinnedTriangleMeshEntryFromGlb(
        glb: GlbParser.Glb,
        assetName: String,
        key: RenderGlbSubmeshKey,
        debugName: String
    ) -> SkinnedTriangleMeshEntry? {
        guard let catalog = GltfSubmeshCatalog.load(glb: glb, assetName: assetName, debugName: debugName) else {
            return nil
        }
        return loadSkinnedTriangleMeshEntry(from: catalog, key: key)
    }

    static func loadMergedSkinnedTriangleMeshFromGlb(
        glb: GlbParser.Glb,
        assetName: String,
        debugName: String
    ) -> SkinnedMeshData? {
        guard let entries = loadSkinnedTriangleMeshEntriesFromGlb(glb: glb, assetName: assetName, debugName: debugName) else {
            return nil
        }
        return mergeSkinnedTriangleMeshEntries(entries, debugName: debugName)
    }
}
```

## 修改 4：`AssetManager` 的 `.glbSubmesh(...)` 从 merged fallback 切到 exact submesh GPU 加载

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: loadMeshGPU(resource:variant:), loadMergedGlbMeshGPU(resourceName:variant:debugName:labelStem:)
// 作用: 修改前 `.glbSubmesh(...)` 只是 identity 冻结，真正取 GPU mesh 时仍回退到整包 merged loader
private func loadMeshGPU(resource: RenderMeshResource, variant: MeshGPUVariant) -> MeshGPU? {
    switch resource {
    case .glb(let name):
        return loadMergedGlbMeshGPU(
            resourceName: name,
            variant: variant,
            debugName: "\(name).glb",
            labelStem: "Mesh.GLB"
        )

    case .glbSubmesh(let key):
        return loadMergedGlbMeshGPU(
            resourceName: key.assetName,
            variant: variant,
            debugName: "\(key.debugIdentityLabel).glb [phase0 merged fallback]",
            labelStem: "Mesh.GLB.Submesh"
        )

    // ... 省略 obj / stl / fbx ...
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: loadMeshGPU(resource:variant:), loadMergedGlbMeshGPU(...), loadExactGlbSubmeshGPU(...), makeGlbRigidMeshGPU(...), makeGlbSkinnedMeshGPU(...)
// 作用: 修改后 `.glbSubmesh(...)` 直接按 RenderGlbSubmeshKey 命中单个 rigid/skinned primitive，并生成对应 GPU buffer
private func loadMeshGPU(resource: RenderMeshResource, variant: MeshGPUVariant) -> MeshGPU? {
    switch resource {
    case .glb(let name):
        return loadMergedGlbMeshGPU(
            resourceName: name,
            variant: variant,
            debugName: "\(name).glb",
            labelStem: "Mesh.GLB"
        )

    case .glbSubmesh(let key):
        return loadExactGlbSubmeshGPU(
            key: key,
            variant: variant,
            debugName: "\(key.debugIdentityLabel).glb",
            labelStem: "Mesh.GLB.Submesh"
        )

    // ... 省略 obj / stl / fbx ...
    }
}

private func loadExactGlbSubmeshGPU(
    key: RenderGlbSubmeshKey,
    variant: MeshGPUVariant,
    debugName: String,
    labelStem: String
) -> MeshGPU? {
    guard let glb = getOrLoadGlbChunks(resourceName: key.assetName) else { return nil }

    switch variant {
    case .rigid:
        guard let entry = GltfMeshLoader.loadTriangleMeshEntryFromGlb(
            glb: glb,
            assetName: key.assetName,
            key: key,
            debugName: debugName
        ) else { return nil }
        return makeGlbRigidMeshGPU(
            parsed: entry.meshData,
            vertexLabel: "\(labelStem).Vertices",
            indexLabel: "\(labelStem).Indices"
        )

    case .skinned:
        guard let entry = GltfSkinnedMeshLoader.loadSkinnedTriangleMeshEntryFromGlb(
            glb: glb,
            assetName: key.assetName,
            key: key,
            debugName: debugName
        ) else { return nil }
        return makeGlbSkinnedMeshGPU(
            parsed: entry.meshData,
            vertexLabel: "\(labelStem).Skinned.Vertices",
            indexLabel: "\(labelStem).Skinned.Indices"
        )
    }
}
```

## 修改 5：`MotionEditorPhase1Runtime` 的 GLB panel 改为直接复用 catalog 元信息

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: GlbPanelRoot / GlbPanelScene / GlbPanelNode / GlbPanelMesh / GlbPanelPrimitive / GlbPanelAccessor,
//      loadGlbPreviewSnapshot(resourceName:assets:)
// 作用: 修改前 GLB panel 自己维护一套轻量 glTF JSON 结构，并在 runtime 里手写 scene/node/mesh/primitive 遍历
private struct GlbPanelRoot: Decodable {
    var scene: Int?
    var scenes: [GlbPanelScene]?
    var nodes: [GlbPanelNode]?
    var meshes: [GlbPanelMesh]?
    var accessors: [GlbPanelAccessor]?
}

private func loadGlbPreviewSnapshot(
    resourceName: String,
    assets: AssetManager
) -> (
    entries: [GlbPreviewMeshEntry],
    meshList: [MotionEditorToolState.GlbPreviewMeshListItem],
    logLines: [String]
)? {
    guard let glb = assets.getOrLoadGlbChunks(resourceName: resourceName) else {
        return nil
    }
    let root = try JSONDecoder().decode(GlbPanelRoot.self, from: glb.json)
    // ... runtime 在这里自己算 rootNodeIndices / orderedNodeIndices / trianglePrimitiveCount ...
    // ... 也在这里自己拼 displayName、meshResource、vertexCount、indexCount ...
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: loadGlbPreviewSnapshot(resourceName:assets:)
// 作用: 修改后 panel 快照直接消费 GltfSubmeshCatalog，删掉 runtime 内部那套重复 glTF 结构和遍历逻辑
private func loadGlbPreviewSnapshot(
    resourceName: String,
    assets: AssetManager
) -> (
    entries: [GlbPreviewMeshEntry],
    meshList: [MotionEditorToolState.GlbPreviewMeshListItem],
    logLines: [String]
)? {
    guard let glb = assets.getOrLoadGlbChunks(resourceName: resourceName) else {
        return nil
    }
    guard let catalog = GltfSubmeshCatalog.load(
        glb: glb,
        assetName: resourceName,
        debugName: "\(resourceName).glb"
    ) else {
        return nil
    }

    let entries = catalog.entries.enumerated().map { (idx, entry) in
        GlbPreviewMeshEntry(
            index: idx,
            meshResource: entry.meshResource,
            displayName: entry.displayName,
            triangleCount: entry.triangleCount,
            nodeName: entry.nodeName,
            meshName: entry.meshName,
            meshIndex: entry.meshIndex,
            primitiveIndex: entry.primitiveIndex,
            vertexCount: entry.vertexCount,
            indexCount: entry.indexCount
        )
    }

    var logLines: [String] = [
        "[GLBPanel] source=\(resourceName).glb",
        "[GLBPanel] roots=\(catalog.rootCount) visitedNodes=\(catalog.visitedNodeCount) trianglePrimitives=\(catalog.entries.count)",
    ]
    // ... 省略 meshList 和逐 entry 日志拼装 ...
}
```

## 验证

### Lints

- `ReadLints` 检查本次修改文件：无新增报错。

### 编译验证

```bash
# 文件路径: 项目根目录
# 函数: shell command
# 作用: 使用工作区内 DerivedData 做一次 Debug 构建，验证本次 Phase1 修改没有引入新的 Swift 编译问题
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" \
xcodebuild -project "GameEngine_Ver_1.xcodeproj" \
  -scheme "GameEngine_Ver_1" \
  -configuration Debug \
  -derivedDataPath ".build/DerivedData" \
  build
```

结果：

- `xcodebuild` 仍然失败在已知环境问题：`cannot execute tool 'metal' due to missing Metal Toolchain`。
- 在到达 `CompileMetalFile` 之前，没有出现新的 Swift 编译报错。

## 当前边界

- 这次 `Phase1` 已经让 `.glbSubmesh(...)` 对应真实的单个 mesh / primitive 几何数据，但 `RuntimeSkeletalAssetFacts` 的 `GLB` 侧仍然保留 `Phase0` 的 asset-level merged 兼容模型；真正的多 mesh runtime asset facts 进入 `方案2 Phase2` 再做。
- `GltfSubmeshCatalog` 目前仍只关注 `TRIANGLES` primitive，材质、纹理、morph target、animation 仍不在这一阶段的 extractor 范围内。
- merged API 还保留着，目的是让旧调用方继续工作；当前代码已经把它们降成 “基于 per-submesh extractor 的兼容包装层”。
