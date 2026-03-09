---
name: 方案1_Renderer统一facts
overview: 将 imported FBX 在 Renderer 中的 skeleton 取数收口到统一的 ImportedSkeletonAssetFacts，同时保持现有 per-mesh palette / skinning 契约不变，修复 FBX 骨架显示与点击空间不一致问题。
todos:
  - id: renderer-imported-skeleton-adapter
    content: 在 Renderer 中新增 imported skeleton adapter，统一从 ImportedSkeletonAssetFacts + per-mesh skinning 生成当前 mesh 可消费的 skeleton debug
    status: completed
  - id: renderer-unify-imported-entrypoints
    content: 将 getOrLoadSkeletonDebugData/getOrLoadRestPoseJointMatrices 收口到统一 imported adapter，消除 renderer 内第二份 imported 真源
    status: completed
  - id: motioneditor-regression-check
    content: 核对 MotionEditor 的 skinned preview picking/gizmo 与 renderer 显示空间一致，并补最小诊断验证 hover/click 恢复
    status: completed
isProject: false
---

# 方案1：让 Renderer 收口到统一 Imported Skeleton Facts

## 目标

让 imported `FBX` 在 `Renderer`、`GizmoController`、`MotionEditor` 三侧最终使用同一份资产级 skeleton 真源，消除“显示骨架”和“点击/编辑骨架”空间不一致的问题，同时不破坏现有 `jointMatricesModel` 与 per-mesh palette 的消费契约。

## 现状结论

- `MotionEditorSkeletonGizmoController` 已经优先读取 `ImportedSkeletonAssetFacts.skeletonDebug`：
  - [GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)
- `Renderer` 仍然对 imported `.fbxTemp(...)` 走 per-mesh `skinning -> SkeletonDebugData` 临时拼装：
  - [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)
- `ImportedSkeletonAssetFacts.skeletonDebug` 在导入时注册的是资产级全局骨架：
  - [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)

```swift
// /Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: makeImportedSkeletonDebugData(...)
// 现状: Renderer 对 imported FBX 仍使用 per-mesh skinning 临时合成 skeleton debug
private func makeImportedSkeletonDebugData(_ resource: RenderMeshResource) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    guard let imported = assets.getImportedMeshSkinningFacts(for: resource) else { return nil }
    let skin = imported.skinning
    // ...
    return GltfSkeletonDebugLoader.SkeletonDebugData(
        jointNodes: Array(0..<jointCount),
        jointParents: skin.jointParents,
        jointBindPositionsModel: bindPos,
        jointBindGlobalsModel: skin.jointBindGlobalsModel,
        inverseBindMatrices: skin.inverseBindMatrices,
        jointMatricesRestPose: skin.jointMatricesRestPose
    )
}
```

## 关键设计

不能直接让 `Renderer` 无脑返回 `ImportedSkeletonAssetFacts.skeletonDebug`，因为：

- `ImportedSkeletonAssetFacts.skeletonDebug` 当前是资产级全局空间
- `Renderer` 现有 imported mesh 渲染、gizmo overlay、skeleton solids 与 `jointMatricesModel` 的组合，默认按当前 mesh 的 MODEL 空间解释

所以本次按“统一真源 + 入口适配”的方式改：

1. `Renderer` 新增 imported skeleton 解析 helper：优先取 `ImportedSkeletonAssetFacts.skeletonDebug`
2. 基于当前 `meshResource` 的 `ImportedMeshSkinningFacts.skinning.meshInvBindGlobal`，把 asset-level globals 受控转换到当前 mesh MODEL 空间
3. `Renderer.getOrLoadSkeletonDebugData(_:)` 与 `getOrLoadRestPoseJointMatrices(_:)` 都改走该统一 helper
4. 保持所有下游 draw path 继续吃原有 `SkeletonDebugData` / `jointMatricesModel` 形状，不扩大改动面

```mermaid
flowchart LR
    importedAsset["ImportedSkeletonAssetFacts.skeletonDebug<br/>asset-level globals"] --> rendererAdapter["Renderer imported skeleton adapter"]
    importedSkin["ImportedMeshSkinningFacts.skinning<br/>meshInvBindGlobal + inverseBind"] --> rendererAdapter
    rendererAdapter --> meshDebug["mesh-local SkeletonDebugData"]
    meshDebug --> rendererDraw["skeleton draw / gizmo overlay / picking"]
    importedAsset --> gizmoController["MotionEditorSkeletonGizmoController"]
```



## 实施步骤

### 1. 在 Renderer 内建立“统一 imported skeleton adapter”

修改 [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)：

- 新增 helper，优先读取：
  - `assets.getImportedSkeletonDebugFacts(for: resource)`
  - `assets.getImportedMeshSkinningFacts(for: resource)`
- 用 `meshInvBindGlobal` 将 asset-level `jointBindGlobalsModel` 投影到当前 mesh MODEL 空间
- 同步重建：
  - `jointBindPositionsModel`
  - `inverseBindMatrices`
  - `jointMatricesRestPose`
- 只在 imported 资源路径上生效；`glb` 路径保持不变

### 2. 收口 Renderer 的 skeleton / rest pose 入口

继续修改 [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)：

- `getOrLoadSkeletonDebugData(_:)` 改成：
  - 先走新 adapter
  - 再 fallback 旧逻辑或 `glb`
- `getOrLoadRestPoseJointMatrices(_:)` 改成优先从同一份 adapted imported skeleton facts 推导/读取
- 删除或降级 `makeImportedSkeletonDebugData(_:)`，避免 renderer 内再偷偷吃另一份 per-mesh 真源

### 3. 校验 MotionEditor 点击链与 Renderer 显示链一致

核对 [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)：

- 保持 `skinned preview` 下 picking 继续复用 `importedPreviewSkeletonStyle()`
- 不再额外引入第三套 imported skeleton 来源
- 确认 `selectedFbxPreviewContext.modelMatrix` 与 renderer adapter 输出空间匹配

### 4. 做最小验证与诊断补充

验证重点：

- imported `FBX` 在 `skinned preview` 下 hover 恢复
- 点击 joint 可选中
- 选中后 gizmo 位置与骨骼显示一致
- 切 mesh 不再出现“看得见点不中”
- `fbx-nier.glb` 路径不回归

必要时补一条只在 miss 时打印的 imported-space 诊断，输出：

- 当前 `meshResource`
- imported asset handle
- adapter 前后 joint 位置摘要
- `modelMatrix` / `meshInvBindGlobal` 关键信息

## 主要修改文件

- [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)
- [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)
- 只读参考：
  - [GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift)
  - [GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift)
  - [GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)

