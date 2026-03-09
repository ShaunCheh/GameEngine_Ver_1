# 20260309_212505_phase4_gizmo_unify_to_imported_skeleton_facts

## 背景

这次修改对应方案里的 `Phase 4`：把 `MotionEditorSkeletonGizmoController` 从“依赖 runtime 外部注入 FBX 特判 skeleton 数据”收敛成“直接消费统一 skeleton facts”。

本轮目标有两件事：

- 让 gizmo controller 可以直接按 `RenderMeshResource` 从 `AssetManager` 读取 imported skeleton facts
- 让 `MotionEditorPhase1Runtime` 的 imported FBX 主路径改走 controller 的统一入口，而不是继续把 `setInjectedSkeletonDebugData(...)` 当正式主路径

本轮只修改了：

- `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 时间戳来源

```bash
# 系统命令: 使用 date 生成本次记录文件名前缀
date +"%Y%m%d_%H%M%S"
```

```text
# 命令输出: 本次记录使用的时间戳
20260309_212505
```

## 1. `GizmoController` 不再只会吃“外部注入 skeleton”

### 修改前

修改前的 `MotionEditorSkeletonGizmoController` 只有两类正式入口：

- 通过 `setInjectedSkeletonDebugData(...)` 接收 runtime 传进来的 FBX 特判 skeleton
- 通过 `ensureSkeletonLoadedIfNeeded(assets:resourceName:)` / `ensureSkeletonLinesLoadedIfNeeded(assets:resourceName:)` 读取 `.glb`

这意味着 imported FBX 的 gizmo 主路径仍然是“runtime 先把 skeleton 组装出来，再注入给 controller”，controller 自己并不知道当前数据来自哪个 imported asset，也没有资源级缓存边界。

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: setInjectedSkeletonDebugData(...), ensureSkeletonLoadedIfNeeded(...), ensureSkeletonLinesLoadedIfNeeded(...)
// 修改前: controller 只能接受 runtime 注入的 FBX skeleton，或按 glb resourceName 加载
func setInjectedSkeletonDebugData(
    _ skeleton: GltfSkeletonDebugLoader.SkeletonDebugData?,
    lines: GltfSkeletonLoader.SkeletonLines?
) {
    cachedSkeleton = skeleton
    cachedSkeletonLines = lines

    // Reset edit pose caches to match the injected skeleton.
    cachedExtraLocalRot = nil
    cachedBindLocalTRS = nil
    paletteJointMatricesModel = nil
}

func ensureSkeletonLoadedIfNeeded(assets: AssetManager, resourceName: String) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    if cachedSkeleton == nil {
        cachedSkeleton = assets.getOrLoadSkeletonDebugData(resourceName: resourceName)
    }
    return cachedSkeleton
}

func ensureSkeletonLinesLoadedIfNeeded(assets: AssetManager, resourceName: String) -> GltfSkeletonLoader.SkeletonLines? {
    if cachedSkeletonLines == nil {
        cachedSkeletonLines = assets.getOrLoadSkeletonLines(resourceName: resourceName)
    }
    return cachedSkeletonLines
}
```

### 修改后

修改后新增了 `SkeletonSourceKey`、`clearLoadedSkeletonCache()`、`updateSkeletonSourceIfNeeded(...)`，并增加了按 `RenderMeshResource` 读取 imported skeleton facts 的正式入口。

这样 controller 自己就能识别当前骨架数据来源是：

- `.injected`
- `.glb(String)`
- `.imported(ImportedSkeletonAssetHandle)`

切换不同 imported asset 时，会先按 source key 清理旧缓存，再装载新资源，不再把上一份骨架/lines/palette 残留到下一份资产里。

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: updateSkeletonSourceIfNeeded(...), ensureSkeletonLoadedIfNeeded(assets:resource:fallbackResourceName:), ensureSkeletonLinesLoadedIfNeeded(assets:resource:fallbackResourceName:)
// 修改后: controller 直接按 RenderMeshResource 消费 imported skeleton facts，并用 source key 管理缓存边界
private enum SkeletonSourceKey: Equatable {
    case injected
    case glb(String)
    case imported(ImportedSkeletonAssetHandle)
}

func clearLoadedSkeletonCache() {
    cachedSkeletonSourceKey = nil
    cachedSkeleton = nil
    cachedSkeletonLines = nil
    cachedExtraLocalRot = nil
    cachedBindLocalTRS = nil
    paletteJointMatricesModel = nil
}

private func updateSkeletonSourceIfNeeded(_ key: SkeletonSourceKey) {
    guard cachedSkeletonSourceKey != key else { return }
    clearLoadedSkeletonCache()
    cachedSkeletonSourceKey = key
}

func ensureSkeletonLoadedIfNeeded(
    assets: AssetManager,
    resource: RenderMeshResource,
    fallbackResourceName: String? = nil
) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    if let handle = assets.getImportedSkeletonAssetHandle(for: resource),
       let imported = assets.getImportedSkeletonDebugFacts(handle: handle) {
        updateSkeletonSourceIfNeeded(.imported(handle))
        if cachedSkeleton == nil {
            cachedSkeleton = imported
        }
        if cachedSkeletonLines == nil {
            cachedSkeletonLines = skeletonLines(from: imported)
        }
        return cachedSkeleton
    }

    guard let fallbackResourceName else {
        clearLoadedSkeletonCache()
        return nil
    }
    return ensureSkeletonLoadedIfNeeded(assets: assets, resourceName: fallbackResourceName)
}
```

## 2. `MotionEditorPhase1Runtime` 不再把 imported FBX gizmo 主路径建立在 `setInjectedSkeletonDebugData(...)` 上

### 修改前

修改前 imported FBX 的 gizmo 激活逻辑仍然是：

1. runtime 先从 `selectedImportedSkin` 里拼一个 `SkeletonDebugData`
2. 再通过 `fbxGizmoController.setInjectedSkeletonDebugData(...)` 注入 controller
3. 全局 test pose controller 也走同样的 injected 路径

这说明 imported FBX 的编辑能力虽然已经能工作，但正式真源仍然握在 runtime 手里，controller 只是被动接受外部塞进来的数据。

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改前: imported FBX 的 gizmo / global pose 主路径依赖 setInjectedSkeletonDebugData(...) 注入
let importedPreviewEditActive: Bool = {
    guard fbxPreviewSkinnedEnabled,
          let selectedSkin = selectedImportedSkin,
          let skel = importedSkeletonDebugData(from: selectedSkin)
    else {
        fbxGizmoController.setInjectedSkeletonDebugData(nil, lines: nil)
        return false
    }
    fbxGizmoController.setInjectedSkeletonDebugData(skel, lines: nil)
    fbxGizmoController.ensureEditPoseCaches()
    if fbxGizmoController.paletteJointMatricesModel == nil {
        _ = fbxGizmoController.rebuildPalette()
    }
    return true
}()

if fbxPreviewSkinnedEnabled,
   fbxPreviewAutoTestPoseEnabled,
   let selected = selectedFbxPreviewContext,
   let skin = selectedImportedSkin,
   let globalDbg = importedAssetSkeletonDebug {
    fbxGlobalPoseController.setInjectedSkeletonDebugData(globalDbg, lines: nil)
    fbxGlobalPoseController.ensureEditPoseCaches()
    if fbxGlobalPoseController.paletteJointMatricesModel == nil {
        _ = fbxGlobalPoseController.rebuildPalette()
    }
}
```

### 修改后

修改后 `tick(ctx:)` 里 imported FBX 的主路径改成：

- 直接让 `fbxGizmoController` 按 `selected.resource` 去拿 imported skeleton facts
- 直接让 `fbxGlobalPoseController` 按 `selected.resource` 去拿 imported skeleton facts
- `.glb` 的 `fbx-nier` 路径也统一改成 `RenderMeshResource` 入口，只保留 `fallbackResourceName` 做 glb 兼容

这样 imported FBX 和 `fbx-nier.glb` 虽然资源类型不同，但 controller 的“装 skeleton / 装 lines / 建 pose cache / rebuild palette”入口已经统一了。

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改后: runtime 不再注入 imported FBX skeleton，而是让 controller 直接按 selected.resource 获取统一 facts
_ = gizmoController.ensureSkeletonLoadedIfNeeded(
    assets: ctx.assets,
    resource: .glb(name: "fbx-nier"),
    fallbackResourceName: "fbx-nier"
)
_ = gizmoController.ensureSkeletonLinesLoadedIfNeeded(
    assets: ctx.assets,
    resource: .glb(name: "fbx-nier"),
    fallbackResourceName: "fbx-nier"
)

let importedPreviewEditActive: Bool = {
    guard fbxPreviewSkinnedEnabled,
          selectedImportedSkin != nil,
          let selected = selectedFbxPreviewContext,
          fbxGizmoController.ensureSkeletonLoadedIfNeeded(
            assets: ctx.assets,
            resource: selected.resource
          ) != nil
    else {
        fbxGizmoController.clearLoadedSkeletonCache()
        return false
    }
    _ = fbxGizmoController.ensureSkeletonLinesLoadedIfNeeded(
        assets: ctx.assets,
        resource: selected.resource
    )
    fbxGizmoController.ensureEditPoseCaches()
    if fbxGizmoController.paletteJointMatricesModel == nil {
        _ = fbxGizmoController.rebuildPalette()
    }
    return true
}()

if fbxPreviewSkinnedEnabled,
   fbxPreviewAutoTestPoseEnabled,
   let selected = selectedFbxPreviewContext,
   let skin = selectedImportedSkin,
   let globalDbg = fbxGlobalPoseController.ensureSkeletonLoadedIfNeeded(
        assets: ctx.assets,
        resource: selected.resource
   ) {
    _ = fbxGlobalPoseController.ensureSkeletonLinesLoadedIfNeeded(
        assets: ctx.assets,
        resource: selected.resource
    )
    fbxGlobalPoseController.ensureEditPoseCaches()
    if fbxGlobalPoseController.paletteJointMatricesModel == nil {
        _ = fbxGlobalPoseController.rebuildPalette()
    }
}
```

## 3. 删除 runtime 里只为“注入式路径”服务的临时 helper

### 修改前

runtime 里存在一个 `importedSkeletonDebugData(from:)`，作用是把 `FBXSkinningExtractor.SkinningData` 临时拼成 `GltfSkeletonDebugLoader.SkeletonDebugData`，专门给 `setInjectedSkeletonDebugData(...)` 用。

这个 helper 本质上就是“runtime 外部注入式路径”的配套代码。

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: importedSkeletonDebugData(from:)
// 修改前: runtime 把 per-mesh skinning 数据临时拼成 skeleton debug，再注入 gizmo controller
private func importedSkeletonDebugData(
    from skin: FBXSkinningExtractor.SkinningData
) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    let jointCount = skin.jointParents.count
    guard jointCount > 0,
          skin.jointBindGlobalsModel.count == jointCount,
          skin.inverseBindMatrices.count == jointCount,
          skin.jointMatricesRestPose.count == jointCount else {
        return nil
    }
    let bindPos: [SIMD3<Float>] = skin.jointBindGlobalsModel.map { m in
        SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }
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

### 修改后

这个 helper 已经删除。

原因不是“单纯少写几行代码”，而是要从结构上切断 imported FBX gizmo 对 runtime 外部注入路径的依赖，让 skeleton debug 真源回到 `AssetManager` 已注册的 `ImportedSkeletonAssetFacts.skeletonDebug`。

删除后，runtime 不再自己重新拼一份 skeleton debug 给 controller，而是让 controller 直接按资源查统一 facts。

## 4. 导入重置时同步清理 `fbxGizmoController` / `fbxGlobalPoseController` 的资源级缓存

### 修改前

导入新 FBX 前，runtime 只做了 `setInjectedSkeletonDebugData(nil, lines: nil)` 这一类注入式清理。

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改前: 导入重置阶段仍使用 injected 路径清空 gizmo controller
fbxActiveGizmoTempName = nil
fbxGizmoController.setInjectedSkeletonDebugData(nil, lines: nil)
```

### 修改后

修改后改成显式清空两个 controller 的资源级缓存：

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改后: 导入新资产前清理 imported gizmo / global pose controller 的缓存边界，避免旧资产残留
fbxActiveGizmoTempName = nil
fbxGizmoController.clearLoadedSkeletonCache()
fbxGlobalPoseController.clearLoadedSkeletonCache()
```

## 5. 验证情况

### 代码级检查

- 已检查这次修改后的两个文件，没有新增 IDE lint 报错
- `setInjectedSkeletonDebugData(...)` 仍然保留在 `MotionEditorSkeletonGizmoController` 中，但当前 workspace 里已经没有 runtime 主路径再调用它来驱动 imported FBX gizmo

### 构建检查

本轮已尝试执行构建，但阻塞点不是 Swift 代码报错，而是系统缺少 `Metal Toolchain`：

```bash
# 系统命令: 尝试构建 Debug 版本，验证本轮 Phase 4 改动
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" \
xcodebuild -project "GameEngine_Ver_1.xcodeproj" -scheme "GameDemo1" -configuration Debug -derivedDataPath ".xcode-derived" build
```

```text
# 构建结果摘要: 当前仍被系统环境阻塞，不是本轮 Swift 改动导致的编译错误
error: error: cannot execute tool 'metal' due to missing Metal Toolchain; use: xcodebuild -downloadComponent MetalToolchain
```

## 结论

这次 `Phase 4` 的代码层目标已经完成：

- `MotionEditorSkeletonGizmoController` 已具备按 `RenderMeshResource` 直接消费 imported skeleton facts 的正式入口
- `MotionEditorPhase1Runtime` 的 imported FBX gizmo / global pose 主路径已切到统一 facts 入口
- runtime 内仅为“注入式 imported FBX 路径”服务的 `importedSkeletonDebugData(from:)` 已删除
- 导入新资产时的 controller 缓存边界已明确，不再只清 injected 数据

当前剩余阻塞项不是代码结构问题，而是运行时验证仍受系统缺少 `Metal Toolchain` 影响。
