20260226_115138_skeleton_debug_rods3d_style

## 变更目标

将“角色骨架 / Character Skeleton”场景中的**骨架调试绘制**从“线段（`.line`）”扩展为可选的**3D 粗骨棒（圆柱/胶囊感）**样式，并保留线段模式作为可回退的样式。

## 变更范围（涉及文件）

- `GameEngine_Ver_1/Rendering/Renderer.swift`
  - 新增骨架绘制样式枚举 `RenderDebugSkeletonStyle`
  - `RenderItem` 增加 `debugSkeletonStyle` / `debugSkeletonDepthMode`
  - 渲染阶段按样式选择“线段”或“三角形骨棒”
  - 新增骨棒几何生成函数 `makeSkeletonRodTriangleVertices(...)`
- `GameEngine_Ver_1/World/World.swift`
  - `RenderableComponent` 增加 `debugSkeletonStyle` / `debugSkeletonDepthMode`
- `GameEngine_Ver_1/Systems/RenderGatherSystem.swift`
  - 透传 `RenderableComponent` 的骨架样式字段到 `RenderItem`
- `GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`
  - 默认开启骨棒样式
  - debug 菜单新增 “骨棒模式 / Bone Rods” 开关（线段/骨棒切换）

## 修改前后对比（关键代码）

### 1) `RenderItem` / `RenderableComponent`：从 Bool 开关升级为“样式 + 深度模式”

#### 修改前

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: struct RenderItem
// 功能：每个渲染项只有一个 Bool 控制是否画骨架（固定线段样式）。
struct RenderItem {
    // ...
    var debugDrawAxes: Bool
    /// Draw debug skeleton lines (parent joint -> child joint), if available for this mesh.
    var debugDrawSkeleton: Bool
    // ...
}
```

```swift
// File: GameEngine_Ver_1/World/World.swift
// Type: struct RenderableComponent
// 功能：World->Renderer 的桥接组件同样只有 debugDrawSkeleton 一个 Bool。
struct RenderableComponent: Equatable {
    // ...
    var debugDrawAxes: Bool
    var debugDrawSkeleton: Bool
}
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: enum RenderDebugSkeletonStyle
// 功能：骨架 debug 绘制样式；rods3D 用三角形生成“粗骨棒”。
enum RenderDebugSkeletonStyle: Equatable {
    case lines
    /// radiusModel：模型空间半径；sides：圆截面边数；capped：是否画平端盖
    case rods3D(radiusModel: Float, sides: Int, capped: Bool)
}
```

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: struct RenderItem
// 功能：当 debugDrawSkeleton=true 时，Renderer 可按 style 输出线段或 3D 骨棒；
//      depthMode 控制 overlay / depthTest（默认 overlay）。
struct RenderItem {
    // ...
    var debugDrawSkeleton: Bool
    var debugSkeletonStyle: RenderDebugSkeletonStyle
    var debugSkeletonDepthMode: RenderLineDepthMode
    // ...
}
```

```swift
// File: GameEngine_Ver_1/World/World.swift
// Type: struct RenderableComponent
// 功能：场景侧可配置骨架样式与深度模式，并由 RenderGatherSystem 透传到 Renderer。
struct RenderableComponent: Equatable {
    // ...
    var debugDrawSkeleton: Bool
    var debugSkeletonStyle: RenderDebugSkeletonStyle
    var debugSkeletonDepthMode: RenderLineDepthMode
}
```

### 2) `RenderGatherSystem`：透传样式字段

#### 修改前

```swift
// File: GameEngine_Ver_1/Systems/RenderGatherSystem.swift
// Function: RenderGatherSystem.gatherRenderItems(from:)
// 功能：只把 debugDrawSkeleton 透传到 RenderItem（骨架固定画线段）。
out.append(RenderItem(
    mesh: r.mesh,
    shading: r.shading,
    modelMatrix: t.matrix,
    skinningMode: r.skinningMode,
    jointMatricesModel: jointMats,
    debugDrawAxes: r.debugDrawAxes,
    debugDrawSkeleton: r.debugDrawSkeleton
))
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Systems/RenderGatherSystem.swift
// Function: RenderGatherSystem.gatherRenderItems(from:)
// 功能：新增透传 debugSkeletonStyle / debugSkeletonDepthMode。
out.append(RenderItem(
    mesh: r.mesh,
    shading: r.shading,
    modelMatrix: t.matrix,
    skinningMode: r.skinningMode,
    jointMatricesModel: jointMats,
    debugDrawAxes: r.debugDrawAxes,
    debugDrawSkeleton: r.debugDrawSkeleton,
    debugSkeletonStyle: r.debugSkeletonStyle,
    debugSkeletonDepthMode: r.debugSkeletonDepthMode
))
```

### 3) `Renderer`：骨架从“线段”扩展到“线段/骨棒”两条渲染路径

#### 修改前：固定线段（unlit + overlay）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(...)->drawRectPass(...)->per-item skeleton debug
// 功能：骨架永远用线段画，且强制 overlay（穿模可见）。
let skelLineVertices = Self.makeSkeletonLineVertices(
    skeleton: skel,
    color: SIMD3<Float>(0, 1, 0),
    jointMatricesModel: skinMats
)
enc.setRenderPipelineState(pipelineUnlit)
// Draw skeleton as an overlay so it stays visible through the mesh.
enc.setDepthStencilState(depthStateOverlayLines)
var uniformsSkel = Uniforms(mvp: mvp)
enc.setVertexBytes(&uniformsSkel, length: MemoryLayout<Uniforms>.stride, index: 1)
let vc = bindDynamicLineVertices(skelLineVertices, encoder: enc, at: 0)
if vc > 0 {
    enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: vc)
}
```

#### 修改后：按样式选择 line 或 rods3D

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(...)->drawRectPass(...)->per-item skeleton debug
// 功能：lines 继续用 .line；rods3D 用三角形骨棒，并走 lit 管线获得体积感。
let skelColor = SIMD3<Float>(0, 1, 0)
let skelDepthState = (item.debugSkeletonDepthMode == .overlay) ? depthStateOverlayLines : depthStateLines

switch item.debugSkeletonStyle {
case .lines:
    let skelLineVertices = Self.makeSkeletonLineVertices(
        skeleton: skel,
        color: skelColor,
        jointMatricesModel: skinMats
    )
    enc.setRenderPipelineState(pipelineUnlit)
    enc.setDepthStencilState(skelDepthState)
    var uniformsSkel = Uniforms(mvp: mvp)
    enc.setVertexBytes(&uniformsSkel, length: MemoryLayout<Uniforms>.stride, index: 1)
    let vc = bindDynamicLineVertices(skelLineVertices, encoder: enc, at: 0)
    if vc > 0 {
        enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: vc)
    }

case .rods3D(let radiusModel, let sides, let capped):
    let rodVertices = Self.makeSkeletonRodTriangleVertices(
        skeleton: skel,
        color: skelColor,
        jointMatricesModel: skinMats,
        radiusModel: radiusModel,
        sides: sides,
        capped: capped
    )

    enc.setRenderPipelineState(pipelineLit)
    enc.setDepthStencilState(skelDepthState)

    let mv3 = simd_float3x3(columns: (
        SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
        SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
        SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
    ))
    let normalMatrix = simd_transpose(simd_inverse(mv3))
    var meshU = MeshUniformsLit(mvp: mvp, modelView: viewModel, normalMatrix: normalMatrix)
    enc.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)

    let vc = bindDynamicLineVertices(rodVertices, encoder: enc, at: 0)
    if vc > 0 {
        enc.setCullMode(.none)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vc)
        enc.setCullMode(.back)
    }
}
```

> 备注：为了让 `pipelineLit` 在“只有骨棒、没有 lit mesh”的 pass 中也能拿到光照 uniform，Renderer 增加了 `needsLighting` 判断：只要存在 `rods3D` 就会绑定 lighting buffer。

### 4) `makeSkeletonRodTriangleVertices(...)`：3D 骨棒几何生成（圆柱 + 可选端盖）

#### 修改前：无该函数

（骨架只支持线段，不生成三角形几何。）

#### 修改后：新增函数（核心逻辑片段）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.makeSkeletonRodTriangleVertices(...)
// 功能：对每条 parent->child bone 生成“带端盖的圆柱骨棒”三角形列表：
// - 计算骨向量 w（轴向，单位向量）
// - 选择 ref 向量构造稳定的正交基 u/v/w（避免与 w 平行导致叉乘接近 0）
// - 在 u/v 平面上按 sides 生成圆截面，拼侧面与端盖三角形
let a = pos[pIdx]
let b = pos[i]
let ab = b - a
let len2 = simd_length_squared(ab)
if len2 < 1e-10 { continue }
let len = sqrt(len2)
let w = ab / len // axis (unit)

// Clamp radius for very short bones to avoid degenerate tubes.
let r = min(baseRadius, len * 0.45)
if r <= 0 { continue }

// Build a stable orthonormal basis (u, v, w).
var ref = SIMD3<Float>(0, 0, 1)
if Swift.abs(w.z) > 0.999 { ref = SIMD3<Float>(0, 1, 0) }
var u = simd_cross(ref, w)
if simd_length_squared(u) < 1e-10 {
    ref = SIMD3<Float>(1, 0, 0)
    u = simd_cross(ref, w)
}
if simd_length_squared(u) < 1e-10 { continue }
u = simd_normalize(u)
let v = simd_cross(w, u)

for s in 0..<segs {
    let t0 = (Float(s) / Float(segs)) * twoPi
    let t1 = (Float(s + 1) / Float(segs)) * twoPi
    let c0 = cosf(t0), s0 = sinf(t0)
    let c1 = cosf(t1), s1 = sinf(t1)

    // n0/n1：圆截面相邻两点的单位法线（环向，MODEL space）
    let n0 = u * c0 + v * s0
    let n1 = u * c1 + v * s1

    let o0 = n0 * r
    let o1 = n1 * r

    let a0 = a + o0
    let a1 = a + o1
    let b0 = b + o0
    let b1 = b + o1

    // Side quad (2 triangles).
    out.append(VertexPCN(position: a0, color: color, normal: n0))
    out.append(VertexPCN(position: b0, color: color, normal: n0))
    out.append(VertexPCN(position: b1, color: color, normal: n1))

    out.append(VertexPCN(position: a0, color: color, normal: n0))
    out.append(VertexPCN(position: b1, color: color, normal: n1))
    out.append(VertexPCN(position: a1, color: color, normal: n1))

    if capped {
        let nStart = -w
        out.append(VertexPCN(position: a, color: color, normal: nStart))
        out.append(VertexPCN(position: a1, color: color, normal: nStart))
        out.append(VertexPCN(position: a0, color: color, normal: nStart))

        let nEnd = w
        out.append(VertexPCN(position: b, color: color, normal: nEnd))
        out.append(VertexPCN(position: b0, color: color, normal: nEnd))
        out.append(VertexPCN(position: b1, color: color, normal: nEnd))
    }
}
```

## 场景侧默认与开关

### `Nier2BSkeletonViewerScene` 默认骨棒 + 菜单切换

#### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: init()
// 功能：只开启 debugDrawSkeleton（固定线段）。
w.renderables[owner] = RenderableComponent(
    mesh: .glb(name: "fbx-nier"),
    shading: .litLambert,
    skinningMode: .restPose,
    debugDrawAxes: false,
    debugDrawSkeleton: true
)
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: init()
// 功能：默认启用骨棒样式，可通过 radiusModel/sides 调整粗细与圆度。
w.renderables[owner] = RenderableComponent(
    mesh: .glb(name: "fbx-nier"),
    shading: .litLambert,
    skinningMode: .restPose,
    debugDrawAxes: false,
    debugDrawSkeleton: true,
    debugSkeletonStyle: .rods3D(radiusModel: 0.03, sides: 10, capped: true)
)
```

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: debugMenuSections()
// 功能：新增“骨棒模式 / Bone Rods” toggle，在 .lines 与 .rods3D 之间切换。
.toggleBool(
    id: "viewer.nier2b.skeleton.rodStyle",
    title: "骨棒模式 / Bone Rods",
    get: { [weak self] in
        guard let self,
              let r = self.world.renderables[self.ownerEntity] else { return true }
        if case .rods3D(_, _, _) = r.debugSkeletonStyle { return true }
        return false
    },
    set: { [weak self] newValue in
        guard let self else { return }
        guard var r = self.world.renderables[self.ownerEntity] else { return }
        if newValue {
            r.debugSkeletonStyle = .rods3D(radiusModel: 0.03, sides: 10, capped: true)
        } else {
            r.debugSkeletonStyle = .lines
        }
        self.world.renderables[self.ownerEntity] = r
    }
),
```

## 使用说明

- 进入：`菜单 → 场景 → 角色骨架 / Character Skeleton`
- 在该场景菜单中：
  - `显示骨架 / Show Skeleton`：整体开关
  - `骨棒模式 / Bone Rods`：线段/骨棒切换

