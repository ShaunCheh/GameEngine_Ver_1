20260213_171836_lit_lambert_mode_scheme2

## Summary

- **新增渲染模式**：主 Mesh 支持“真实光照”渲染（方案2：基于法线的 Lambert Diffuse + Ambient）。
- **保持可读性**：XYZ 轴与 X/Y/Z 标签依然使用 **Unlit**（纯 RGB 线条），不受光照影响。
- **统一顶点布局**：从 `Position+Color` 升级为 `Position+Albedo(Color)+Normal`（`VertexPCN`），便于 Mesh/Lit 共用同一套 buffer。
- **STL 颜色语义修正**：STL 不再用法线方向做 RGB “伪彩色”（那是 debug 可视化），改为中性材质色，让形体主要靠光照表现。

## 1) 增加 Lit Shader（Lambert + Ambient）

### Before（只有 Unlit）

```metal
// Path: GameEngine_Ver_1/Rendering/Shaders.metal
// Functions: vertex_main / fragment_main
// Purpose: 仅把顶点 color 原样输出（Unlit）。
struct VertexIn {
    float3 position [[attribute(0)]];
    float3 color    [[attribute(1)]];
};

struct Uniforms {
    float4x4 mvp;
};

vertex VertexOut vertex_main(VertexIn in [[stage_in]],
                             constant Uniforms& u [[buffer(1)]])
{ /* ... */ }

fragment float4 fragment_main(VertexOut in [[stage_in]])
{
    return float4(in.color, 1.0);
}
```

### After（新增 Lit：使用法线计算光照）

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
{ /* ... */ }

fragment float4 fragment_lit(VertexOutLit in [[stage_in]],
                             constant UniformsLit& u [[buffer(1)]])
{ /* ... */ }
```

## 2) Renderer：双 Pipeline + MeshShadingMode 切换

### Before（单 Pipeline、VertexPC）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Before:
// - 顶点只有 position + color（VertexPC）。
// - 只有 1 套 pipeline（vertex_main/fragment_main）。
// - STL 的 vertex.color = abs(normal)（法线伪彩色，用于可视化）。
private struct VertexPC {
    var position: SIMD3<Float>
    var color: SIMD3<Float>
}

private let pipeline: MTLRenderPipelineState

// drawFrame():
enc.setRenderPipelineState(pipeline)
// 画 mesh（三角形）+ 画 xyz 轴与文字（线段）
```

### After（两套 Pipeline、VertexPCN、Mesh 可选 Lit）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// After:
// - 统一顶点为 VertexPCN：position + albedo(color) + normal（MODEL space）。
// - 同时创建 pipelineUnlit / pipelineLit。
// - meshShadingMode 只影响主 mesh；轴与标签永远 unlit，保证颜色纯净、稳定。
enum MeshShadingMode: Equatable {
    case unlitVertexColor
    case litLambert
}

private struct VertexPCN {
    var position: SIMD3<Float>
    var color: SIMD3<Float>   // albedo
    var normal: SIMD3<Float>  // model space normal
}

private let pipelineUnlit: MTLRenderPipelineState
private let pipelineLit: MTLRenderPipelineState
private let meshShadingMode: MeshShadingMode

// drawFrame() 里：
// - mesh：switch meshShadingMode 选择 pipelineUnlit 或 pipelineLit
// - axes/labels：总是 pipelineUnlit
```

### Lit Uniform（Swift 侧）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer.UniformsLit
// Purpose:
// - normalMatrix：把 MODEL normal 变换到 VIEW space（transpose(inverse(modelView3x3))）。
// - lightDirVS_ambient：方向光（view space）+ ambient。
private struct UniformsLit {
    var mvp: simd_float4x4
    var normalMatrix: simd_float3x3
    var lightDirVS_ambient: SIMD4<Float>
}
```

## 3) STL：从“法线伪彩色”改为“中性材质色 + 法线”

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: parseBinaryStlToFaceColoredMesh(data:normalizeToMaxExtent:)
// Before:
// - vertex.color = abs(normal)（仅用于 debug 可视化）
//
// After:
// - vertex.color = neutral albedo（中性灰）
// - vertex.normal = STL normal（若 STL normal 缺失则 fallback 到几何法线）
let albedo = SIMD3<Float>(0.78, 0.78, 0.82)
// ...
vertices.append(VertexPCN(position: v0, color: albedo, normal: nn))
vertices.append(VertexPCN(position: v1, color: albedo, normal: nn))
vertices.append(VertexPCN(position: v2, color: albedo, normal: nn))
```

## 4) 默认场景启用 Lit（Nier2B）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: init(...)
// Purpose: 让默认 STL 场景使用“真实光照”模式。
self.renderer = Renderer(
    mtkView: mtkView,
    viewports: viewports,
    meshResource: .stl(name: "nier_2b"),
    meshShadingMode: .litLambert
)
```

## Notes

- **光源**：当前为单一方向光（WORLD space），每帧转换到 VIEW space，再在 fragment 做 Lambert。
- **法线**：
  - **STL**：按三角面法线（flat shading）；STL normal 退化时用几何法线替代。
  - **OBJ**：若 face token 带 `vn`，则优先用每个顶点的 normal；否则 fallback 几何法线（同样是 flat 为主，因为我们仍按面复制顶点来保持纯色面）。

