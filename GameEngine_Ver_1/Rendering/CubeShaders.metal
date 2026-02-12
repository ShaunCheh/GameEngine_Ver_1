#include <metal_stdlib>
using namespace metal;

struct CubeVertexIn {
    float3 position [[attribute(0)]];
    float4 color    [[attribute(1)]];
};

struct CubeVertexOut {
    float4 position [[position]];
    float4 color;
};

struct CubeUniforms {
    float4x4 mvp;
};

vertex CubeVertexOut cube_vertex_main(CubeVertexIn in                 [[stage_in]],
                                      constant CubeUniforms& uniforms [[buffer(1)]])
{
    CubeVertexOut out;
    out.position = uniforms.mvp * float4(in.position, 1.0);
    out.color = in.color;
    return out;
}

fragment float4 cube_fragment_main(CubeVertexOut in [[stage_in]]) {
    return in.color;
}

