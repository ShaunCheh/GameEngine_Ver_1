20260307_215326_fbx_schemeA_global_test_pose_and_fix_duplicate_presentationsystem_file

## 目的

### 问题 1：切换不同 mesh 时，Test Pose 的“旋转中心（joint #1）”不一致

现象（来自 `[FBXJ1Diag]` 日志）：

- `j1_phase2World`（Phase2 jointGlobalRest 推导）固定不变
- `j1_bindWorld/j1_animWorld`（Phase3 skin bind/palette 推导）随 mesh 切换而变化

根因：

- Phase3 skinning **必须**在每个 mesh 自己的 MODEL 空间里工作（`Cluster.Transform/TransformLink` 需要用 `inverse(Transform)` 转到 mesh MODEL）。
- 但 Phase2 skeleton 的 `jointGlobalRest` 之前只沿 “LimbNode/Root 子图”累乘，**会裁掉非骨骼父链**（Null/Armature 之类），导致 Phase2 的“global”并不是 FBX Model 图的 global，和 Phase3 的 `TransformLink`（FBX global）不在同一个空间。

### 问题 2：编译错误 `Invalid redeclaration of 'PresentationSystem'`

根因：

- 工程目录里同时存在 `PresentationCore.swift` 与重复拷贝 `PresentationCore 2.swift`，两者都声明 `PresentationSystem`。
- 当前工程使用 `PBXFileSystemSynchronizedRootGroup`（目录同步）模式，目录下 `.swift` 会被自动纳入编译，从而触发重复声明。

---

## 修改概览

- **方案 A（实施）**：Test Pose 在**单一 FBX global skeleton 空间**里生成，再转换为**选中 mesh 的 per-mesh palette**（仍满足 GPU skinning 的 mesh-local 约束），从而让“旋转中心”在切换 mesh 时一致。
- **编译错误修复**：删除重复源文件 `PresentationCore 2.swift`。

---

## 修改 1：Phase2 skeleton global 对齐 FBX Model 图 global（包含非骨骼父链）

### 修改前（关键逻辑片段，摘自 `git diff`）

> 说明：修改前 `jointGlobalRest` 只沿 skeleton 子图（LimbNode/Root）做 DFS 并累乘，遇到非 skeleton 父节点会把关节当 root 处理，导致 global 缺失上层父链。

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkeletonExtractor.swift
// Function: extractSkeleton(doc:)
// Purpose (before): jointGlobalRest 只沿 skeleton 子图累乘（会裁掉非 LimbNode/Root 父链）
var globalM: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: ordered.count)
for i in 0..<ordered.count {
    let p = parents[i]
    if p >= 0 {
        globalM[i] = globalM[p] * localM[i]
    } else {
        globalM[i] = localM[i]
    }
}
```

### 修改后（实际代码引用）

> 说明：优先使用 `FBXModelPlacementExtractor.extractPlacement(doc:)` 计算的 **完整 Model 图 global**（包含非骨骼父链），从而让 Phase2 的 `jointGlobalRest` 与 Phase3 Cluster `TransformLink` 的空间一致；若提取失败则回退到旧逻辑。

```163:195:GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkeletonExtractor.swift
        // 9) Compute global rest matrices.
        //
        // Prefer full Model-graph globals (includes non-skeleton parents) so Phase2 matches Phase3 Cluster.TransformLink space.
        // Fallback: skeleton-subgraph globals.
        var globalM: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: ordered.count)
        if let placement = try? FBXModelPlacementExtractor.extractPlacement(doc: doc) {
            for i in 0..<ordered.count {
                let id = ordered[i].id
                globalM[i] = placement.modelGlobalById[id] ?? localM[i]
            }
        } else {
            for i in 0..<ordered.count {
                let p = parents[i]
                if p >= 0 {
                    globalM[i] = globalM[p] * localM[i]
                } else {
                    globalM[i] = localM[i]
                }
            }
        }
```

---

## 修改 2：Phase3 SkinningData 保存 mesh bind 的逆矩阵（用于“全局姿势 → mesh palette”转换）

### 修改前（结构体缺少 per-mesh 转换矩阵）

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Type: SkinningData
// Purpose (before): 只有 jointBindGlobalsModel / inverseBindMatrices / rest palette
struct SkinningData: Equatable {
    var jointParents: [Int]
    var jointBindGlobalsModel: [simd_float4x4]
    var inverseBindMatrices: [simd_float4x4]
    var jointMatricesRestPose: [simd_float4x4]
    // diagnostics...
}
```

### 修改后（实际代码引用）

> `meshInvBindGlobal = inverse(Cluster.Transform)`，用于把 **FBX global** 的 `jointGlobalAnimated_global` 转换到该 mesh 的 MODEL 空间：
>
> \[
> jointGlobalMesh = meshInvBindGlobal \cdot jointGlobalGlobal
> \]

```32:55:GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
    struct SkinningData: Equatable {
        /// Per-joint parent index (same ordering as `skeleton.joints`). -1 means root.
        var jointParents: [Int]
        /// Inverse of mesh bind global (FBX global -> mesh MODEL space).
        ///
        /// Derived from the first Cluster `Transform` we observe for this Geometry:
        /// `meshInvBindGlobal = inverse(Cluster.Transform)`.
        var meshInvBindGlobal: simd_float4x4
        /// Joint global bind matrices in mesh MODEL space (one per joint).
        var jointBindGlobalsModel: [simd_float4x4]
        /// inverseBindMatrices in mesh MODEL space (one per joint).
        var inverseBindMatrices: [simd_float4x4]
        /// Rest-pose joint matrices for palette: `jointMatrix[j] = jointBindGlobal[j] * inverseBind[j]`.
        var jointMatricesRestPose: [simd_float4x4]
        // diagnostics...
    }
```

以及在提取结束时写入该字段：

```383:395:GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
        let skin = SkinningData(
            jointParents: skeleton.jointParents,
            meshInvBindGlobal: meshInvBase ?? matrix_identity_float4x4,
            jointBindGlobalsModel: bindGlobals,
            inverseBindMatrices: invBind,
            jointMatricesRestPose: restPalette,
            verticesZeroWeight: verticesZeroWeight,
            maxInfluencesBeforeClamp: maxInfluencesBeforeClamp,
            droppedWeightSum: droppedWeightSum,
            jointsMissingClusterBind: jointsMissingClusterBind
        )
```

---

## 修改 3：方案 A 落地（全局 Test Pose → 选中 mesh 的 per-mesh palette）

### 修改前（Test Pose 直接在 per-mesh 控制器上改 palette）

> 说明：修改前 `Test Pose` 在选中 mesh 的 `fbxGizmoController`（per-mesh 注入 skeleton debug data）上做旋转并直接用于渲染，因此旋转中心随 mesh（per-mesh bind 空间）变化。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick(ctx:)
// Purpose (before): per-mesh Test Pose（旋转中心随 mesh 变化）
if fbxPreviewAutoTestPoseEnabled {
    let j = 1
    let t = Float(CFAbsoluteTimeGetCurrent())
    let angle = sin(t * 0.7) * (25.0 * (Float.pi / 180.0))
    fbxGizmoController.applyRotationAbsolute(jointIndex: j, axisLocal: SIMD3<Float>(0, 1, 0), angleRad: angle, startExtraRot: start)
}
```

### 修改后（实际代码要点）

- 新增 `fbxGlobalPoseController`：只注入一次**全局骨架**（FBX Model 图 global 空间）
- 在全局骨架上做 Test Pose，得到 `fbxGlobalTestPoseGlobals`（globalAnimated globals）
- 对选中 mesh 转换得到 `fbxSelectedTestPosePaletteModel`，并把它作为该 mesh 的 `RenderItem.jointMatricesModel`

核心转换公式：

\[
paletteMesh[j] =
(meshInvBindGlobal \cdot jointGlobalAnimatedGlobal[j]) \cdot inverseBindMesh[j]
\]

对应实现片段（摘要，实际以仓库代码为准）：

```252:334:GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
        // Scheme A:
        // - Test Pose is defined in a single FBX global skeleton space (shared across all meshes).
        // - For the selected mesh, we convert the global pose into a per-mesh palette for GPU skinning.
        fbxGlobalTestPoseGlobals = nil
        fbxSelectedTestPosePaletteModel = nil
        fbxSelectedTestPoseTempName = nil

        if fbxPreviewSkinnedEnabled,
           fbxPreviewAutoTestPoseEnabled,
           let name = selectedFbxTempName,
           let globalDbg = fbxGlobalSkeletonDebugData,
           let skin = fbxPreviewSkinByTempName[name] {
            fbxGlobalPoseController.setInjectedSkeletonDebugData(globalDbg, lines: nil)
            // ... applyRotationAbsolute on GLOBAL skeleton ...
            // Reconstruct globalsAnimated (GLOBAL space)
            // Convert to paletteMesh (mesh MODEL space)
            for j in 0..<count {
                let jointGlobalMesh = skin.meshInvBindGlobal * globalsAnimated[j]
                paletteMesh.append(jointGlobalMesh * skin.inverseBindMatrices[j])
            }
            fbxSelectedTestPosePaletteModel = paletteMesh
            fbxSelectedTestPoseTempName = name
        }
```

并在构建选中 mesh 的 `RenderItem` 时使用该 palette（仅对选中项生效）：

```945:989:GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
                let palette: [simd_float4x4]? = {
                    guard fbxPreviewSkinnedEnabled else { return nil }
                    guard let sel = fbxPreviewSelectedMeshIndex, sel == i else { return nil }
                    guard let skin = fbxPreviewSkinByTempName[e.name] else { return nil }
                    if fbxPreviewAutoTestPoseEnabled {
                        if fbxSelectedTestPoseTempName == e.name {
                            return fbxSelectedTestPosePaletteModel ?? skin.jointMatricesRestPose
                        }
                        return skin.jointMatricesRestPose
                    }
                    return skin.jointMatricesRestPose
                }()
```

同时旋转轴/旋臂的“旋转中心”改为优先使用 `fbxGlobalTestPoseGlobals[j1]`（全局一致）：

```1018:1060:GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
            let origin: SIMD3<Float> = {
                if let g = fbxGlobalTestPoseGlobals, g.indices.contains(j) {
                    let p = SIMD3<Float>(g[j].columns.3.x, g[j].columns.3.y, g[j].columns.3.z)
                    return p * s
                }
                return skel.jointPositionsModel[j] * s
            }()
```

```1149:1176:GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
            let jointWorld: SIMD3<Float> = {
                if let g = fbxGlobalTestPoseGlobals, g.indices.contains(j) {
                    let p = SIMD3<Float>(g[j].columns.3.x, g[j].columns.3.y, g[j].columns.3.z)
                    return p * s
                }
                return skel.jointPositionsModel[j] * s
            }()
```

---

## 修改 4：编译错误修复（重复声明 `PresentationSystem`）

### 修改前

工程目录存在重复文件：

- `GameEngine_Ver_1/SharedHost/Presentation/PresentationCore.swift`
- `GameEngine_Ver_1/SharedHost/Presentation/PresentationCore 2.swift`  ← 重复拷贝，亦声明 `PresentationSystem`

在 `PBXFileSystemSynchronizedRootGroup`（目录同步）模式下，目录里的 `.swift` 会被自动编译，导致：

- `Invalid redeclaration of 'PresentationSystem'`

### 修改后

删除重复文件：

```text
// File: GameEngine_Ver_1/SharedHost/Presentation/PresentationCore 2.swift
// Purpose: 删除重复拷贝，避免 PresentationSystem 重复声明导致编译失败
// Status: removed
```

---

## 备注

- 本记录覆盖“方案 A 实施 + 编译错误修复”两部分改动。
- 未进行任何 `git commit`。
