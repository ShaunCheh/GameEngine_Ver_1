20260213_172341_lit_lambert_mode_and_fix_simd_float3x3_init

## Summary

- **方案2实施**：新增主 Mesh 的“真实光照”渲染模式（Lambert Diffuse + Ambient），基于 **vertex normals**。
- **保持调试元素稳定**：XYZ 轴与 X/Y/Z 标签仍走 **Unlit**（纯 RGB 线条），不受光照影响。
- **后续错误修复**：修复 `Renderer.swift` 中 `simd_float3x3(viewModel)` 在部分 SDK/Swift 下触发的编译错误：`No exact matches in call to initializer`。

## 1) 新增 Lit Shader（Lambert + Ambient）

### Before（只有 Unlit：输出顶点颜色）

```metal
// Path: GameEngine_Ver_1/Rendering/Shaders.metal
// Functions: vertex_main / fragment_main
// Purpose: Unlit：把顶点 color 原样输出（不使用法线、不计算光照）。
struct VertexIn {
    float3 position [[attribute(0)]];
    float3 color    [[attribute(1)]];
};

struct Uniforms {
    float4x4 mvp;
};

vertex VertexOut vertex_main(VertexIn in [[stage_in]],
                             constant Uniforms& u [[buffer(1)]])
{
    // ...
}

fragment float4 fragment_main(VertexOut in [[stage_in]])
{
    return float4(in.color, 1.0);
}
```

### After（新增 Lit：使用法线计算 Lambert 光照）

```metal
// Path: GameEngine_Ver_1/Rendering/Shaders.metal
// Functions: vertex_lit / fragment_lit
// Purpose:
// - 使用顶点 normal 做 Lambert diffuse（N·L）。
// - 增加 ambient，避免背光处完全黑。
// - lightDirVS_ambient.xyz：view space 下的方向光方向；w：ambient 强度。
struct VertexInLit {
    float3 position [[attribute(0)]];
    float3 albedo   [[attribute(1)]];
    float3 normal   [[attribute(2)]];
};

struct UniformsLit {
    float4x4 mvp;
    float3x3 normalMatrix;
    float4 lightDirVS_ambient;
};

vertex VertexOutLit vertex_lit(VertexInLit in [[stage_in]],
                               constant UniformsLit& u [[buffer(1)]])
{
    // ...
}

fragment float4 fragment_lit(VertexOutLit in [[stage_in]],
                             constant UniformsLit& u [[buffer(1)]])
{
    // ...
}
```

## 2) Renderer：双 Pipeline + MeshShadingMode（mesh lit / axes unlit）

### Before（单 pipeline、`VertexPC`，无法线）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Before:
// - 顶点只有 position + color（VertexPC）。
// - 只有 1 套 pipeline（vertex_main/fragment_main）。
// - STL 的 vertex.color = abs(normal)（法线伪彩色，仅用于可视化 debug）。
private struct VertexPC {
    var position: SIMD3<Float>
    var color: SIMD3<Float>
}

private let pipeline: MTLRenderPipelineState

func drawFrame(camera: RenderCamera, modelMatrix: simd_float4x4) {
    enc.setRenderPipelineState(pipeline)
    // 画 mesh（三角形）
    // 画 xyz 轴与文字（线段）
}
```

### After（两套 pipeline、`VertexPCN`、mesh 可选 Lit，axes/labels 固定 Unlit）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Types: MeshShadingMode / VertexPCN / UniformsLit
// Purpose:
// - MeshShadingMode 只影响“主 mesh”；轴与标签永远 unlit，保证颜色纯净稳定。
// - VertexPCN：统一顶点布局，满足 unlit 与 lit 共用同一套 buffer。
enum MeshShadingMode: Equatable {
    case unlitVertexColor
    case litLambert
}

private struct VertexPCN {
    var position: SIMD3<Float>
    var color: SIMD3<Float>   // albedo
    var normal: SIMD3<Float>  // model space normal
}

private struct UniformsLit {
    var mvp: simd_float4x4
    var normalMatrix: simd_float3x3
    var lightDirVS_ambient: SIMD4<Float>
}

private let pipelineUnlit: MTLRenderPipelineState
private let pipelineLit: MTLRenderPipelineState
```

## 3) STL：从“法线伪彩色”改为“中性材质色 + 法线”

### Before（用 abs(normal) 做 RGB 颜色：看起来像红/绿/蓝条纹）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: parseBinaryStlToFaceColoredMesh(data:normalizeToMaxExtent:)
// Purpose (before): 法线伪彩色，便于 debug 可视化，但不是“真实材质/光照”语义。
let n = SIMD3<Float>(nx, ny, nz)
let nn = normalize(n)
let c = SIMD3<Float>(abs(nn.x), abs(nn.y), abs(nn.z))
vertices.append(VertexPC(position: v0, color: c))
// ...
```

### After（给 STL 一个中性 albedo，靠光照展示形体；并把 normal 写进顶点）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: parseBinaryStlToFaceColoredMesh(data:normalizeToMaxExtent:)
// Purpose (after):
// - albedo：固定中性材质色
// - normal：优先 STL 提供；若退化则 fallback 到几何法线
let albedo = SIMD3<Float>(0.78, 0.78, 0.82)
let geomN = simd_cross(v1 - v0, v2 - v0)
let chosenN = (length_squared(n) > 1e-10) ? n : geomN
let nn = normalize(chosenN)
vertices.append(VertexPCN(position: v0, color: albedo, normal: nn))
// ...
```

## 4) 默认场景启用 Lit（Nier2B）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: init(...)
// Purpose: 默认渲染 `nier_2b.stl` 时启用 litLambert。
self.renderer = Renderer(
    mtkView: mtkView,
    viewports: viewports,
    meshResource: .stl(name: "nier_2b"),
    meshShadingMode: .litLambert
)
```

## 5) 错误修复：`simd_float3x3(viewModel)` 编译失败

### Error

```text
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Location: drawFrame(...) litLambert 分支
Renderer.swift:184:27 No exact matches in call to initializer
```

### Before（直接把 4x4 转 3x3：部分 SDK/Swift 不支持该 initializer）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:modelMatrix:)
// Purpose (before): 试图从 viewModel(4x4) 直接构造 mv3(3x3)。
let mv3 = simd_float3x3(viewModel)
let normalMatrix = simd_transpose(simd_inverse(mv3))
```

### After（显式提取左上 3x3，语义不变且兼容）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:modelMatrix:)
// Purpose (after):
// - 提取 viewModel 的左上 3x3（旋转/缩放部分）
// - 再计算 normalMatrix = transpose(inverse(mv3))
let mv3 = simd_float3x3(columns: (
    SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
    SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
    SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
))
let normalMatrix = simd_transpose(simd_inverse(mv3))
```

