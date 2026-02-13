20260213_174435_headlight_schemeC_lighting_system

## Summary

- **方案C落地**：新增 `LightingSystem`（CPU lighting rig -> VIEW-space GPU light buffer），支持 **多灯**（Directional/Point）以及 **相机头灯（Headlight）**。
- **系统性管线**：`Scene.renderLighting` → `EngineRuntime.tickRenderFrame()` → `Renderer.drawFrame(camera:lighting:modelMatrix:)` → Metal shader。
- **Shader 结构升级**：Lit shader 从“单一方向光 + ambient”升级为“多灯循环 + ambient”，并加入 `posVS` 以支持点光/头灯。
- **保持调试元素稳定**：XYZ 轴与 X/Y/Z 标签继续走 Unlit pipeline，不读取光照 buffer。

## 1) 新增：Lighting Rig + GPU 打包（方案C核心）

### After（新增文件）

```swift
// Path: GameEngine_Ver_1/Rendering/LightingSystem.swift
// Types: RenderLightingRig / RenderLight / HeadlightConfig / LightingSystem
// Purpose:
// - Scene 用 RenderLightingRig 描述“想要什么灯”（world lights + headlight）。
// - Renderer 每帧用 viewMatrix 把 world lights 转成 VIEW space，并写入一个固定布局的 MTLBuffer。
// - Shader 只消费 VIEW-space lights，天然支持相机头灯：point headlight 的 posVS 恒为 (0,0,0)。
struct RenderLightingRig: Equatable {
    var ambientIntensity: Float = 0.12
    var worldLights: [RenderLight] = []
    var headlight: HeadlightConfig? = .point(color: SIMD3<Float>(1,1,1), intensity: 1.8, range: 12.0)
}

enum RenderLight: Equatable {
    case directional(directionWorld: SIMD3<Float>, color: SIMD3<Float>, intensity: Float)
    case point(positionWorld: SIMD3<Float>, color: SIMD3<Float>, intensity: Float, range: Float)
}

enum HeadlightConfig: Equatable {
    case directional(color: SIMD3<Float>, intensity: Float, directionVS: SIMD3<Float>)
    case point(color: SIMD3<Float>, intensity: Float, range: Float)
}

enum LightingSystem {
    static let maxLights: Int = 8

    // GPU: 3x float4 打包，16B 对齐，易于与 MSL 对齐
    struct LightGPU {
        var posVS_type: SIMD4<Float>      // xyz=posVS (point), w=type (0=dir, 1=point)
        var dirVS_range: SIMD4<Float>     // xyz=dirVS (dir), w=range (point)
        var color_intensity: SIMD4<Float> // rgb=color, w=intensity
    }

    struct LightingHeaderGPU {
        var lightCount: UInt32
        var ambient: Float
        var _pad0: SIMD2<Float>
    }

    static func writeGPUUniforms(rig: RenderLightingRig, viewMatrix: simd_float4x4, into buffer: MTLBuffer) {
        // 1) worldLights：用 viewMatrix 转到 VIEW space（dir: w=0; pos: w=1）
        // 2) headlight：直接在 VIEW space 写入（point headlight: posVS = (0,0,0)）
        // 3) 写入 Header + 固定长度 lights[maxLights]
    }
}
```

## 2) Shader：从“单灯”升级为“多灯 + 头灯”

### Before（单方向光：用 `UniformsLit.lightDirVS_ambient`）

```metal
// Path: GameEngine_Ver_1/Rendering/Shaders.metal
// Function: fragment_lit
// Purpose (before): 只有 1 个方向光 + ambient。
fragment float4 fragment_lit(VertexOutLit in [[stage_in]],
                             constant UniformsLit& u [[buffer(1)]])
{
    const float3 N = normalize(in.normalVS);
    const float3 L = normalize(u.lightDirVS_ambient.xyz);
    const float ambient = u.lightDirVS_ambient.w;
    const float ndotl = max(dot(N, L), 0.0);
    const float3 rgb = in.albedo * (ambient + ndotl);
    return float4(rgb, 1.0);
}
```

### After（多灯：`LightingUniforms` + 循环；点光需要 `posVS`）

```metal
// Path: GameEngine_Ver_1/Rendering/Shaders.metal
// Functions: vertex_lit / fragment_lit
// Purpose (after):
// - vertex_lit 输出 posVS（view space position），用于 point/headlight 计算 L。
// - fragment_lit 读取 `LightingUniforms`（[[buffer(2)]])，循环 lights[0..<lightCount]。
constant uint kMaxLights = 8;

struct LightGPU {
    float4 posVS_type;
    float4 dirVS_range;
    float4 color_intensity;
};

struct LightingUniforms {
    uint lightCount;
    float ambient;
    float2 _pad0;
    LightGPU lights[kMaxLights];
};

fragment float4 fragment_lit(VertexOutLit in [[stage_in]],
                             constant LightingUniforms& lighting [[buffer(2)]])
{
    const float3 N = normalize(in.normalVS);
    float3 rgb = in.albedo * lighting.ambient;

    const uint count = min(lighting.lightCount, kMaxLights);
    for (uint i = 0; i < count; ++i) {
        // type=0 directional: L = dirVS
        // type=1 point:       L = normalize(lightPosVS - posVS), 并用 range 做简单衰减
    }
    return float4(rgb, 1.0);
}
```

## 3) Renderer：移除硬编码光，改为消费 lighting rig + 绑定光照 buffer

### Before（硬编码世界方向光）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:modelMatrix:)
// Purpose (before): Renderer 内部写死 lightDirWorld，并在 lit 分支把它塞进 UniformsLit。
func drawFrame(camera: RenderCamera, modelMatrix: simd_float4x4) {
    let viewModel = camera.viewMatrix * modelMatrix
    let lightDirWorld = simd_normalize(SIMD3<Float>(0.35, 0.85, 0.25))
    let lightDirVS4 = camera.viewMatrix * SIMD4<Float>(lightDirWorld, 0.0)
    // ...
}
```

### After（系统性入口：`lighting` 作为 drawFrame 参数；buffer index=2）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:lighting:modelMatrix:)
// Purpose (after):
// - Scene 传入 lighting rig；Renderer 只负责把它转换成 VIEW-space GPU buffer。
// - lit pipeline：vertex buffer(0)=mesh vertices, vertex bytes(1)=MeshUniformsLit
//                fragment buffer(2)=LightingUniforms
func drawFrame(camera: RenderCamera, lighting: RenderLightingRig, modelMatrix: simd_float4x4) {
    let viewModel = camera.viewMatrix * modelMatrix

    if meshShadingMode == .litLambert {
        LightingSystem.writeGPUUniforms(rig: lighting, viewMatrix: camera.viewMatrix, into: lightingUniformsBuffer)
    }

    // lit 分支：
    var meshU = MeshUniformsLit(mvp: mvp, modelView: viewModel, normalMatrix: normalMatrix)
    enc.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)
    enc.setFragmentBuffer(lightingUniformsBuffer, offset: 0, index: 2)

    // axes/labels：仍然 unlit，不读取 lighting buffer
}
```

## 4) Scene / Runtime：Scene 提供 lighting，runtime 透传（不塞进 Renderer）

### After（Scene：新增 `renderLighting`）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Purpose: 默认启用 headlight（point at camera in VIEW space）。
private let lighting = RenderLightingRig.headlightPoint()

var renderLighting: RenderLightingRig {
    lighting
}
```

### After（Runtime：把 Scene 的 lighting 传给 Renderer）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
// Purpose: 透传 renderLighting，形成稳定数据流。
renderer.drawFrame(camera: demoScene.renderCamera,
                   lighting: demoScene.renderLighting,
                   modelMatrix: demoScene.frameState.modelMatrix)
```

## 5) 如何配置：只用头灯 / 叠加世界灯

```swift
// Example: 在 Scene 里自定义 lighting rig
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift (示例写法)
var renderLighting: RenderLightingRig {
    var rig = RenderLightingRig.headlightPoint(ambient: 0.10, intensity: 1.8, range: 12.0)

    // 叠加一个“太阳光”（世界方向固定，不随相机）
    rig.worldLights.append(.directional(
        directionWorld: simd_normalize(SIMD3<Float>(0.35, 0.85, 0.25)),
        color: SIMD3<Float>(1, 1, 1),
        intensity: 0.6
    ))
    return rig
}
```

