# 20260310_154116_fbx_temp_to_fbx_resource_rename

## 背景

这次修改的目标很集中：把 `MotionEditor` / `AssetManager` / `Renderer` 这条 FBX 预览链路里的运行时 mesh 资源命名，从 `.fbxTemp(name:)` 统一改成 `.fbx(name:)`。

这次修改只处理 **FBX mesh resource identity** 的命名统一，不涉及 `ImportedSkeletonAssetHandle(rawValue: "fbxImport:...")` 这条 skeletal asset handle 的命名。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次记录文件名使用的时间戳
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260310_154116`

## 修改文件

- `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
- `GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- `GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift`

## 修改 1：统一 `RenderMeshResource` 的 FBX case 命名

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: N/A（类型定义 RenderMeshResource）
// 作用: 定义渲染器可识别的 mesh 资源类型；FBX 预览资源此前仍使用 fbxTemp 命名
enum RenderMeshResource: Hashable {
    case obj(name: String)
    case stl(name: String)
    /// glTF binary container.
    case glb(name: String)
    /// In-memory mesh uploaded via `AssetManager` (used for FBX Phase 1 preview).
    case fbxTemp(name: String)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: N/A（类型定义 RenderMeshResource）
// 作用: 统一 FBX 预览 mesh 的运行时资源命名，去掉 temp 语义
enum RenderMeshResource: Hashable {
    case obj(name: String)
    case stl(name: String)
    /// glTF binary container.
    case glb(name: String)
    /// In-memory mesh uploaded via `AssetManager` (used for FBX Phase 1 preview).
    case fbx(name: String)
}
```

## 修改 2：同步重命名 `AssetManager` 里的 FBX mesh 缓存和注册接口

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: setFbxTempMesh(name:mesh:), setFbxTempSkinnedMesh(name:mesh:)
// 作用: 注册 FBX preview 的 rigid/skinned mesh，并通过 .fbxTemp(name:) 失效对应 GPU cache
private var fbxTempMeshes: [String: FBXMeshExtractor.MeshData] = [:]
private var fbxTempSkinnedMeshes: [String: FBXSkinningExtractor.SkinnedMeshData] = [:]

func setFbxTempMesh(name: String, mesh: FBXMeshExtractor.MeshData) {
    fbxTempMeshes[name] = mesh
    let key = MeshGPUKey(resource: .fbxTemp(name: name), variant: .rigid)
    meshGpuCache[key] = nil
    meshGpuFailed.remove(key)
}

func setFbxTempSkinnedMesh(name: String, mesh: FBXSkinningExtractor.SkinnedMeshData) {
    fbxTempSkinnedMeshes[name] = mesh
    let key = MeshGPUKey(resource: .fbxTemp(name: name), variant: .skinned)
    meshGpuCache[key] = nil
    meshGpuFailed.remove(key)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: setFbxMesh(name:mesh:), setFbxSkinnedMesh(name:mesh:)
// 作用: 注册 FBX preview 的 rigid/skinned mesh，并通过 .fbx(name:) 失效对应 GPU cache
private var fbxMeshes: [String: FBXMeshExtractor.MeshData] = [:]
private var fbxSkinnedMeshes: [String: FBXSkinningExtractor.SkinnedMeshData] = [:]

func setFbxMesh(name: String, mesh: FBXMeshExtractor.MeshData) {
    fbxMeshes[name] = mesh
    let key = MeshGPUKey(resource: .fbx(name: name), variant: .rigid)
    meshGpuCache[key] = nil
    meshGpuFailed.remove(key)
}

func setFbxSkinnedMesh(name: String, mesh: FBXSkinningExtractor.SkinnedMeshData) {
    fbxSkinnedMeshes[name] = mesh
    let key = MeshGPUKey(resource: .fbx(name: name), variant: .skinned)
    meshGpuCache[key] = nil
    meshGpuFailed.remove(key)
}
```

## 修改 3：同步修改 `AssetManager.loadMeshGPU(...)` 的 FBX 分支

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: loadMeshGPU(resource:variant:)
// 作用: 按 RenderMeshResource 分支把 FBX 内存 mesh 转成 GPU buffer；此前分支仍匹配 .fbxTemp
case .fbxTemp(let name):
    switch variant {
    case .rigid:
        guard let mesh = fbxTempMeshes[name] else { return nil }
        // ... 省略顶点打包逻辑
        return makeMeshBuffers(vertices: vertices, indices: mesh.indices,
                               vertexLabel: "Mesh.FBXTemp.Vertices", indexLabel: "Mesh.FBXTemp.Indices")

    case .skinned:
        guard let mesh = fbxTempSkinnedMeshes[name] else { return nil }
        // ... 省略顶点打包逻辑
        return makeMeshBuffersSkinned(vertices: vertices, indices: mesh.indices,
                                      vertexLabel: "Mesh.FBXTemp.Skinned.Vertices", indexLabel: "Mesh.FBXTemp.Skinned.Indices")
    }
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: loadMeshGPU(resource:variant:)
// 作用: 改为匹配 .fbx(name:) 并读取新的 fbxMeshes/fbxSkinnedMeshes 缓存；GPU label 也同步去掉 Temp
case .fbx(let name):
    switch variant {
    case .rigid:
        guard let mesh = fbxMeshes[name] else { return nil }
        // ... 省略顶点打包逻辑
        return makeMeshBuffers(vertices: vertices, indices: mesh.indices,
                               vertexLabel: "Mesh.FBX.Vertices", indexLabel: "Mesh.FBX.Indices")

    case .skinned:
        guard let mesh = fbxSkinnedMeshes[name] else { return nil }
        // ... 省略顶点打包逻辑
        return makeMeshBuffersSkinned(vertices: vertices, indices: mesh.indices,
                                      vertexLabel: "Mesh.FBX.Skinned.Vertices", indexLabel: "Mesh.FBX.Skinned.Indices")
    }
```

## 修改 4：同步修改 `MotionEditorPhase1Runtime` 对 FBX preview 资源的包装与注册调用

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: fbxPreviewResource(named:), runFbxImportA2_2A(tools:assets:)
// 作用: 生成 FBX preview 的 RenderMeshResource，并在导入时注册 rigid/skinned mesh
private func fbxPreviewResource(named name: String) -> RenderMeshResource {
    .fbxTemp(name: name)
}

// 导入成功后，把每个 Geometry 的提取结果注册到 AssetManager
assets.setFbxTempMesh(name: tempName, mesh: one.mesh)
let resource = fbxPreviewResource(named: tempName)

// 若存在 skeleton，则继续注册 skinned mesh
assets.setFbxTempSkinnedMesh(name: tempName, mesh: skinnedMesh)
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: fbxPreviewResource(named:), runFbxImportA2_2A(tools:assets:)
// 作用: 统一 FBX preview resource 为 .fbx(name:)，并调用新的 AssetManager 注册接口
private func fbxPreviewResource(named name: String) -> RenderMeshResource {
    .fbx(name: name)
}

// 导入成功后，把每个 Geometry 的提取结果注册到 AssetManager
assets.setFbxMesh(name: tempName, mesh: one.mesh)
let resource = fbxPreviewResource(named: tempName)

// 若存在 skeleton，则继续注册 skinned mesh
assets.setFbxSkinnedMesh(name: tempName, mesh: skinnedMesh)
```

## 修改 5：同步修改运行时日志文本，避免调试输出继续保留旧命名

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(tools:assets:)
// 作用: 导入 FBX 后输出当前选中 preview mesh 的资源名；此前日志仍打印 .fbxTemp(name:)
tools.appendFbxImportLogLine(
    "[FBXMesh] runId=\(runId) #\(i) WARN gpuLoadFailed resource=.fbxTemp(name: \"\(tempName)\") ..."
)

tools.appendFbxImportLogLine(
    "[FBXMesh] selectedPreviewIndex=\(s) resource=.fbxTemp(name: \"\(fbxPreviewMeshes[s].name)\")"
)
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(tools:assets:)
// 作用: 调试日志与真实运行时资源名保持一致，统一打印 .fbx(name:)
tools.appendFbxImportLogLine(
    "[FBXMesh] runId=\(runId) #\(i) WARN gpuLoadFailed resource=.fbx(name: \"\(tempName)\") ..."
)

tools.appendFbxImportLogLine(
    "[FBXMesh] selectedPreviewIndex=\(s) resource=.fbx(name: \"\(fbxPreviewMeshes[s].name)\")"
)
```

## 修改 6：同步修改说明性注释，避免文档语义落后于实现

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: N/A（类型定义 FbxPreviewMeshListItem）
// 作用: 说明 UI mesh list 中 resourceName 字段的语义；此前注释仍引用 .fbxTemp(name:)
struct FbxPreviewMeshListItem: Equatable {
    var index: Int
    /// `RenderMeshResource.fbxTemp(name:)` name.
    var resourceName: String
}
```

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// 函数: N/A（类型定义 ImportedSkeletonAssetMeshEntry）
// 作用: 说明 imported skeletal asset 里 meshResource 的身份；此前注释仍引用 .fbxTemp(name:)
struct ImportedSkeletonAssetMeshEntry: Equatable {
    var meshName: String
    /// Existing GPU mesh identity. Phase 0 keeps using `.fbxTemp(name:)`.
    var meshResource: RenderMeshResource
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: N/A（类型定义 FbxPreviewMeshListItem）
// 作用: 让 UI 状态说明与当前运行时 resource identity 保持一致
struct FbxPreviewMeshListItem: Equatable {
    var index: Int
    /// `RenderMeshResource.fbx(name:)` name.
    var resourceName: String
}
```

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// 函数: N/A（类型定义 ImportedSkeletonAssetMeshEntry）
// 作用: 让 imported skeletal asset 的 mesh identity 注释与当前实现保持一致
struct ImportedSkeletonAssetMeshEntry: Equatable {
    var meshName: String
    /// Existing GPU mesh identity. Phase 0 keeps using `.fbx(name:)`.
    var meshResource: RenderMeshResource
}
```

## 本次未改动的部分

这次修改没有改动 imported skeletal asset handle 的命名，因此 `fbxImport:...` 仍然保持不变：

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(tools:assets:)
// 作用: 为一次 FBX 导入注册 imported skeletal asset；handle 命名这次保持不变
let handle = ImportedSkeletonAssetHandle(rawValue: "fbxImport:\(debugName)")
```

## 验证

### 源码命名检索

```bash
# 文件路径: workspace search
# 函数: rg
# 作用: 检查 Swift 源码里是否还残留 fbxTemp / FBXTemp 旧命名
rg "fbxTemp|FBXTemp" GameEngine_Ver_1 --glob "*.swift"
```

结果：无匹配。

### 说明

本次只完成了源码级 rename 与文本级一致性收口。

由于当前环境的 `xcodebuild` 指向的是 `CommandLineTools`，不是完整 Xcode，因此本记录没有附带编译通过结果。
