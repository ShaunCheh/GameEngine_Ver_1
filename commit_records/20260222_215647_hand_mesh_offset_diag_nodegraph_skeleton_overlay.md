20260222_215647_hand_mesh_offset_diag_nodegraph_skeleton_overlay

## Summary

- **Problem**: 在第三人称移动播放 GLB walk 动画时，用户观察到“手部 mesh 错位 / 脱离骨骼”，并且主观上认为“手部在 Blender 导出时没有动作”。
- **Initial suspicion**: 动画可能没有正确沿层级传播（只按 joint 层级算），或 `in-place` root motion 处理在多 root rig 下破坏了层级相对关系，导致局部错位。
- **Key outcome**:
  - 动画系统改为 **按 glTF node 层级** 构建 `nodeLocal`/`nodeGlobal`，并用 `nodeGlobal[jointNode] * inverseBind` 生成 palette（更符合 glTF 的语义，且覆盖非-joint 中间节点的动画）。
  - 通过多轮 `LocomotionAnimDiag` 日志与“可透视的当前 pose 骨架线”验证：手部的位移来自 **父链旋转带动的全局运动**（即使手骨骼本地 TRS 几乎不变），而不是“mesh 脱离骨骼”的渲染/权重错误。

## Context (symptom & why it looked wrong)

- 之前的绿色骨架线绘制来自 `GltfSkeletonLoader` 的 **bind/rest pose** 关节位置（静态），当 mesh 被动画 palette 驱动时，骨架线看起来“没动”，容易误判为“mesh 脱离骨骼”。
- 本次增加：骨架线可选使用当前 `jointMatricesModel` 绘制 **当前 pose**，并以 overlay 方式穿透 mesh，确保 debug 对齐可靠。

## Changes (before/after)

### 1) 新增：读取 glTF nodes 的层级与 rest local（NodeGraph）

- **File**: `GameEngine_Ver_1/Gltf/GltfAnimationLoader.swift`
- **Type**: `GltfAnimationLoader`
- **New types / functions**:
  - `NodeGraph`: `parent[]`、`localRest[]`、`names[]`
  - `loadNodeGraph(resourceName:)`: 从 GLB JSON 读取 `nodes[]`，构建 parent links 与 rest local 矩阵，并做缓存

**After (new): NodeGraph + loader**

```79:125:GameEngine_Ver_1/Gltf/GltfAnimationLoader.swift
struct NodeGraph: Equatable {
    /// For each node, parent node index or -1.
    var parent: [Int]
    /// Rest local matrices per node (node-local TRS or matrix).
    var localRest: [simd_float4x4]
    /// Node names (may be empty).
    var names: [String]
}

static func loadNodeGraph(resourceName: String) -> NodeGraph? {
    if let cached = nodeGraphCache[resourceName] { return cached }
    // ... load GLB, decode nodes[], build parent[], localRest[], names[] ...
}
```

**After (new): decode `nodes[]` and compute node local matrix**

```418:507:GameEngine_Ver_1/Gltf/GltfAnimationLoader.swift
private struct GltfRoot: Decodable {
    var animations: [GltfAnimation]?
    var nodes: [GltfNode]?
    var accessors: [GltfAccessor]?
    var bufferViews: [GltfBufferView]?
}

private struct GltfNode: Decodable {
    var name: String?
    var children: [Int]?
    // Either a full matrix or TRS.
    var matrix: [Float]?
    var translation: [Float]?
    var rotation: [Float]?
    var scale: [Float]?

    var localMatrix: simd_float4x4 {
        // matrix(16) 优先，否则 T * R(quat) * S
        return simd_float4x4.translation(t) * simd_float4x4.rotation(q) * simd_float4x4.scale(s)
    }
}
```

### 2) 修正：LocomotionAnimationSystem 改为按 node 层级求全局（并补齐多轮日志）

- **File**: `GameEngine_Ver_1/Systems/LocomotionAnimationSystem.swift`
- **Function**: `LocomotionAnimationSystem.step(world:entity:dt:speedXY:)`

#### Before

- **仅在 joint 空间传播**：
  - 用 `jointMatricesRestPose` + `inverseBind` 反推 rest globals/locals（以 jointParents 为层级）
  - 仅对 joints 生成 `localMats`，用 `skel.jointParents`/children BFS 传播 `global[j]`
  - palette 直接 `global[j] * invBind[j]`
- **in-place root motion（旧）**：对每个 root joint 直接把 translation 夹回 rest（多 root rig 可能破坏 root 间相对偏移）

（摘录自本次改动前的逻辑，来自 `git diff` 的删除段，便于对比“按 joint” vs “按 node”）

```diff
// File: GameEngine_Ver_1/Systems/LocomotionAnimationSystem.swift
// Function: step(world:entity:dt:speedXY:)
-// Reconstruct rest globals (MODEL space) and rest locals.
-var restGlobal: [simd_float4x4] = []
-for j in 0..<jointCount {
-    restGlobal.append(skin.jointMatricesRestPose[j] * simd_inverse(invBind[j]))
-}
-var restLocal: [simd_float4x4] = ...
-// Build local transforms per joint: restLocal overridden by sampled TRS (if any).
-var localMats: [simd_float4x4] = restLocal
-// In-place: clamp root joints translation to rest (avoid root motion / drifting).
-if anim.inPlace, skel.jointParents[j] < 0 { t = rest.t }
-// Propagate globals in joint space (children BFS).
-var global: [simd_float4x4] = ...
-jointMatrices.append(global[j] * invBind[j])
```

#### After

- **按 glTF node 层级传播**：
  - 采样 `trsByNode`（nodeIndex -> TRS overrides）
  - 通过 `GltfAnimationLoader.loadNodeGraph` 得到 `parent[]` 与每个 node 的 `localRest[]`
  - 构建 `nodeLocal`（对所有 node）：从 rest local TRS 解构后，仅覆盖动画通道提供的 TRS 分量
  - 用 `graph.parent` 递归求 `nodeGlobal`（MODEL space）
  - palette: `jointMatrix[j] = nodeGlobal[skin.jointNodes[j]] * inverseBind[j]`
- **in-place root motion（改进）**：多 root 时选一个 master root（最大 XY delta），把它的 XY delta 从所有 root joints 上统一减掉，避免破坏 root 间相对偏移。
- **新增 DEBUG 诊断日志（多轮迭代）**：
  - clip/joints/roots/animatedNodes/animatedNonJointNodes
  - `inPlaceMasterRoot`（一次性）
  - `crossRootVertices`（检查是否存在跨 root 子树的权重混合）
  - `rootsRelDelta`（两个 root 子树相对变换是否在动画中变化）
  - `handCand`（候选手部 joints：比较 dLocalT vs dP，用于判断“本地不动但全局被父链带动”）

**After (key code): sample + NodeGraph + nodeLocal**

```16:153:GameEngine_Ver_1/Systems/LocomotionAnimationSystem.swift
static func step(world: inout World, entity: EntityId, dt: Float, speedXY: Float) {
    // ...
    let trsByNode = GltfAnimationLoader.sampleTRSByNode(resourceName: name, clipIndex: clipIndex, tSec: anim.t)
    guard let graph = GltfAnimationLoader.loadNodeGraph(resourceName: name) else { return }

    // Build animated local matrices for ALL nodes (not just joints).
    var nodeLocal: [simd_float4x4] = graph.localRest
    for (nodeIdx, o) in trsByNode {
        let rest = decomposeTRS(graph.localRest[nodeIdx])
        // override t/r/s only when channel exists
        nodeLocal[nodeIdx] = simd_float4x4.translation(t) * simd_float4x4.rotation(r) * simd_float4x4.scale(s)
    }
}
```

**After (key code): improved in-place for multi-root rigs**

```155:210:GameEngine_Ver_1/Systems/LocomotionAnimationSystem.swift
if anim.inPlace {
    let rootJoints = (0..<jointCount).filter { skel.jointParents[$0] < 0 }
    // choose master root by largest XY translation delta (anim vs rest)
    // apply the same XY compensation to all root joints (keep animated Z)
}
```

**After (key code): compute nodeGlobal via node parents + build palette**

```279:383:GameEngine_Ver_1/Systems/LocomotionAnimationSystem.swift
// Compute node globals (MODEL space) via parent links.
func computeNodeGlobal(_ idx: Int) -> simd_float4x4 {
    let p = graph.parent[idx]
    nodeGlobal[idx] = (p >= 0) ? (computeNodeGlobal(p) * nodeLocal[idx]) : nodeLocal[idx]
    return nodeGlobal[idx]
}

// Build palette: jointGlobal(node) * invBind.
for j in 0..<jointCount {
    let nodeIdx = skin.jointNodes[j]
    jointMatrices.append(nodeGlobal[nodeIdx] * invBind[j])
}
world.ragdolls.jointMatricesModel[entity] = jointMatrices
```

### 3) 修正：骨架线 debug 改为“跟随当前 pose”并可透视

- **File**: `GameEngine_Ver_1/Rendering/Renderer.swift`
- **Where**:
  - Draw loop: `if item.debugDrawSkeleton { ... }`
  - Helper: `makeSkeletonLineVertices(skeleton:color:jointMatricesModel:)`

#### Before

- 骨架线始终用 `GltfSkeletonLoader` 的 `jointPositionsModel`（bind/rest pose 静态位置）
- 深度测试会被 mesh 遮挡；也无法作为“当前 pose”对齐依据

#### After

- 如果 render item 存在 palette（`RenderItem.jointMatricesModel` 或 `.restPose`），则用它把 bind pose joint position 变换到当前 pose：
  - `p_current = jointMatrix[j] * p_bind`
- skeleton lines 使用 `depthStateOverlayLines`（depth compare = `.always`），可透过 mesh 看到。

**After (key code): pass palette + overlay skeleton**

```725:746:GameEngine_Ver_1/Rendering/Renderer.swift
if item.debugDrawSkeleton, let skel = getOrLoadSkeletonLines(item.mesh) {
    let skinMats: [simd_float4x4]? = {
        if let explicit = item.jointMatricesModel { return explicit }
        if item.skinningMode == .restPose { return getOrLoadRestPoseJointMatrices(item.mesh) }
        return nil
    }()
    let skelLineVertices = Self.makeSkeletonLineVertices(
        skeleton: skel,
        color: SIMD3<Float>(0, 1, 0),
        jointMatricesModel: skinMats
    )
    // Draw skeleton as an overlay so it stays visible through the mesh.
    enc.setDepthStencilState(depthStateOverlayLines)
    enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: vc)
}
```

**After (key code): draw skeleton in current pose (optional)**

```1069:1108:GameEngine_Ver_1/Rendering/Renderer.swift
private static func makeSkeletonLineVertices(
    skeleton: GltfSkeletonLoader.SkeletonLines,
    color: SIMD3<Float>,
    jointMatricesModel: [simd_float4x4]?
) -> [VertexPCN] {
    let bindPos = skeleton.jointPositionsModel
    let pos: [SIMD3<Float>] = {
        guard let jm = jointMatricesModel, jm.count == bindPos.count else { return bindPos }
        return bindPos.enumerated().map { (i, p) in
            let hp = simd_mul(jm[i], SIMD4<Float>(p.x, p.y, p.z, 1))
            return SIMD3<Float>(hp.x, hp.y, hp.z)
        }
    }()
    // parent->child lines
}
```

## Logs used to conclude the root cause (examples)

（用户现场输出节选）

```text
[LocomotionAnimDiag] crossRootVertices=0/60623
[LocomotionAnimDiag] rootsRelDelta ... angDeg=0.0 (rootA=j0 rootB=j1)
[LocomotionAnimDiag] handCand ... dLocalT≈1e-7  dP≈1e-2
```

Interpretation:

- `crossRootVertices=0`：排除“跨两棵 root 子树混权导致撕裂/错位”的常见原因。
- `rootsRelDelta angDeg≈0`：排除“两个 root 子树相对变换跑偏”的原因。
- `dLocalT≈0` 但 `dP` 明显：手部 joint 的 **本地平移几乎不变**，但其 **全局位置** 仍随父链旋转发生位移 —— 这符合“上臂/肩/躯干在动，手作为子节点被带动”的动画学规律。
- 结合 Renderer 里“当前 pose 可透视骨架线”验证：绿色骨架线与 mesh 完全贴合，说明渲染的 skinning palette 与 debug skeleton 处在同一空间，原先“骨架不动”的视觉来源是 debug 绘制使用了 rest pose。

