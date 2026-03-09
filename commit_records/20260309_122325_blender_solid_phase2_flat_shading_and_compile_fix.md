20260309_122325_blender_solid_phase2_flat_shading_and_compile_fix

## 目的

记录本轮“Blender Solid 阶段二”实施内容，以及实施后出现的一处编译错误修复。

本次范围包括：

- 为 FBX 预览补上 `Solid Flat`
- 将 `Solid Flat` 从 UI / ToolState / Runtime 接到底层 renderer
- 在 `Shaders.metal` 中新增 flat 受光实现
- 修复 `Renderer.swift` 中一次多余的 fragment 灯光绑定造成的编译错误

---

## 修改概览

- 修改文件：
  - `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
  - `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift`
  - `GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift`
  - `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
  - `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
  - `GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal`

---

## 修改 1：FBX 预览 shading 语义加入 `Solid Flat`

### 修改前

说明：阶段一结束时，FBX 预览只有 `solidSmooth / unlit / normalDebug` 三种 shading 语义。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Function area: FbxPreviewShadingMode
// Purpose (before): 仅支持 Solid Smooth / Unlit / Normals
enum FbxPreviewShadingMode: String, Equatable, CaseIterable {
    case solidSmooth
    case unlit
    case normalDebug
}
```

### 修改后

说明：阶段二把 `solidFlat` 正式加入状态枚举，用来承接 Blender Solid 的 Flat 变体。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Function area: FbxPreviewShadingMode
// Purpose (after): 新增 Solid Flat 语义，供 UI / Runtime / Renderer 串联
enum FbxPreviewShadingMode: String, Equatable, CaseIterable {
    case solidSmooth
    case solidFlat
    case unlit
    case normalDebug
}
```

---

## 修改 2：macOS / iOS 面板加入 `Solid Flat` 选项

### macOS 修改前

说明：阶段一的 macOS 面板仍只有 `Solid Smooth / Unlit / Normals`。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: buildUI()
// Purpose (before): macOS 面板还没有 Solid Flat 选项
shadingPopup.addItems(withTitles: ["Solid Smooth", "Unlit", "Normals"])
```

### macOS 修改后

说明：阶段二把 shading 菜单扩成四项，并调整索引映射逻辑。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: buildUI()
// Purpose (after): 为 macOS 面板加入 Solid Flat
shadingPopup.addItems(withTitles: ["Solid Smooth", "Solid Flat", "Unlit", "Normals"])
```

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: onShadingChanged()
// Purpose (after): 将面板选择映射到新的四档 shading 语义
@objc private func onShadingChanged() {
    let mode: MotionEditorToolState.FbxPreviewShadingMode = {
        switch shadingPopup.indexOfSelectedItem {
        case 1: return .solidFlat
        case 2: return .unlit
        case 3: return .normalDebug
        default: return .solidSmooth
        }
    }()
    tools.setFbxPreviewShadingMode(mode)
    tools.enqueue(.fbxPreviewShadingModeCommit)
}
```

### iOS 修改前

说明：阶段一的 iOS segmented control 仍是三档。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Function area: shadingControl
// Purpose (before): iOS 面板只有三档 shading
private let shadingControl = UISegmentedControl(items: ["Solid", "Unlit", "Normals"])
```

### iOS 修改后

说明：阶段二在 iOS 上同步加入 flat 选项，并把显示文案改成 `Smooth / Flat / Unlit / Normals`。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Function area: shadingControl
// Purpose (after): iOS 面板加入 Smooth / Flat 的分离控制
private let shadingControl = UISegmentedControl(items: ["Smooth", "Flat", "Unlit", "Normals"])
```

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Function: onShadingChanged()
// Purpose (after): 将 segmentedControl 的四个 index 对应到新的 shading enum
@objc private func onShadingChanged() {
    let mode: MotionEditorToolState.FbxPreviewShadingMode = {
        switch shadingControl.selectedSegmentIndex {
        case 1: return .solidFlat
        case 2: return .unlit
        case 3: return .normalDebug
        default: return .solidSmooth
        }
    }()
    tools.setFbxPreviewShadingMode(mode)
    tools.enqueue(.fbxPreviewShadingModeCommit)
}
```

---

## 修改 3：Runtime 将 `solidFlat` 映射到底层渲染模式

### 修改前

说明：阶段一 runtime 只会把 `solidSmooth` 映射到 `.litLambert`。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: fbxPreviewMeshShadingMode()
// Purpose (before): 还没有 Solid Flat -> renderer 的映射
private func fbxPreviewMeshShadingMode() -> MeshShadingMode {
    switch fbxPreviewShadingMode {
    case .solidSmooth:
        return .litLambert
    case .unlit:
        return .unlitVertexColor
    case .normalDebug:
        return .normalDebug
    }
}
```

### 修改后

说明：阶段二把 `solidFlat` 映射到新的 renderer shading：`.flatLambert`。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: fbxPreviewMeshShadingMode()
// Purpose (after): 将 Solid Flat 接到底层 flatLambert 实现
private func fbxPreviewMeshShadingMode() -> MeshShadingMode {
    switch fbxPreviewShadingMode {
    case .solidSmooth:
        return .litLambert
    case .solidFlat:
        return .flatLambert
    case .unlit:
        return .unlitVertexColor
    case .normalDebug:
        return .normalDebug
    }
}
```

---

## 修改 4：Renderer 新增 `flatLambert` 模式与渲染管线

### 修改前

说明：阶段一的 `MeshShadingMode` 只有三种模式，renderer 也只初始化了 `unlit / lit / normalDebug` 相关管线。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Enum: MeshShadingMode
// Purpose (before): renderer 还不支持 flat shading
enum MeshShadingMode: Equatable {
    case unlitVertexColor
    case litLambert
    case normalDebug
}
```

### 修改后

说明：阶段二新增 `.flatLambert`，并为 rigid / skinned 各补一套 pipeline。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Enum: MeshShadingMode
// Purpose (after): 新增 flatLambert，承接 Solid Flat
enum MeshShadingMode: Equatable {
    case unlitVertexColor
    case litLambert
    /// Lambert diffuse + ambient, using per-fragment face normals.
    case flatLambert
    case normalDebug
}
```

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: init(mtkView:viewports:assets:)
// Purpose (after): 初始化 FlatLambert 管线，覆盖 rigid / skinned 两条路径
self.pipelineFlatLit = Self.makePipeline(
    device: device,
    view: mtkView,
    vertexFnName: "vertex_lit",
    fragmentFnName: "fragment_flat_lit",
    vertexDescriptor: vdPCN,
    label: "Pipeline.FlatLambert"
)

self.pipelineFlatLitSkinned = Self.makePipeline(
    device: device,
    view: mtkView,
    vertexFnName: "vertex_lit_skinned",
    fragmentFnName: "fragment_flat_lit",
    vertexDescriptor: vdSkinned,
    label: "Pipeline.FlatLambert.Skinned"
)
```

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: drawRectPass(pass:commandBuffer:renderPassDescriptor:...)
// Purpose (after): 为主 mesh draw 新增 flatLambert 分支
case .flatLambert:
    enc.setRenderPipelineState(isSkinned ? pipelineFlatLitSkinned : pipelineFlatLit)
    enc.setDepthStencilState(depthStateMesh)
    let mv3 = simd_float3x3(columns: (
        SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
        SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
        SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
    ))
    let normalMatrix = simd_transpose(simd_inverse(mv3))
    var meshU = MeshUniformsLit(mvp: mvp, modelView: viewModel, normalMatrix: normalMatrix)
    enc.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)
    if isSkinned {
        bindDynamicJointMatrices(skinMats ?? [matrix_identity_float4x4], encoder: enc, at: 3)
    }
    enc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
    enc.drawIndexedPrimitives(
        type: .triangle,
        indexCount: mesh.indexCount,
        indexType: .uint32,
        indexBuffer: mesh.indexBuffer,
        indexBufferOffset: 0
    )
```

---

## 修改 5：Shader 中新增 flat 受光实现

### 修改前

说明：阶段一只有 `fragment_lit` 和 `fragment_normal_debug`；lit 逻辑直接依赖插值后的 `in.normalVS`。

```metal
// File: GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal
// Function: fragment_lit(...)
// Purpose (before): 仅支持 smooth vertex normal 受光
fragment float4 fragment_lit(VertexOutLit in [[stage_in]],
                             constant LightingUniforms& lighting [[buffer(2)]])
{
    const float3 N = normalize(in.normalVS);
    float3 rgb = in.albedo * lighting.ambient;
    // ... 基于 N 做 Lambert 受光
    return float4(rgb, 1.0);
}
```

### 修改后

说明：阶段二先把 Lambert 受光逻辑抽到公共函数，再新增 `fragment_flat_lit`，使用 `dfdx/dfdy` 从 `posVS` 重建 per-fragment face normal。

```metal
// File: GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal
// Function: shade_lit_with_normal(...)
// Purpose (after): 抽出公共 Lambert 受光逻辑，供 smooth / flat 两种法线来源复用
static float3 shade_lit_with_normal(VertexOutLit in,
                                    constant LightingUniforms& lighting,
                                    float3 N)
{
    const float3 n = normalize(N);
    float3 rgb = in.albedo * lighting.ambient;
    // ... 基于 n 做 Lambert 受光
    return rgb;
}
```

```metal
// File: GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal
// Function: fragment_lit(...)
// Purpose (after): smooth 路径改为复用公共受光函数
fragment float4 fragment_lit(VertexOutLit in [[stage_in]],
                             constant LightingUniforms& lighting [[buffer(2)]])
{
    return float4(shade_lit_with_normal(in, lighting, in.normalVS), 1.0);
}
```

```metal
// File: GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal
// Function: fragment_flat_lit(...)
// Purpose (after): 通过 view-space 位置导数重建 face normal，实现 Solid Flat
fragment float4 fragment_flat_lit(VertexOutLit in [[stage_in]],
                                  constant LightingUniforms& lighting [[buffer(2)]],
                                  bool isFrontFacing [[front_facing]])
{
    const float3 dpdx = dfdx(in.posVS);
    const float3 dpdy = dfdy(in.posVS);
    float3 faceN = cross(dpdx, dpdy);
    const float len2 = dot(faceN, faceN);
    if (len2 > 1e-12) {
        faceN *= rsqrt(len2);
    } else {
        faceN = normalize(in.normalVS);
    }
    if (!isFrontFacing) {
        faceN = -faceN;
    }
    return float4(shade_lit_with_normal(in, lighting, faceN), 1.0);
}
```

---

## 修改 6：编译错误修复

### 问题现象

阶段二实现后，`Renderer.swift` 中一度出现以下编译错误：

- `Cannot find 'lightingUniforms' in scope`
- `Cannot find type 'LightingUniforms' in scope`

根因是：我在 `flatLambert` 分支里误加了一段局部 fragment 灯光绑定代码，但当前 renderer 实际上已经在外层统一通过 `bindDynamicLightingUniforms(...)` 绑定了灯光 buffer。

### 错误版本

说明：下面这段代码会引用一个并不存在的局部变量 `lightingUniforms`，也会在 Swift 侧错误直接引用 shader 里的 `LightingUniforms` 名字。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: drawRectPass(pass:commandBuffer:renderPassDescriptor:...)
// Purpose (buggy): 误以为 flatLambert 分支需要单独再绑一次 fragment lighting
case .flatLambert:
    enc.setRenderPipelineState(isSkinned ? pipelineFlatLitSkinned : pipelineFlatLit)
    enc.setDepthStencilState(depthStateMesh)
    let mv3 = simd_float3x3(columns: (
        SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
        SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
        SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
    ))
    let normalMatrix = simd_transpose(simd_inverse(mv3))
    var meshU = MeshUniformsLit(mvp: mvp, modelView: viewModel, normalMatrix: normalMatrix)
    enc.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)
    var lightU = lightingUniforms
    enc.setFragmentBytes(&lightU, length: MemoryLayout<LightingUniforms>.stride, index: 2)
    // ...
```

### 修复后

说明：删除多余的局部灯光绑定代码，只保留和 `litLambert` 一致的 mesh uniform 与 joint matrix 绑定；fragment lighting 继续复用外层统一绑定结果。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: drawRectPass(pass:commandBuffer:renderPassDescriptor:...)
// Purpose (fixed): flatLambert 复用外层已经绑定好的 lighting buffer，不再重复绑定
case .flatLambert:
    enc.setRenderPipelineState(isSkinned ? pipelineFlatLitSkinned : pipelineFlatLit)
    enc.setDepthStencilState(depthStateMesh)
    let mv3 = simd_float3x3(columns: (
        SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
        SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
        SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
    ))
    let normalMatrix = simd_transpose(simd_inverse(mv3))
    var meshU = MeshUniformsLit(mvp: mvp, modelView: viewModel, normalMatrix: normalMatrix)
    enc.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)
    if isSkinned {
        bindDynamicJointMatrices(skinMats ?? [matrix_identity_float4x4], encoder: enc, at: 3)
    }
    enc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
    enc.drawIndexedPrimitives(
        type: .triangle,
        indexCount: mesh.indexCount,
        indexType: .uint32,
        indexBuffer: mesh.indexBuffer,
        indexBufferOffset: 0
    )
```

---

## 结果

本轮修改后，FBX 预览 shading 现在为：

- `Solid Smooth`
- `Solid Flat`
- `Unlit`
- `Normals`

其中：

- `Solid Smooth` 继续走原来的 `.litLambert`
- `Solid Flat` 新走 `.flatLambert`
- `flatLambert` 在 shader 中基于 `posVS` 导数重建 face normal
- 编译错误已修复，`flatLambert` 不再重复做无效的 Swift 侧灯光绑定

---

## 验证

- 已对本轮修改涉及文件执行 `ReadLints`
- 未发现新增诊断问题
- 本记录未放原始 gif diff，仅以代码块如实说明修改前后情况
