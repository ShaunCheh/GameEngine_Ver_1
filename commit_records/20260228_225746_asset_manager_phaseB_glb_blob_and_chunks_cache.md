20260228_225746

## 目标

实现方案C PhaseB：

- (2) 在 `AssetManager` 内新增 **GLB 原始数据（blob / Data）缓存**，统一通过 `AssetLocator/AssetIO` 读取并缓存
- (3) 在 `AssetManager` 内新增 **GLB chunks 缓存**（`GlbParser.Glb`：JSON chunk + BIN chunk），避免同一 `.glb` 被多处重复 `GlbParser.parse`
- 为后续 PhaseD（菜单里展示资产统计）提前准备：提供一个只读 `statsSnapshot()` 快照接口（命中/失败/条目数/字节数估算）

## 修改前

- `AssetManager` 只缓存 `MeshGPU`，`.glb` 的构建路径在 `loadMeshGPU` 内部直接 `locator.urlForBundleResource(...)` + `io.readData(...)`，意味着：\n
  - 同一个 `.glb` 被多次请求时会重复 IO\n
  - 后续其它分裂资源（骨架/动画/碰撞）接入时，会再次各自 `Data(contentsOf:)` + `GlbParser.parse`
- 没有统一的“原始数据入口”与“chunks 入口”，也没有 cache 命中统计，难以做可观测性与后续扩展（远端/本地路径）。

## 修改后（关键改动）

### 1) 新增 `AssetBlobKey` + blob cache + `getOrLoadBlob`

```swift
// GameEngine_Ver_1/Assets/AssetManager.swift
// struct AssetBlobKey
// func getOrLoadBlob(name:ext:)
// 功能：统一读取任意资源 blob（当前主要用于 glb），并缓存/失败黑名单/计数
struct AssetBlobKey: Hashable {
    var name: String
    var ext: String
}

func getOrLoadBlob(name: String, ext: String) -> Data? {
    // 1) 命中 cache 直接返回（计 hits）
    // 2) 命中失败黑名单直接返回 nil（计 failures）
    // 3) 通过 locator->url + io->Data 读取并缓存（计 misses）
    // 4) 读取失败则加入失败黑名单（计 failures）
    return nil
}
```

### 2) 新增 GLB chunks cache + `getOrLoadGlbChunks`

```swift
// GameEngine_Ver_1/Assets/AssetManager.swift
// func getOrLoadGlbChunks(resourceName:)
// 功能：基于 blob cache 解析并缓存 glb chunks，保证同名 glb 的 GlbParser.parse 最多一次
func getOrLoadGlbChunks(resourceName: String) -> GlbParser.Glb? {
    // 1) 命中 glbChunksCache => 返回（hits）
    // 2) 命中 glbChunksFailed => nil（failures）
    // 3) getOrLoadBlob(name:resourceName, ext:\"glb\") => Data
    // 4) GlbParser.parse(data) => Glb(json/bin)，缓存并返回（misses）
    return nil
}
```

### 3) 新增统计快照 `statsSnapshot()`（为 PhaseD 直接提供数据源）

```swift
// GameEngine_Ver_1/Assets/AssetManager.swift
// struct StatsSnapshot
// func statsSnapshot()
// 功能：输出 cache 条目数、命中/未命中/失败计数、以及粗略字节数估算（Data.count / MTLBuffer.length）
struct StatsSnapshot: Equatable {
    struct CacheStats: Equatable {
        var hits: Int
        var misses: Int
        var failures: Int
        var entries: Int
        var failedKeys: Int
        var estimatedBytes: Int
    }
    var meshGpu: CacheStats
    var blob: CacheStats
    var glbChunks: CacheStats
}
```

### 4) `.glb` 的 MeshGPU 构建路径改为复用 blob cache（消除重复 IO）

```swift
// GameEngine_Ver_1/Assets/AssetManager.swift
// func loadMeshGPU(resource:variant:)
// 功能：glb 数据读取改为 getOrLoadBlob，统一入口 + 复用缓存
case .glb(let name):
    guard let data = getOrLoadBlob(name: name, ext: "glb") else { return nil }
    // 后续继续走 GltfMeshLoader/GltfSkinnedMeshLoader 的 Data 解析入口
```

## 文件清单

- 修改：`GameEngine_Ver_1/Assets/AssetManager.swift`

