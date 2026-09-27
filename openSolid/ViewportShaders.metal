#include <metal_stdlib>
using namespace metal;

struct CADVertex {
    float3 position;
    float4 color;
};

struct CADVertexOut {
    float4 position [[position]];
    float4 color;
};

vertex CADVertexOut viewport_vertex(
    uint vertexID [[vertex_id]],
    const device CADVertex *vertices [[buffer(0)]]) {
    CADVertexOut output;
    output.position = float4(vertices[vertexID].position, 1.0);
    output.color = vertices[vertexID].color;
    return output;
}

fragment float4 viewport_fragment(CADVertexOut input [[stage_in]]) {
    return input.color;
}
