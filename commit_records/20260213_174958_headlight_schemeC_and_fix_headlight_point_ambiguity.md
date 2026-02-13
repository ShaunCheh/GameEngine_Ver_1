20260213_174958_headlight_schemeC_and_fix_headlight_point_ambiguity

## Summary

- **方案C实施（系统性）**：新增 `LightingSystem`（Scene lighting rig → VIEW-space GPU light buffer），支持多灯（Directional/Point）与相机头灯（Headlight）。
- **渲染管线打通**：`Scene.renderLighting` → `EngineRuntime.tickRenderFrame()` → `Renderer.drawFrame(camera:lighting:modelMatrix:)` → `Shaders.metal`（fragment 读取 `LightingUniforms`）。
- **错误修复**：修复 `LightingSystem.swift` 中 `HeadlightConfig.point(...)` 的 **Ambiguous use** 编译错误（原因是 enum case 与同名 static func 同签名）。

## 1) 方案C：新增 LightingSystem（CPU → GPU）

### Before（无此模块）

```swift
// Path: GameEngine_Ver_1/Rendering/LightingSystem.swift
// Before: 文件不存在（无 lighting rig / 无 light buffer 打包逻辑）
// (no file)
```

### After（新增 lighting rig + GPU packing）

```swift
// Path: GameEngine_Ver_1/Rendering/LightingSystem.swift
// Types: RenderLightingRig / RenderLight / HeadlightConfig / LightingSystem
// Purpose:
// - Scene 用 RenderLightingRig 描述世界灯 + 相机头灯
// - Renderer 使用 viewMatrix 把世界灯转到 VIEW space，并写入固定布局的 MTLBuffer
// - Shader 只读取 VIEW-space lights：头灯 point light 的 posVS 恒为 (0,0,0)
struct RenderLightingRig: Equatable {
    var ambientIntensity: Float = 0.12
    var worldLights: [RenderLight] = []
    var headlight: HeadlightConfig? = .point(color: SIMD3<Float>(1, 1, 1), intensity: 1.8, range: 12.0)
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

    // GPU struct：3x float4（16B 对齐），与 MSL 侧 LightGPU 一一对应
    struct LightGPU {
        var posVS_type: SIMD4<Float>      // xyz=posVS, w=type(0 dir / 1 point)
        var dirVS_range: SIMD4<Float>     // xyz=dirVS, w=range(for point)
        var color_intensity: SIMD4<Float> // rgb=color, w=intensity
    }

    static func writeGPUUniforms(rig: RenderLightingRig, viewMatrix: simd_float4x4, into buffer: MTLBuffer) {
        // 1) rig.worldLights: world→view（dir w=0 / pos w=1）
        // 2) rig.headlight: 直接写入 view space（point headlight: posVS=(0,0,0)）
        // 3) 写入 Header + lights[maxLights]
    }
}
```

## 2) Shader：Lit 从“单灯”升级为“多灯循环 + ambient”

### Before（单方向光：用 `lightDirVS_ambient`）

```metal
// Path: GameEngine_Ver_1/Rendering/Shaders.metal
// Function: fragment_lit
// Purpose (before): 仅支持 1 个方向光 + ambient（无法表达 point/headlight/multi-light）。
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

### After（LightingUniforms：directional+point；点光需要 posVS）

```metal
// Path: GameEngine_Ver_1/Rendering/Shaders.metal
// Functions: vertex_lit / fragment_lit
// Purpose (after):
// - vertex_lit 输出 posVS（用于 point/headlight 计算 toLight）
// - fragment_lit 读取 LightingUniforms([[buffer(2)]]) 并循环 lights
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
    // rgb starts from ambient term
    // then sum directional / point contributions
}
```

## 3) Renderer：不再硬编码光源，改为消费 Scene lighting + 绑定 buffer

### Before（Renderer 内部写死光方向）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:modelMatrix:)
// Purpose (before): 光源被硬编码在 Renderer 内部，不可按 Scene 配置，也不支持 headlight/多灯。
func drawFrame(camera: RenderCamera, modelMatrix: simd_float4x4) {
    let viewModel = camera.viewMatrix * modelMatrix
    let lightDirWorld = simd_normalize(SIMD3<Float>(0.35, 0.85, 0.25))
    // ...
}
```

### After（Renderer.drawFrame 接受 lighting，lit 时绑定到 fragment buffer(2)）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:lighting:modelMatrix:)
// Purpose (after):
// - 由 Scene 传入 lighting rig
// - Renderer 每帧写入 lightingUniformsBuffer 并绑定到 fragment index=2
func drawFrame(camera: RenderCamera, lighting: RenderLightingRig, modelMatrix: simd_float4x4) {
    let viewModel = camera.viewMatrix * modelMatrix

    if meshShadingMode == .litLambert {
        LightingSystem.writeGPUUniforms(rig: lighting, viewMatrix: camera.viewMatrix, into: lightingUniformsBuffer)
    }

    // lit 分支：
    enc.setFragmentBuffer(lightingUniformsBuffer, offset: 0, index: 2)
}
```

## 4) Scene / Runtime：系统性入口（Scene 提供 renderLighting，runtime 透传）

### Before（无 renderLighting，无法系统配置 headlight）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
// Purpose (before): renderer.drawFrame 只有 camera+modelMatrix。
renderer.drawFrame(camera: demoScene.renderCamera,
                   modelMatrix: demoScene.frameState.modelMatrix)
```

### After（Scene 提供 + runtime 透传）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Purpose: 默认启用 point headlight（相机头灯）。
private let lighting = RenderLightingRig.headlightPoint()

var renderLighting: RenderLightingRig { lighting }
```

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
// Purpose: 透传 Scene lighting，使光照来源可追踪、可复用、可录制。
renderer.drawFrame(camera: demoScene.renderCamera,
                   lighting: demoScene.renderLighting,
                   modelMatrix: demoScene.frameState.modelMatrix)
```

## 5) 错误修复：`Ambiguous use of 'point(color:intensity:range:)'`

### Error

```text
// File: GameEngine_Ver_1/Rendering/LightingSystem.swift
// Location: RenderLightingRig.headlight 默认值
LightingSystem.swift:18:40 Ambiguous use of 'point(color:intensity:range:)'
```

### Root Cause（同一个 enum 里：case 与 static func 同名同签名）

#### Before（存在歧义）

```swift
// Path: GameEngine_Ver_1/Rendering/LightingSystem.swift
// Type: HeadlightConfig
// Purpose (before): 同时定义 enum case 与同名 convenience static func，导致 `.point(...)` 解析歧义。
enum HeadlightConfig: Equatable {
    case point(color: SIMD3<Float>, intensity: Float, range: Float)

    static func point(color: SIMD3<Float> = SIMD3<Float>(1, 1, 1),
                      intensity: Float = 1.8,
                      range: Float = 12.0) -> HeadlightConfig {
        .point(color: color, intensity: intensity, range: range)
    }
}
```

#### After（删除同名 static func，保留 enum case 构造器）

```swift
// Path: GameEngine_Ver_1/Rendering/LightingSystem.swift
// Type: HeadlightConfig
// Purpose (after): 只保留 enum case（case 本身就是构造器），消除 `.point(...)` 的歧义。
enum HeadlightConfig: Equatable {
    case directional(color: SIMD3<Float>, intensity: Float, directionVS: SIMD3<Float>)
    case point(color: SIMD3<Float>, intensity: Float, range: Float)
}
```

