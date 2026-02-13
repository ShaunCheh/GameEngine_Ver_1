#include <metal_stdlib>
using namespace metal;

struct VertexIn {
    float3 position [[attribute(0)]];
    float3 color    [[attribute(1)]];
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

struct UniformsLit {
    float4x4 mvp;
    float3x3 normalMatrix;
    float4 lightDirVS_ambient; // xyz: light direction in view space, w: ambient intensity
};

struct VertexOutLit {
    float4 position [[position]];
    float3 albedo;
    float3 normalVS;
};

vertex VertexOutLit vertex_lit(VertexInLit in [[stage_in]],
                               constant UniformsLit& u [[buffer(1)]])
{
    VertexOutLit out;
    out.position = u.mvp * float4(in.position, 1.0);
    out.albedo = in.albedo;
    out.normalVS = normalize(u.normalMatrix * in.normal);
    return out;
}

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

