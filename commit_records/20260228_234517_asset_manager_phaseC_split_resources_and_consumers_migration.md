20260228_234517

## 目标（方案C PhaseC）

把 glTF 模型资产从 `.glb` “分裂”出来的资源（骨架线、skinning、骨架 debug、动画 clips/nodeGraph、碰撞代理 COL_*）纳入 **AssetManager 集中加载与缓存**，并迁移主要消费者（Renderer / Scenes / Systems）使用 `AssetManager`，消除各处对 `Bundle.main + Data(contentsOf:) + GlbParser.parse` 的重复依赖。

本记录也包含实施过程中遇到的两处编译错误与修复。

## 修改前（问题/现状）

- 多个 loader（`GltfSkeletonLoader/GltfSkinningLoader/GltfSkeletonDebugLoader/GltfAnimationLoader/GltfCollisionProxyLoader`）都直接：
  - `Bundle.main.url(...)`
  - `Data(contentsOf:)`
  - `GlbParser.parse(data)`
  造成同一个 `.glb` 在一帧/多系统里被反复 IO 与 parse。
- 动画 loader 内部使用 static cache（全局状态），cache owner 不清晰。
- 系统侧还存在分散缓存：
  - `World.ragdolls.cachedSkeletonLines/cachedSkinningData`
  - `Renderer.skeletonDebugCache`
- Scene `update(...)` 不接收 `AssetManager`，导致系统调用链无法显式依赖资产系统（只能继续各自 loader/缓存）。

## 修改后（关键实现）

### 1) Loader 增加 Data/Glb 解析入口（解除 Bundle 强耦合）

以下 loader 均新增 `data:` 与/或 `glb:` 入口，`resourceName:` 仅作为兼容包装，内部转调新入口：

- `GameEngine_Ver_1/Gltf/GltfSkeletonLoader.swift`
- `GameEngine_Ver_1/Gltf/GltfSkinningLoader.swift`
- `GameEngine_Ver_1/Gltf/GltfSkeletonDebugLoader.swift`
- `GameEngine_Ver_1/Gltf/GltfCollisionProxyLoader.swift`
- `GameEngine_Ver_1/Gltf/GltfAnimationLoader.swift`

示例（骨架线）：

```swift
// GameEngine_Ver_1/Gltf/GltfSkeletonLoader.swift
// static func loadSkeletonLinesFromGlb(data:debugName:)
// static func loadSkeletonLinesFromGlb(glb:debugName:)
static func loadSkeletonLinesFromGlb(data: Data, debugName: String) -> SkeletonLines? {
    let glb = try GlbParser.parse(data)
    return loadSkeletonLinesFromGlb(glb: glb, debugName: debugName)
}
```

### 2) AssetManager 增加派生资源缓存 API（cache owner 收敛）

在 `AssetManager` 内新增派生资源缓存与统一 API，内部都复用 PhaseB 的 `getOrLoadGlbChunks(...)`，确保 **GLB parse 最多一次**：

```swift
// GameEngine_Ver_1/Assets/AssetManager.swift
// func getOrLoadSkeletonLines(resourceName:)
// func getOrLoadSkinningData(resourceName:)
// func getOrLoadSkeletonDebugData(resourceName:)
// func getOrLoadAnimationClips(resourceName:)
// func getOrLoadNodeGraph(resourceName:)
// func getOrLoadCollisionProxies(resourceName:namePrefix:)
func getOrLoadSkinningData(resourceName: String) -> GltfSkinningLoader.SkinningData? {
    guard let glb = getOrLoadGlbChunks(resourceName: resourceName) else { return nil }
    return GltfSkinningLoader.loadSkinningDataFromGlb(glb: glb, debugName: "\(resourceName).glb")
}
```

### 3) 消费者迁移（Renderer / Scenes / Systems）

#### 3.1 Renderer：移除自身 skeletonDebugCache，改走 AssetManager

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// private func getOrLoadSkeletonDebugData(_:)
private func getOrLoadSkeletonDebugData(_ resource: RenderMeshResource) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    guard case .glb(let name) = resource else { return nil }
    return assets.getOrLoadSkeletonDebugData(resourceName: name)
}
```

并将 `getOrLoadRestPoseJointMatrices` 的 fallback skinning 数据改为 `assets.getOrLoadSkinningData(...)`（不再直接调用 `GltfSkinningLoader.loadSkinningDataFromGlb(resourceName:)`）。

#### 3.2 Scene update 链路：`GameScene.update` 增加 `assets` 参数

目的：让系统层（ragdoll/locomotion 等）可以显式依赖 `AssetManager`，不再去读 Bundle。

```swift
// GameEngine_Ver_1/Runtime/Scenes/GameScene.swift
// protocol GameScene
func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect, assets: AssetManager)
```

并在 SceneStack 调用点透传：

```swift
// GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift
// func tickFrame(ctx:)
s.update(input: sceneInput, viewportRectPxTopLeft: mainViewportRectPx, assets: ctx.assets)
```

所有 Scene 实现（`MenuScene/Nier2BScene/CubeDemoScene/Nier2BSkeletonViewerScene/...`）同步更新签名并保持行为不变（未使用处用 `_ = assets`）。

#### 3.3 Systems：Ragdoll/Locomotion 由 AssetManager 提供派生资源

```swift
// GameEngine_Ver_1/Systems/RagdollPoseSystem.swift
// static func step(world:assets:)
guard let skel = assets.getOrLoadSkeletonLines(resourceName: name),
      let skin = assets.getOrLoadSkinningData(resourceName: name)
else { continue }
```

```swift
// GameEngine_Ver_1/Systems/LocomotionAnimationSystem.swift
// static func step(world:assets:entity:dt:speedXY:)
guard let clips = assets.getOrLoadAnimationClips(resourceName: name),
      let graph = assets.getOrLoadNodeGraph(resourceName: name)
else { /* ... */ }
let trsByNode = GltfAnimationLoader.sampleTRSByNode(clips: clips, clipIndex: clipIndex, tSec: anim.t)
```

#### 3.4 RagdollBuildSystem：构建时从 AssetManager 获取 skeleton lines

```swift
// GameEngine_Ver_1/Systems/RagdollBuildSystem.swift
// static func buildFromGlbSkeleton(world:assets:owner:glbResourceName:...)
guard let skel = assets.getOrLoadSkeletonLines(resourceName: glbResourceName) else { return nil }
```

#### 3.5 Nier2BScene/CubeDemoScene：init() 无 assets，改为 update 懒初始化（不再 Bundle 读 glb）

由于 `init()` 不接收 `assets`，因此将以下“派生资源初始化”移动到首帧 `update(..., assets:)`：

- `COL_*` 碰撞代理（`getOrLoadCollisionProxies`）
- 动画 clip 索引解析（`getOrLoadAnimationClips` + `findFirstClipIndex(clips:...)`）
- `CubeDemoScene` 的 ragdoll build（`RagdollBuildSystem.buildFromGlbSkeleton(... assets: ...)`）

## 编译错误与修复

### 错误 1：`GltfCollisionProxyLoader.swift` 作用域内找不到 `resourceName`

现象：`Cannot find 'resourceName' in scope`

原因：新增 `glb:debugName:` 入口后，某条 debug log 仍引用旧变量 `resourceName`。

修复：改用当前作用域参数 `debugName`。

```swift
// GameEngine_Ver_1/Gltf/GltfCollisionProxyLoader.swift
// static func loadBoxProxiesFromGlb(glb:debugName:namePrefix:)
print("[GltfCollisionProxyLoader] no proxies found with prefix '\\(namePrefix)' in \\(debugName)")
```

### 错误 2：`Nier2BScene.swift` 使用 `assets` 但未传入

现象：`Cannot find 'assets' in scope`

原因：`LocomotionAnimationSystem.step(... assets: ...)` 调用发生在 `updateThirdPerson(...)` 内，但该函数签名未接收 `assets`。

修复：把 `assets` 沿调用链显式传入 `updateThirdPerson(input:dt:assets:)`。

```swift
// GameEngine_Ver_1/Runtime/Nier2BScene.swift
// update(...) -> updateThirdPerson(input:dt:assets:)
updateThirdPerson(input: input, dt: dt, assets: assets)
```

## 文件清单（本次涉及）

- `GameEngine_Ver_1/Assets/AssetManager.swift`
- `GameEngine_Ver_1/Gltf/GltfAnimationLoader.swift`
- `GameEngine_Ver_1/Gltf/GltfCollisionProxyLoader.swift`
- `GameEngine_Ver_1/Gltf/GltfSkeletonDebugLoader.swift`
- `GameEngine_Ver_1/Gltf/GltfSkeletonLoader.swift`
- `GameEngine_Ver_1/Gltf/GltfSkinningLoader.swift`
- `GameEngine_Ver_1/Rendering/Renderer.swift`
- `GameEngine_Ver_1/Runtime/*`（Scenes + SceneStack + Nier2B/CubeDemo）
- `GameEngine_Ver_1/Systems/*`（RagdollPose/Locomotion/RagdollBuild）

