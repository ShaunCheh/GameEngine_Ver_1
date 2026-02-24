#include <metal_stdlib>
using namespace metal;

struct VertexIn {
    float3 position [[attribute(0)]];
    float3 color    [[attribute(1)]];
};

// Skinned unlit input (Phase 0 skinning pipeline).
struct VertexInSkinned {
    float3 position [[attribute(0)]];
    float3 color    [[attribute(1)]];
    uchar4 joints0  [[attribute(3)]];
    float4 weights0 [[attribute(4)]];
};

struct Uniforms {
    float4x4 mvp;
};

struct VertexOut {
    float4 position [[position]];
    float3 color;
};

vertex VertexOut vertex_main(VertexIn in [[stage_in]],
                             constant Uniforms& u [[buffer(1)]])
{
    VertexOut out;
    out.position = u.mvp * float4(in.position, 1.0);
    out.color = in.color;
    return out;
}

vertex VertexOut vertex_main_skinned(VertexInSkinned in [[stage_in]],
                                     constant Uniforms& u [[buffer(1)]],
                                     const device float4x4* jointMatrices [[buffer(3)]])
{
    // 4-bone linear blend skinning in MODEL space.
    float4 pos = float4(0.0);
    const float4 p = float4(in.position, 1.0);
    const uchar4 j = in.joints0;
    for (uint k = 0; k < 4; ++k) {
        const uint ji = (uint)j[k];
        const float w = in.weights0[k];
        pos += (jointMatrices[ji] * p) * w;
    }

    VertexOut out;
    out.position = u.mvp * pos;
    out.color = in.color;
    return out;
}

fragment float4 fragment_main(VertexOut in [[stage_in]])
{
    return float4(in.color, 1.0);
}

// MARK: - Lit (Lambert)

struct VertexInLit {
    float3 position [[attribute(0)]];
    float3 albedo   [[attribute(1)]];
    float3 normal   [[attribute(2)]];
};

// Skinned lit input (Phase 0 skinning pipeline).
struct VertexInLitSkinned {
    float3 position [[attribute(0)]];
    float3 albedo   [[attribute(1)]];
    float3 normal   [[attribute(2)]];
    uchar4 joints0  [[attribute(3)]];
    float4 weights0 [[attribute(4)]];
};

struct MeshUniformsLit {
    float4x4 mvp;
    float4x4 modelView;
    float3x3 normalMatrix;
};

struct VertexOutLit {
    float4 position [[position]];
    float3 albedo;
    float3 posVS;
    float3 normalVS;
};

// Must match `LightingSystem.maxLights` in Swift.
constant uint kMaxLights = 8;

// Packed light as 3 float4s (mirrors Swift `LightingSystem.LightGPU`).
struct LightGPU {
    float4 posVS_type;        // xyz=posVS (point), w=type (0=directional, 1=point)
    float4 dirVS_range;       // xyz=dirVS (directional), w=range (point)
    float4 color_intensity;   // rgb=color, w=intensity
};

struct LightingUniforms {
    uint lightCount;
    float ambient;
    float2 _pad0;
    LightGPU lights[kMaxLights];
};

vertex VertexOutLit vertex_lit(VertexInLit in [[stage_in]],
                               constant MeshUniformsLit& u [[buffer(1)]])
{
    VertexOutLit out;
    const float4 posMS = float4(in.position, 1.0);
    out.position = u.mvp * posMS;
    out.albedo = in.albedo;
    out.posVS = (u.modelView * posMS).xyz;
    out.normalVS = normalize(u.normalMatrix * in.normal);
    return out;
}

vertex VertexOutLit vertex_lit_skinned(VertexInLitSkinned in [[stage_in]],
                                       constant MeshUniformsLit& u [[buffer(1)]],
                                       const device float4x4* jointMatrices [[buffer(3)]])
{
    // 4-bone linear blend skinning in MODEL space.
    float4 posMS = float4(0.0);
    float3 nMS = float3(0.0);
    const float4 p = float4(in.position, 1.0);
    const float3 n0 = in.normal;
    const uchar4 j = in.joints0;
    for (uint k = 0; k < 4; ++k) {
        const uint ji = (uint)j[k];
        const float w = in.weights0[k];
        const float4x4 jm = jointMatrices[ji];
        posMS += (jm * p) * w;
        nMS += (float3x3(jm[0].xyz, jm[1].xyz, jm[2].xyz) * n0) * w;
    }
    nMS = normalize(nMS);

    VertexOutLit out;
    out.position = u.mvp * posMS;
    out.albedo = in.albedo;
    out.posVS = (u.modelView * posMS).xyz;
    out.normalVS = normalize(u.normalMatrix * nMS);
    return out;
}

fragment float4 fragment_lit(VertexOutLit in [[stage_in]],
                             constant LightingUniforms& lighting [[buffer(2)]])
{
    const float3 N = normalize(in.normalVS);
    float3 rgb = in.albedo * lighting.ambient;

    const uint count = min(lighting.lightCount, kMaxLights);
    for (uint i = 0; i < count; ++i) {
        const LightGPU l = lighting.lights[i];
        const float type = l.posVS_type.w; // 0=directional, 1=point

        float3 L = float3(0.0, 0.0, 1.0);
        float atten = 1.0;

        if (type < 0.5) {
            // Directional: constant to-light direction in VIEW space.
            L = normalize(l.dirVS_range.xyz);
        } else {
            // Point: compute to-light vector in VIEW space and apply simple range falloff.
            const float3 lightPosVS = l.posVS_type.xyz;
            const float3 toLight = lightPosVS - in.posVS;
            const float dist = length(toLight);
            if (dist > 1e-4) {
                L = toLight / dist;
            }

            const float range = l.dirVS_range.w;
            if (range > 0.0) {
                const float t = clamp(1.0 - (dist / range), 0.0, 1.0);
                atten = t * t;
            }
        }

        const float ndotl = max(dot(N, L), 0.0);
        const float3 lightColor = l.color_intensity.rgb;
        const float intensity = l.color_intensity.w;

        rgb += in.albedo * lightColor * (intensity * ndotl * atten);
    }

    return float4(rgb, 1.0);
}

// MARK: - UI overlay (Immediate-mode)

struct VertexInUI {
    float2 posPx [[attribute(0)]];
    float2 uv    [[attribute(1)]];
    float4 color [[attribute(2)]];
};

struct UIUniforms {
    float2 viewportSizePx;
};

struct VertexOutUI {
    float4 position [[position]];
    float2 uv;
    float4 color;
};

vertex VertexOutUI vertex_ui(VertexInUI in [[stage_in]],
                             constant UIUniforms& u [[buffer(1)]])
{
    VertexOutUI out;
    // Input is window pixel space, origin at top-left, y down.
    const float2 ndc = float2(
        (in.posPx.x / max(u.viewportSizePx.x, 1.0)) * 2.0 - 1.0,
        1.0 - (in.posPx.y / max(u.viewportSizePx.y, 1.0)) * 2.0
    );
    out.position = float4(ndc, 0.0, 1.0);
    out.uv = in.uv;
    out.color = in.color;
    return out;
}

fragment float4 fragment_ui(VertexOutUI in [[stage_in]],
                            texture2d<float> atlas [[texture(0)]],
                            sampler s [[sampler(0)]])
{
    const float a = atlas.sample(s, in.uv).r;
    return float4(in.color.rgb, in.color.a * a);
}

