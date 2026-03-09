20260309_145517_fbx_skeleton_scheme3_selected_mesh_priority_and_compile_fix

## 目的

记录本轮 FBX 骨骼显示“方案三”的实施内容，以及实施后出现的一处 Swift 编译错误修复。

本次范围包括：

- 将 FBX 面板里骨骼主显示从 `global skeleton` 切换为 `selected mesh` 优先
- 让 `Test Pose` 的蓝色轴高亮和 rotation arm 优先跟随 selected mesh 的骨骼空间
- 保留 `global skeleton` 作为 fallback
- 修复一处 tuple optional 解构在当前 Swift 编译环境下不被接受的语法错误

本轮修改集中在：

- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

---

## 修改概览

- 修改文件：
  - `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

- 本次完成内容：
  - 新增 selected-mesh skeleton 上下文与 world-space 生成 helper
  - `RenderFrame.debugLineBatches` 改为 selected-mesh 主显示、global fallback
  - `Test Pose` 的轴高亮和 rotation arm 改为优先跟随 selected mesh
  - 修复 tuple optional `guard let` 解构写法导致的编译错误

---

## 修改 1：新增 selected-mesh skeleton 上下文与 world-space 生成 helper

### 修改前

说明：修改前 runtime 虽然已经缓存了 per-mesh skeleton 数据，但没有统一的 helper 来把 selected mesh 的骨骼从 model space 转成 world space，逻辑分散在各处。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function area (before): 只有基础点乘函数，没有 selected-mesh skeleton helper
private func fbxMulPoint(_ m: simd_float4x4, _ p: SIMD3<Float>) -> SIMD3<Float> {
    let hp = simd_mul(m, SIMD4<Float>(p.x, p.y, p.z, 1))
    return SIMD3<Float>(hp.x, hp.y, hp.z)
}
```

### 修改后

说明：新增方向变换、selected skeleton 上下文，以及统一的 `fbxMakeSkeletonWorldLines(...)` helper，把 selected mesh 的骨架显示主路径集中起来。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function area: selected mesh skeleton helpers
// Purpose (after): 统一 selected mesh 骨骼从 MODEL space 到 WORLD space 的生成逻辑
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

private func fbxMakeSkeletonWorldLines(
    jointParents: [Int],
    jointPositionsModel: [SIMD3<Float>],
    modelMatrix: simd_float4x4,
    color: SIMD3<Float>
) -> [RenderLineVertex] {
    guard !jointParents.isEmpty, jointParents.count == jointPositionsModel.count else { return [] }
    var vtx: [RenderLineVertex] = []
    vtx.reserveCapacity(jointParents.count * 2)
    for j in 0..<jointParents.count {
        let p = jointParents[j]
        if p < 0 || p >= jointPositionsModel.count { continue }
        let wp = fbxMulPoint(modelMatrix, jointPositionsModel[p])
        let wj = fbxMulPoint(modelMatrix, jointPositionsModel[j])
        vtx.append(RenderLineVertex(positionWorld: wp, color: color))
        vtx.append(RenderLineVertex(positionWorld: wj, color: color))
    }
    return vtx
}
```

---

## 修改 2：selected-mesh skeleton context 优先取 animated / rest globals

### 修改前

说明：修改前每帧虽然会生成 `fbxSelectedTestPosePaletteModel`，也会更新 `fbxPreviewSkeletonLines`，但没有把这些 selected-mesh 数据抽成统一上下文供后续显示逻辑复用。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function area (before): selected mesh 的骨骼数据来源散落在 test pose 更新与导入后缓存里
// Purpose: 没有统一 selected skeleton context
```

### 修改后

说明：新增 `fbxSelectedSkeletonContext()`，优先返回 selected mesh 的 animated globals；若没有 test pose，则回退到 per-mesh bind/rest globals。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: fbxSelectedSkeletonContext()
// Purpose (after): 为 selected mesh 提供统一的骨骼显示上下文
private func fbxSelectedSkeletonContext() -> FbxSelectedSkeletonContext? {
    guard let selectedIdx = fbxPreviewSelectedMeshIndex,
          selectedIdx >= 0,
          selectedIdx < fbxPreviewMeshes.count else { return nil }
    let entry = fbxPreviewMeshes[selectedIdx]
    let modelMatrix = entry.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)

    if fbxPreviewSkinnedEnabled,
       fbxPreviewAutoTestPoseEnabled,
       fbxSelectedTestPoseTempName == entry.name,
       let skin = fbxPreviewSkinByTempName[entry.name],
       let palette = fbxSelectedTestPosePaletteModel,
       palette.count == skin.inverseBindMatrices.count,
       palette.count == skin.jointParents.count,
       !palette.isEmpty {
        var globalsModel: [simd_float4x4] = []
        globalsModel.reserveCapacity(palette.count)
        for j in 0..<palette.count {
            globalsModel.append(palette[j] * simd_inverse(skin.inverseBindMatrices[j]))
        }
        return FbxSelectedSkeletonContext(
            entry: entry,
            modelMatrix: modelMatrix,
            jointParents: skin.jointParents,
            globalsModel: globalsModel
        )
    }

    if let dbg = fbxPreviewSkeletonDebugByTempName[entry.name],
       !dbg.jointParents.isEmpty,
       dbg.jointParents.count == dbg.jointBindGlobalsModel.count {
        return FbxSelectedSkeletonContext(
            entry: entry,
            modelMatrix: modelMatrix,
            jointParents: dbg.jointParents,
            globalsModel: dbg.jointBindGlobalsModel
        )
    }

    return nil
}
```

---

## 修改 3：FBX 骨骼主显示从 global 改为 selected-mesh 优先

### 修改前

说明：修改前真正送进 `RenderFrame.debugLineBatches` 的骨骼主线是 `fbxGlobalSkeletonLinesWorld`，注释也明确说明要保持 global skeleton 在 mesh selection 之间稳定。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (before): 主骨骼显示固定使用 global skeleton
let fbxGlobalSkeletonLinesWorld: [RenderLineVertex] = {
    guard let skel = fbxGlobalSkeletonLinesModel else { return [] }
    guard !skel.jointParents.isEmpty, skel.jointParents.count == skel.jointPositionsModel.count else { return [] }
    let col = SIMD3<Float>(0.15, 0.95, 0.35)

    // Keep the global skeleton stable across mesh selection.
    // Apply the same preview scale so it remains aligned with the scaled mesh preview.
    let s = fbxPreviewMeshScale
    let posW: [SIMD3<Float>] = skel.jointPositionsModel.map { $0 * s }
    // ...
}()
```

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (before): RenderFrame 只消费 global skeleton lines
debugLineBatches: (fbxGlobalSkeletonLinesWorld.isEmpty && fbxTestPoseAxisHighlightWorld.isEmpty && fbxTestPoseRotationArmWorld.isEmpty)
    ? []
    : [RenderLineBatch(vertices: fbxGlobalSkeletonLinesWorld + fbxTestPoseAxisHighlightWorld + fbxTestPoseRotationArmWorld, depthMode: .overlay)],
```

### 修改后

说明：新增 `fbxSelectedSkeletonLinesWorld`，优先使用 selected mesh 的 skeleton world lines；若 selected 不可用，再回退到 global skeleton。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (after): selected mesh 优先生成可见骨骼主线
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

    guard let selectedIdx = fbxPreviewSelectedMeshIndex,
          selectedIdx >= 0,
          selectedIdx < fbxPreviewMeshes.count else { return [] }
    let entry = fbxPreviewMeshes[selectedIdx]
    guard let bindLines = fbxPreviewSkeletonLinesByTempName[entry.name] else { return [] }
    let modelMatrix = entry.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
    return fbxMakeSkeletonWorldLines(
        jointParents: bindLines.jointParents,
        jointPositionsModel: bindLines.jointPositionsModel,
        modelMatrix: modelMatrix,
        color: col
    )
}()
```

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (after): selected mesh 优先，global skeleton 仅做 fallback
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

---

## 修改 4：`Test Pose` 蓝色轴高亮优先跟随 selected mesh

### 修改前

说明：修改前蓝色轴高亮直接基于 `fbxGlobalSkeletonLinesModel` / `fbxGlobalTestPoseGlobals`，也就是 global skeleton 空间。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (before): Test Pose 轴高亮优先使用 global skeleton
guard let skel = fbxGlobalSkeletonLinesModel else { return [] }
let j = 1
guard j >= 0,
      j < skel.jointParents.count,
      j < skel.jointPositionsModel.count,
      j < fbxGlobalSkeletonRestGlobalsModel.count
else { return [] }
```

### 修改后

说明：现在先尝试从 `fbxSelectedSkeletonContext()` 里拿 selected mesh 的 joint origin / joint axis / bone length；只有拿不到时才回退到 global。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (after): Test Pose 轴高亮优先绑定 selected mesh 的骨骼空间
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
        let end = origin + axisWorld * baseLen
        return (origin, end, baseLen)
    }
    // fallback: global skeleton path
    return (origin, end, baseLen * s)
}()
```

---

## 修改 5：`Test Pose` rotation arm 优先跟随 selected mesh

### 修改前

说明：rotation arm 的起点原本优先取 global animated joint #1 位置。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (before): rotation arm 起点优先使用 global skeleton
let jointWorld: SIMD3<Float> = {
    if let g = fbxGlobalTestPoseGlobals, g.indices.contains(j) {
        let p = SIMD3<Float>(g[j].columns.3.x, g[j].columns.3.y, g[j].columns.3.z)
        return p * s
    }
    return skel.jointPositionsModel[j] * s
}()
```

### 修改后

说明：rotation arm 现在优先取 selected mesh 的当前 joint world 位置，只有 selected context 不可用时才回退到 global。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (after): rotation arm 起点优先跟随 selected mesh 骨骼
let jointWorld: SIMD3<Float> = {
    if let ctx = fbxSelectedSkeletonContext(),
       j >= 0,
       j < ctx.globalsModel.count {
        let p = SIMD3<Float>(ctx.globalsModel[j].columns.3.x, ctx.globalsModel[j].columns.3.y, ctx.globalsModel[j].columns.3.z)
        return fbxMulPoint(ctx.modelMatrix, p)
    }
    if let g = fbxGlobalTestPoseGlobals, g.indices.contains(j) {
        let p = SIMD3<Float>(g[j].columns.3.x, g[j].columns.3.y, g[j].columns.3.z)
        return p * s
    }
    guard let skel = fbxGlobalSkeletonLinesModel, j >= 0, j < skel.jointPositionsModel.count else { return .zero }
    return skel.jointPositionsModel[j] * s
}()
```

---

## 修改 6：编译错误修复

### 问题现象

方案三实施后，`MotionEditorPhase1Runtime.swift` 出现以下编译错误：

- `Unwrap condition requires a valid identifier`

对应错误位置是：

```swift
guard let (origin, end, baseLen) else { return [] }
```

根因是：当前 Swift 编译环境不接受这种 tuple optional 直接解构式的 `guard let` 写法。

### 错误版本

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (buggy): 直接用 tuple optional 解构 guard let，当前编译器不接受
let axisData: (SIMD3<Float>, SIMD3<Float>, Float)? = {
    // ...
}()
guard let (origin, end, baseLen) else { return [] }
```

### 修复后

说明：改成先解包 tuple，再手动取三个分量，兼容当前编译环境。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (fixed): 使用更兼容的 tuple optional 解包方式
let axisData: (SIMD3<Float>, SIMD3<Float>, Float)? = {
    // ...
}()
guard let axisData else { return [] }
let origin = axisData.0
let end = axisData.1
let baseLen = axisData.2
```

---

## 结果

本轮修改后，FBX 面板里骨骼主显示行为变为：

- 有 selected mesh 且 selected mesh 有可用 skeleton 数据时：
  - 优先显示 selected mesh 的骨架
  - `Test Pose` 的蓝色轴高亮和 rotation arm 也跟随 selected mesh

- 没有 selected mesh、selected mesh 缺少可用 skeleton、或 selected path 失效时：
  - 回退到原来的 global skeleton 显示

换句话说，骨骼不再默认固定在全局稳定骨架空间里，而是会优先贴近当前所选 mesh 的模型空间显示，这正是方案三的目标。

---

## 验证

- 已对 `MotionEditorPhase1Runtime.swift` 执行 `ReadLints`
- 未发现新增诊断问题
- 本记录未放原始 gif diff，仅通过代码块如实说明修改前后情况
