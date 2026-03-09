20260309_140534_matcap_preview_mode_and_compile_fix

## 目的

记录本轮 MatCap 预览模式的实施内容，以及实施后的一处编译错误修复。

本次范围包括：

- 为当前通用 mesh shading 体系新增 `MatCap`
- 将 `MatCap` 接入 MotionEditor 的 FBX 预览 UI / ToolState / Runtime
- 在 `Renderer` / `Shaders.metal` 中加入 MatCap 渲染路径
- 使用程序生成的默认 MatCap 纹理，先完成最小可用版
- 修复默认 MatCap 纹理生成代码中的一次 `simd_mix` 标量参数编译错误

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

## 修改 1：FBX 预览 shading 语义加入 `MatCap`

### 修改前

说明：阶段二结束时，FBX 预览的 shading 仍只有 `solidSmooth / solidFlat / unlit / normalDebug`。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Function area: FbxPreviewShadingMode
// Purpose (before): 还没有 MatCap 模式
enum FbxPreviewShadingMode: String, Equatable, CaseIterable {
    case solidSmooth
    case solidFlat
    case unlit
    case normalDebug
}
```

### 修改后

说明：新增 `matcap`，让 UI、Runtime、Renderer 可以用统一语义承接该模式。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Function area: FbxPreviewShadingMode
// Purpose (after): 将 MatCap 纳入现有 shading 枚举体系
enum FbxPreviewShadingMode: String, Equatable, CaseIterable {
    case solidSmooth
    case solidFlat
    case unlit
    case matcap
    case normalDebug
}
```

---

## 修改 2：macOS / iOS 面板加入 `MatCap` 选项

### macOS 修改前

说明：macOS 面板中的 `Shading` popup 还没有 `MatCap`。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: buildUI()
// Purpose (before): shading 列表没有 MatCap
shadingPopup.addItems(withTitles: ["Solid Smooth", "Solid Flat", "Unlit", "Normals"])
```

### macOS 修改后

说明：`MatCap` 被加入到 popup 中，并更新 index 到 enum 的映射。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: buildUI()
// Purpose (after): 在 macOS FBX 面板里增加 MatCap 选项
shadingPopup.addItems(withTitles: ["Solid Smooth", "Solid Flat", "Unlit", "MatCap", "Normals"])
```

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: onShadingChanged()
// Purpose (after): 将 popup 的第 4 项映射到 MatCap 模式
@objc private func onShadingChanged() {
    let mode: MotionEditorToolState.FbxPreviewShadingMode = {
        switch shadingPopup.indexOfSelectedItem {
        case 1: return .solidFlat
        case 2: return .unlit
        case 3: return .matcap
        case 4: return .normalDebug
        default: return .solidSmooth
        }
    }()
    tools.setFbxPreviewShadingMode(mode)
    tools.enqueue(.fbxPreviewShadingModeCommit)
}
```

### iOS 修改前

说明：iOS 的 segmented control 仍然只有四档。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Function area: shadingControl
// Purpose (before): iOS 还没有 MatCap 项
private let shadingControl = UISegmentedControl(items: ["Smooth", "Flat", "Unlit", "Normals"])
```

### iOS 修改后

说明：iOS 的 `Shading` 控件扩为五档，并同步更新索引映射。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Function area: shadingControl
// Purpose (after): iOS 上新增 MatCap 选项
private let shadingControl = UISegmentedControl(items: ["Smooth", "Flat", "Unlit", "MatCap", "Normals"])
```

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Function: onShadingChanged()
// Purpose (after): 将 segmentedControl 的 MatCap 选项映射到 enum
@objc private func onShadingChanged() {
    let mode: MotionEditorToolState.FbxPreviewShadingMode = {
        switch shadingControl.selectedSegmentIndex {
        case 1: return .solidFlat
        case 2: return .unlit
        case 3: return .matcap
        case 4: return .normalDebug
        default: return .solidSmooth
        }
    }()
    tools.setFbxPreviewShadingMode(mode)
    tools.enqueue(.fbxPreviewShadingModeCommit)
}
```

---

## 修改 3：Runtime 将 `matcap` 映射到底层渲染模式

### 修改前

说明：runtime 还没有 `matcap` 到 renderer shading 的映射。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: fbxPreviewMeshShadingMode()
// Purpose (before): 只能映射 smooth / flat / unlit / normals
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

### 修改后

说明：新增 `.matcap -> .matcap` 的映射，让现有 `RenderItem(shading:)` 链路直接复用。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: fbxPreviewMeshShadingMode()
// Purpose (after): 将 MotionEditor 的 MatCap 语义映射到底层 MeshShadingMode.matcap
private func fbxPreviewMeshShadingMode() -> MeshShadingMode {
    switch fbxPreviewShadingMode {
    case .solidSmooth:
        return .litLambert
    case .solidFlat:
        return .flatLambert
    case .unlit:
        return .unlitVertexColor
    case .matcap:
        return .matcap
    case .normalDebug:
        return .normalDebug
    }
}
```

---

## 修改 4：Renderer 新增 `MeshShadingMode.matcap` 与对应管线

### 修改前

说明：原有 renderer 只支持 `unlitVertexColor / litLambert / flatLambert / normalDebug`。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Enum: MeshShadingMode
// Purpose (before): 还没有 MatCap shading
enum MeshShadingMode: Equatable {
    case unlitVertexColor
    case litLambert
    case flatLambert
    case normalDebug
}
```

### 修改后

说明：新增 `matcap` 模式，并补齐 rigid / skinned 两条 pipeline。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Enum: MeshShadingMode
// Purpose (after): 新增 MatCap 作为通用 mesh shading 模式
enum MeshShadingMode: Equatable {
    case unlitVertexColor
    case litLambert
    case flatLambert
    /// Sample a view-space normal driven MatCap texture, ignoring scene lights.
    case matcap
    case normalDebug
}
```

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: init(mtkView:viewports:assets:)
// Purpose (after): 初始化 MatCap 的 rigid / skinned pipeline
self.pipelineMatcap = Self.makePipeline(
    device: device,
    view: mtkView,
    vertexFnName: "vertex_lit",
    fragmentFnName: "fragment_matcap",
    vertexDescriptor: vdPCN,
    label: "Pipeline.MatCap"
)

self.pipelineMatcapSkinned = Self.makePipeline(
    device: device,
    view: mtkView,
    vertexFnName: "vertex_lit_skinned",
    fragmentFnName: "fragment_matcap",
    vertexDescriptor: vdSkinned,
    label: "Pipeline.MatCap.Skinned"
)
```

---

## 修改 5：Renderer 接入默认 MatCap 纹理与绘制分支

### 修改前

说明：原有 renderer 没有 MatCap 专用 sampler / texture，也没有 `.matcap` draw 分支。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function area: GPU resources
// Purpose (before): 只有 UI 和 outline 的 sampler，没有 MatCap 资源
private let samplerUI: MTLSamplerState
private let depthStateMesh: MTLDepthStencilState
```

### 修改后

说明：加入 `samplerMatcap` 和 `defaultMatcapTexture`，并在 `.matcap` 分支中绑定到 fragment。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function area: GPU resources
// Purpose (after): 为 MatCap 增加默认 sampler 和默认纹理
private let samplerMatcap: MTLSamplerState
private let defaultMatcapTexture: MTLTexture
```

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: init(mtkView:viewports:assets:)
// Purpose (after): 初始化 MatCap sampler，并生成一张默认程序纹理
guard let sampMatcap = device.makeSamplerState(descriptor: sampDesc) else {
    fatalError("Failed to create MatCap sampler")
}
self.samplerMatcap = sampMatcap
self.defaultMatcapTexture = Self.makeDefaultMatcapTexture(device: device)
```

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: drawRectPass(pass:commandBuffer:renderPassDescriptor:...)
// Purpose (after): 在主 mesh draw 中增加 MatCap 分支
case .matcap:
    enc.setRenderPipelineState(isSkinned ? pipelineMatcapSkinned : pipelineMatcap)
    enc.setDepthStencilState(depthStateMesh)
    let mv3 = simd_float3x3(columns: (
        SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
        SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
        SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
    ))
    let normalMatrix = simd_transpose(simd_inverse(mv3))
    var meshU = MeshUniformsLit(mvp: mvp, modelView: viewModel, normalMatrix: normalMatrix)
    enc.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)
    enc.setFragmentTexture(defaultMatcapTexture, index: 0)
    enc.setFragmentSamplerState(samplerMatcap, index: 0)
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

## 修改 6：默认 MatCap 纹理采用程序生成

### 修改前

说明：项目里没有现成的 bundled MatCap 图片资源，也没有专门的 texture cache，所以第一版先不走图片加载。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function area (before): 无默认 MatCap 纹理生成逻辑
// Purpose: MatCap 还未落地
```

### 修改后

说明：新增 `makeDefaultMatcapTexture(...)`，由 renderer 在启动时直接生成一张默认 MatCap 纹理，先实现最小可用版。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: makeDefaultMatcapTexture(device:size:)
// Purpose (after): 生成一张默认 MatCap 程序纹理，避免第一版就依赖 bundle 资源打包路径
private static func makeDefaultMatcapTexture(device: MTLDevice, size: Int = 256) -> MTLTexture {
    let dim = max(8, size)
    let desc = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .rgba8Unorm,
        width: dim,
        height: dim,
        mipmapped: false
    )
    desc.usage = [.shaderRead]
    guard let tex = device.makeTexture(descriptor: desc) else {
        fatalError("Failed to create default MatCap texture")
    }

    var rgba = [UInt8](repeating: 0, count: dim * dim * 4)
    let warm = SIMD3<Float>(0.92, 0.94, 1.00)
    let cool = SIMD3<Float>(0.24, 0.30, 0.40)
    let rim = SIMD3<Float>(0.86, 0.90, 0.98)
    // ... 在单位圆盘内生成一个默认的高光 / 边缘提亮 MatCap 外观
    tex.label = "Default.MatCap"
    return tex
}
```

---

## 修改 7：Shader 中新增 `fragment_matcap`

### 修改前

说明：原有 shader 只支持 `lit / flat_lit / normal_debug`。

```metal
// File: GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal
// Function area (before): 还没有 MatCap fragment
fragment float4 fragment_normal_debug(VertexOutLit in [[stage_in]])
{
    const float3 n = normalize(in.normalVS);
    return float4(n * 0.5 + 0.5, 1.0);
}
```

### 修改后

说明：新增 `fragment_matcap`，直接用 `normalVS` 映射出 UV，从 MatCap texture 中采样颜色。

```metal
// File: GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal
// Function: fragment_matcap(...)
// Purpose (after): 使用 view-space normal 对 MatCap 纹理采样，不依赖场景灯光
fragment float4 fragment_matcap(VertexOutLit in [[stage_in]],
                                texture2d<float> matcapTex [[texture(0)]],
                                sampler matcapSampler [[sampler(0)]],
                                bool isFrontFacing [[front_facing]])
{
    float3 n = normalize(in.normalVS);
    if (!isFrontFacing) {
        n = -n;
    }
    float2 uv = n.xy * 0.5 + 0.5;
    uv.y = 1.0 - uv.y;
    const float3 rgb = matcapTex.sample(matcapSampler, uv).rgb;
    return float4(rgb, 1.0);
}
```

---

## 修改 8：顺手修正 `flatLambert` 的 lighting 绑定条件

### 修改前

说明：renderer 里 `needsLighting` 只检查 `.litLambert`，会遗漏 `.flatLambert`。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: drawRectPass(pass:commandBuffer:renderPassDescriptor:...)
// Purpose (before): 只把 litLambert 计入 lighting uniform 需求
let needsLighting = passItems.contains(where: { item in
    if item.shading == .litLambert { return true }
    // ...
    return false
})
```

### 修改后

说明：把 `.flatLambert` 也纳入需要 lighting uniform 的判断。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: drawRectPass(pass:commandBuffer:renderPassDescriptor:...)
// Purpose (after): 保证 flatLambert 也能拿到 lighting uniform
let needsLighting = passItems.contains(where: { item in
    if item.shading == .litLambert || item.shading == .flatLambert { return true }
    // ...
    return false
})
```

---

## 修改 9：编译错误修复

### 问题现象

MatCap 实施后，`Renderer.swift` 的默认纹理生成逻辑一度出现以下编译错误：

- `Cannot convert value of type 'Float' to expected argument type 'simd_float3'`

根因是：`simd_mix(cool, warm, sky)` 里前两个参数是 `SIMD3<Float>`，但第三个参数 `sky` 是标量 `Float`，当前命中的重载要求向量权重。

### 错误版本

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: makeDefaultMatcapTexture(device:size:)
// Purpose (buggy): 误用 simd_mix 的向量重载
let sky = max(0.0, n.y * 0.5 + 0.5)
var rgb = simd_mix(cool, warm, sky)
```

### 修复后

说明：改成等价的手写线性插值，避免重载不匹配。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: makeDefaultMatcapTexture(device:size:)
// Purpose (fixed): 使用标量权重进行手动插值，避免 simd_mix 重载歧义
let sky = max(0.0, n.y * 0.5 + 0.5)
var rgb = cool + ((warm - cool) * sky)
```

---

## 结果

本轮修改后，MotionEditor 的 FBX 预览 `Shading` 选项变为：

- `Solid Smooth`
- `Solid Flat`
- `Unlit`
- `MatCap`
- `Normals`

其中：

- `MatCap` 不依赖 `LightingSystem`
- `MatCap` 使用 `normalVS` 映射默认 MatCap 纹理
- rigid / skinned 两条路径都能走 MatCap pipeline
- 默认 MatCap 纹理为程序生成，不依赖外部 bundle 图片
- 编译错误已修复

---

## 验证

- 已对本轮修改涉及文件执行 `ReadLints`
- 未发现新增诊断问题
- 本记录未放原始 gif diff，仅通过代码块如实说明修改前后情况
