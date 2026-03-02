20260302_162511_phase5_bundle_asset_locator_fallback_for_sharedhost_models

## 目的

确保 `AssetManager` 能在 App Bundle 内稳定定位到 `fbx-nier.glb`（以及后续共享模型 `.glb/.stl/.obj`），避免 MotionEditor/Game 在运行时因资源目录结构变化而加载失败。

本阶段聚焦 **Bundle 查找策略**（`BundleAssetLocator`），不改变 runtime 侧的资源命名方式：仍使用逻辑名 `fbx-nier` + 扩展名 `glb`。

## 背景与问题

在方案 A 的文件树下，模型放在：

```text
# File: GameEngine_Ver_1/SharedHost/Assets/Models/Raw/fbx-nier.glb
# Purpose: Game 与 MotionEditor 共享的原始模型资源
```

`AssetManager.getOrLoadBlob(name:ext:)` 通过 `AssetLocator.urlForBundleResource(name:ext:)` 找到 bundle 内资源 URL：

- 逻辑名：`name = "fbx-nier"`
- 扩展名：`ext = "glb"`
- 期望映射到：`fbx-nier.glb`

但在启用 `PBXFileSystemSynchronizedRootGroup` 的情况下，Xcode 复制资源进 App Bundle 时 **可能保留源目录结构**，导致资源实际位于 bundle 的某个子目录（例如 `SharedHost/Assets/Models/Raw`）而不是 bundle root，从而出现“找不到资源”的风险。

## 修改前

`BundleAssetLocator` 只尝试：

- bundle root
- `subdirectory: "GameEngine_Ver_1"`（旧的单一 fallback）

```swift
// File: GameEngine_Ver_1/SharedHost/Assets/AssetIO.swift
// Struct: BundleAssetLocator
// Function: urlForBundleResource(name:ext:)
// Purpose: 仅支持 bundle root + "GameEngine_Ver_1" 子目录查找
struct BundleAssetLocator: AssetLocator {
    func urlForBundleResource(name: String, ext: String) -> URL? {
        // Try bundle root first, then try the "GameEngine_Ver_1" subdirectory (Xcode may preserve folder structure).
        Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "GameEngine_Ver_1")
    }
}
```

## 修改后

`BundleAssetLocator` 增加一组 **固定、可控、可注入** 的候选子目录列表，按顺序尝试：

- bundle root（快速路径）
- `GameEngine_Ver_1`（保留原有 fallback）
- `SharedHost/Assets/Models/Raw`
- `GameEngine_Ver_1/SharedHost/Assets/Models/Raw`

从而兼容资源被复制到不同 bundle 子目录的情况。

```swift
// File: GameEngine_Ver_1/SharedHost/Assets/AssetIO.swift
// Struct: BundleAssetLocator
// Function: urlForBundleResource(name:ext:)
// Purpose:
// - 先查 bundle root（最快）
// - 再按候选子目录列表逐一查找（兼容 Xcode 保留目录结构的资源拷贝）
struct BundleAssetLocator: AssetLocator {
    private let subdirectories: [String]

    init(subdirectories: [String] = BundleAssetLocator.defaultSubdirectories) {
        self.subdirectories = subdirectories
    }

    func urlForBundleResource(name: String, ext: String) -> URL? {
        if let u = Bundle.main.url(forResource: name, withExtension: ext) { return u }
        for dir in subdirectories {
            if let u = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: dir) { return u }
        }
        return nil
    }

    private static let defaultSubdirectories: [String] = [
        "GameEngine_Ver_1",
        "SharedHost/Assets/Models/Raw",
        "GameEngine_Ver_1/SharedHost/Assets/Models/Raw",
    ]
}
```

## 行为变化（验收点）

- `AssetManager.getOrLoadBlob(name: "fbx-nier", ext: "glb")` 能在以下任一 bundle 布局下成功定位：
  - `Resources/fbx-nier.glb`
  - `Resources/GameEngine_Ver_1/fbx-nier.glb`
  - `Resources/SharedHost/Assets/Models/Raw/fbx-nier.glb`
  - `Resources/GameEngine_Ver_1/SharedHost/Assets/Models/Raw/fbx-nier.glb`

