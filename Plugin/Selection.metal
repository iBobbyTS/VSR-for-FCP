#include <metal_stdlib>
using namespace metal;

vertex float4 canvasTriangle(uint id [[vertex_id]]) {
    return float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1);
}

// Fragment positions already index the OSC surface in the host's canvas units.
fragment float4 selectionOverlay(float4 pixel [[position]], constant float2 *points [[buffer(0)]],
                                 constant int &active [[buffer(1)]]) {
    float edge = INFINITY, handle = INFINITY;
    int side = 0, corner = 0;
    for (int i = 0; i < 4; ++i) {
        float2 p = pixel.xy - points[i], v = points[(i+1)%4] - points[i];
        float d = length(p - v * saturate(dot(p,v)/max(1e-6f,dot(v,v))));
        if (d < edge) { edge = d; side = i+5; }
        if (length(p) < handle) { handle = length(p); corner = i+1; }
    }
    float3 accent = float3(1.0,0.72,0.12);
    bool hot = active == side || active == 9;
    float r = active == corner ? 8 : 6;
    bool dotPixel = handle < r+2;
    float dist = dotPixel ? handle-r : edge-(hot ? 1.8f : 1.1f);
    float alpha = 1-smoothstep(0.6f,1.8f,dist);
    float3 color = (dotPixel ? active == corner : hot) ? accent : float3(1);
    return float4(mix(color,float3(0.035f),smoothstep(-0.8f,0.3f,dist))*alpha,alpha);
}
