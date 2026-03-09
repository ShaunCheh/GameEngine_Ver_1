20260309_152905_fbx_skeleton_restore_global_primary_display

## 目的

记录本轮对 FBX 骨骼错位问题的修复。

本轮修复的核心目标是：

- 取消“selected mesh 决定主骨骼显示位置”的方案三主路径
- 将 FBX 主骨骼显示恢复为 `global skeleton` 的稳定世界空间位置
- 让 `Test Pose` 的蓝色轴高亮重新绑定到全局骨架
- 保留 `selected mesh` 仅用于 mesh 自身预览与 rotation arm 终点，不再影响整套骨骼主位置

本次修改集中在：

- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

---

## 问题背景

在前一轮“方案三”实现里，主骨骼显示切换为 `selected mesh` 优先。  
但日志验证后发现，不同 mesh 的 skin/bind 空间并不一致，因此当主骨骼显示跟随 `selected mesh` 时，切换不同 mesh 会让骨骼整体位置发生漂移。

也就是说：

- `selected mesh` 适合作为当前操作目标
- 但不适合作为整套主骨骼显示的统一锚点

因此本轮修复采取“恢复全局稳定主骨骼”的方案。

---

## 修改概览

- 修改文件：
  - `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

- 本次完成内容：
  - 移除 selected-mesh 主骨骼上下文与 world-space helper
  - 删除 selected-mesh 主骨骼线框 `fbxSelectedSkeletonLinesWorld`
  - `Test Pose` 轴高亮恢复为只使用 global skeleton
  - rotation arm 起点恢复为 global joint 位置
  - `RenderFrame.debugLineBatches` 的主骨骼源恢复为 `fbxGlobalSkeletonLinesWorld`

---

## 修改 1：移除 selected-mesh 主骨骼 helper

### 修改前

说明：修改前 runtime 为方案三新增了 `fbxSelectedSkeletonContext()`、`fbxMulDirection(...)`、`fbxMakeSkeletonWorldLines(...)`，用于把当前选中 mesh 的骨骼作为主显示来源。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function area (before): selected mesh 主骨骼 helper
// Purpose: 将 selected mesh 的骨骼上下文转换为主骨骼显示世界空间
private func fbxMulDirection(_ m: simd_float4x4, _ v: SIMD3<Float>) -> SIMD3<Float> {
    let hv = simd_mul(m, SIMD4<Float>(v.x, v.y, v.z, 0))
    return SIMD3<Float>(hv.x, hv.y, hv.z)
}

private struct FbxSelectedSkeletonContext {
    var entry: FbxPreviewMeshEntry
    var modelMatrix: simd_float4x4
    var jointParents: [Int]
    var globalsModel: [simd_float4x4]
}

private func fbxSelectedSkeletonContext() -> FbxSelectedSkeletonContext? {
    // ...
}
```

### 修改后

说明：修复后，主骨骼显示不再依赖当前选中 mesh，因此这些 selected-mesh 主显示 helper 被整体移除，避免后续继续误用到主骨骼路径。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function area (after): selected mesh 主骨骼 helper 已移除
// Purpose: 避免主骨骼位置继续依赖 selected mesh
private func fbxInverseBindForGlobals(_ globals: [simd_float4x4]) -> [simd_float4x4] {
    globals.map { simd_inverse($0) }
}
```

---

## 修改 2：删除 selected-mesh 主骨骼线框路径

### 修改前

说明：修改前 `makeFrame(...)` 会优先生成 `fbxSelectedSkeletonLinesWorld`，并试图把 selected mesh 的骨骼作为主线框显示。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (before): 用 selected mesh 的骨骼作为主显示来源
let fbxSelectedSkeletonLinesWorld: [RenderLineVertex] = {
    let col = SIMD3<Float>(0.15, 0.95, 0.35)
    if let ctx = fbxSelectedSkeletonContext() {
        let posModel = ctx.globalsModel.map { m in
            SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        }
        return fbxMakeSkeletonWorldLines(
            jointParents: ctx.jointParents,
            jointPositionsModel: posModel,
            modelMatrix: ctx.modelMatrix,
            color: col
        )
    }
    // ...
}()
```

### 修改后

说明：修复后直接移除这条 selected-mesh 主线框路径，只保留全局骨骼线框作为主显示来源。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (after): 主骨骼显示不再生成 selected-mesh 版本
let fbxGlobalSkeletonLinesWorld: [RenderLineVertex] = {
    guard let skel = fbxGlobalSkeletonLinesModel else { return [] }
    guard !skel.jointParents.isEmpty, skel.jointParents.count == skel.jointPositionsModel.count else { return [] }
    let col = SIMD3<Float>(0.15, 0.95, 0.35)
    let s = fbxPreviewMeshScale
    let posW: [SIMD3<Float>] = skel.jointPositionsModel.map { $0 * s }
    // ...
}()
```

---

## 修改 3：`Test Pose` 蓝色轴高亮恢复为全局骨架

### 修改前

说明：修改前 `fbxTestPoseAxisHighlightWorld` 先尝试使用 `fbxSelectedSkeletonContext()`，使蓝色轴高亮优先跟随 selected mesh 的骨骼空间。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (before): Test Pose 轴高亮优先跟随 selected mesh
let axisData: (SIMD3<Float>, SIMD3<Float>, Float)? = {
    if let ctx = fbxSelectedSkeletonContext(),
       j >= 0,
       j < ctx.jointParents.count,
       j < ctx.globalsModel.count {
        let origin = fbxMulPoint(
            ctx.modelMatrix,
            SIMD3<Float>(ctx.globalsModel[j].columns.3.x, ctx.globalsModel[j].columns.3.y, ctx.globalsModel[j].columns.3.z)
        )
        var axisWorld = fbxMulDirection(
            ctx.modelMatrix,
            SIMD3<Float>(ctx.globalsModel[j].columns.1.x, ctx.globalsModel[j].columns.1.y, ctx.globalsModel[j].columns.1.z)
        )
        // ...
        return (origin, end, baseLen)
    }
    // fallback: global skeleton
}()
```

### 修改后

说明：修复后蓝色轴高亮只基于 global skeleton / global test pose globals 计算，不再受 selected mesh 影响。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (after): Test Pose 轴高亮恢复为全局稳定骨架
guard let skel = fbxGlobalSkeletonLinesModel else { return [] }
guard j >= 0,
      j < skel.jointParents.count,
      j < skel.jointPositionsModel.count,
      j < fbxGlobalSkeletonRestGlobalsModel.count else { return [] }

let s = fbxPreviewMeshScale
let origin: SIMD3<Float> = {
    if let g = fbxGlobalTestPoseGlobals, g.indices.contains(j) {
        let p = SIMD3<Float>(g[j].columns.3.x, g[j].columns.3.y, g[j].columns.3.z)
        return p * s
    }
    return skel.jointPositionsModel[j] * s
}()
```

---

## 修改 4：rotation arm 起点恢复为全局 joint 位置

### 修改前

说明：修改前 `fbxTestPoseRotationArmWorld` 的起点会优先取 `selected mesh` 的 joint world 位置。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (before): rotation arm 起点优先跟随 selected mesh 骨骼
let jointWorld: SIMD3<Float> = {
    if let ctx = fbxSelectedSkeletonContext(),
       j >= 0,
       j < ctx.globalsModel.count {
        let p = SIMD3<Float>(ctx.globalsModel[j].columns.3.x, ctx.globalsModel[j].columns.3.y, ctx.globalsModel[j].columns.3.z)
        return fbxMulPoint(ctx.modelMatrix, p)
    }
    if let g = fbxGlobalTestPoseGlobals, g.indices.contains(j) {
        // ...
    }
    // ...
}()
```

### 修改后

说明：修复后 rotation arm 的起点重新使用 global skeleton / global test pose joint 位置，避免切 mesh 时起点漂移。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (after): rotation arm 起点恢复为全局 joint 位置
let jointWorld: SIMD3<Float> = {
    if let g = fbxGlobalTestPoseGlobals, g.indices.contains(j) {
        let p = SIMD3<Float>(g[j].columns.3.x, g[j].columns.3.y, g[j].columns.3.z)
        return p * s
    }
    guard let skel = fbxGlobalSkeletonLinesModel, j >= 0, j < skel.jointPositionsModel.count else { return .zero }
    return skel.jointPositionsModel[j] * s
}()
```

---

## 修改 5：主骨骼显示恢复为 global skeleton

### 修改前

说明：修改前 `RenderFrame.debugLineBatches` 的主骨骼来源是“selected mesh 优先，global fallback”。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (before): 主骨骼显示优先跟随 selected mesh
let skeletonPrimaryWorld = fbxSelectedSkeletonLinesWorld.isEmpty ? fbxGlobalSkeletonLinesWorld : fbxSelectedSkeletonLinesWorld
return RenderFrame(
    camera: cam,
    lighting: lighting,
    items: [item] + previewItems,
    outline: outline,
    debugLineBatches: (skeletonPrimaryWorld.isEmpty && fbxTestPoseAxisHighlightWorld.isEmpty && fbxTestPoseRotationArmWorld.isEmpty)
        ? []
        : [RenderLineBatch(vertices: skeletonPrimaryWorld + fbxTestPoseAxisHighlightWorld + fbxTestPoseRotationArmWorld, depthMode: .overlay)],
    extraPasses: [],
    ui: nil
)
```

### 修改后

说明：修复后主骨骼线框固定使用 `fbxGlobalSkeletonLinesWorld`，不再因为切换不同 mesh 而整体漂移。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (after): 主骨骼显示恢复为全局稳定骨架
let skeletonPrimaryWorld = fbxGlobalSkeletonLinesWorld
return RenderFrame(
    camera: cam,
    lighting: lighting,
    items: [item] + previewItems,
    outline: outline,
    debugLineBatches: (skeletonPrimaryWorld.isEmpty && fbxTestPoseAxisHighlightWorld.isEmpty && fbxTestPoseRotationArmWorld.isEmpty)
        ? []
        : [RenderLineBatch(vertices: skeletonPrimaryWorld + fbxTestPoseAxisHighlightWorld + fbxTestPoseRotationArmWorld, depthMode: .overlay)],
    extraPasses: [],
    ui: nil
)
```

---

## 结果

本轮修改后，FBX 面板里的骨骼显示行为恢复为：

- 主骨骼位置固定由全局骨架决定
- 切换不同 mesh 时，主骨骼不再整体漂移
- `Test Pose` 的蓝色轴高亮与 rotation arm 起点重新和全局骨架一致
- `selected mesh` 仅作为当前 mesh 预览/操作目标存在，不再决定整套骨骼显示位置

这次修复的本质是：  
把“mesh selection”与“main skeleton world position”重新解耦。

---

## 验证

- 已对 `MotionEditorPhase1Runtime.swift` 执行 `ReadLints`
- 未发现新增诊断问题
- 本记录未放原始 gif diff，仅通过代码块如实说明修改前后情况
