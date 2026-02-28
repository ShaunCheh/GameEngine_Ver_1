20260228_235800

## 目标（方案C PhaseD）

实现资产系统的**可观测性**（Menu 面板展示缓存统计），并提供一个 DEBUG 下的“清空资产缓存”动作用于验证缓存命中/失效路径是否正确。

## 修改前

- `AssetManager.statsSnapshot()` 只输出 `meshGpu/blob/glbChunks` 三类统计，不包含 PhaseC 新增的派生资源缓存（骨架线/蒙皮/动画/碰撞等）。
- 菜单（`MenuScene`）没有资产统计入口，无法在运行时确认：\n
  - 是否命中缓存\n
  - 是否发生失败黑名单\n
  - `.glb` 是否只 parse 一次\n
  - MeshGPU/Blob/Chunks 的估算内存规模
- 没有“清缓存”入口，不便于做回归验证（比如清空后再触发加载，观察 misses/hits 的变化）。

## 修改后（关键改动）

### 1) 扩展 `StatsSnapshot`：纳入派生资源缓存统计

```swift
// GameEngine_Ver_1/Assets/AssetManager.swift
// struct StatsSnapshot
// 功能：让菜单面板能完整展示 PhaseC 的派生资源缓存状态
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
    var skeletonLines: CacheStats
    var skinningData: CacheStats
    var skeletonDebug: CacheStats
    var animationClips: CacheStats
    var nodeGraph: CacheStats
    var collisionProxies: CacheStats
}
```

### 2) 为派生资源缓存增加计数器（hits/misses/failures）

```swift
// GameEngine_Ver_1/Assets/AssetManager.swift
// func getOrLoadSkinningData(resourceName:)
// 功能：派生资源读取也具备命中/未命中/失败计数（便于定位“重复加载/失败黑名单”的问题）
func getOrLoadSkinningData(resourceName: String) -> GltfSkinningLoader.SkinningData? {
    if let cached = skinningDataCache[resourceName] { skinningDataCounters.hits += 1; return cached }
    if skinningDataFailed.contains(resourceName) { skinningDataCounters.failures += 1; return nil }
    skinningDataCounters.misses += 1
    // ...
    return nil
}
```

### 3) 新增 `resetAllCaches()`：清空所有缓存 + 失败黑名单 + 计数器

```swift
// GameEngine_Ver_1/Assets/AssetManager.swift
// func resetAllCaches()
// 功能：DEBUG 验证用——清空后重新触发加载，观察 stats 变化
func resetAllCaches() {
    // meshGpu/blob/glbChunks + derived caches + failed sets + counters
}
```

### 4) 菜单新增“资产 / Assets”面板：展示 stats + DEBUG 清缓存按钮

说明：由于 `DebugMenuNode` 目前没有“纯文本 label”节点类型，这里使用 `.action(run: {})` 作为只读信息行（点击无副作用）。

```swift
// GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift
// func buildUI(ui:ctx:)
// 功能：新增 DebugMenuSection，用于显示资产缓存统计与（DEBUG）清缓存动作
sections.append(DebugMenuSection(
    id: "menu.assets",
    title: "资产 / Assets",
    order: 5,
    nodes: { [assets = ctx.assets] in
        let s = assets.statsSnapshot()
        // ... 组装只读行 ...
#if DEBUG
        return [
            // ... stats lines ...
            .action(id: "menu.assets.action.resetAllCaches",
                    title: "清空资产缓存 / Clear Asset Caches",
                    run: { assets.resetAllCaches() })
        ]
#else
        return [ /* ... stats lines ... */ ]
#endif
    }
))
```

## 备注

- `estimatedBytes`：目前对 `MeshGPU/Blob/GLB chunks` 使用了可计算的估算（buffer.length / Data.count）。\n
  对派生资源的 `estimatedBytes` 暂为 0（后续可按结构体字段估算或按对象数量估算）。

## 文件清单

- 修改：`GameEngine_Ver_1/Assets/AssetManager.swift`
- 修改：`GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift`

