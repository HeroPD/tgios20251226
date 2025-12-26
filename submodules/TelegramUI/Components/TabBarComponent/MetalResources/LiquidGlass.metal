//
//  LiquidGlass.metal
//  TabBarComponentBundle
//
//  Created by Munkhuu E on 2025.12.21.
//

#include <metal_stdlib>
using namespace metal;

struct QuadVertexOut {
    float4 position [[position]];
    float2 uv;
};

constant static float2 quadVertices[6] = {
    float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
    float2(1.0, 0.0), float2(0.0, 1.0), float2(1.0, 1.0)
};

vertex QuadVertexOut liquid_glass_vertex(
    constant float4 &rect [[ buffer(0) ]],
    uint vid [[ vertex_id ]]
) {
    float2 quadVertex = quadVertices[vid];
    QuadVertexOut out;
    out.position = float4(rect.x + quadVertex.x * rect.z, rect.y + quadVertex.y * rect.w, 0.0, 1.0);
    out.position.x = -1.0 + out.position.x * 2.0;
    out.position.y = -1.0 + out.position.y * 2.0;
    out.uv = quadVertex;
    return out;
}

constant float F0 = ((1.5 - 1.0003) / (1.5 + 1.0003)) * ((1.5 - 1.0003) / (1.5 + 1.0003));

float linearStep(float a,float b,float x){ return clamp((x-a)/(b-a), 0.0, 1.0); }

float sdCapsule2D(float2 p, float2 a, float2 b, float r) {
    float2 pa = p - a, ba = b - a;
    float h = clamp(dot(pa,ba)/dot(ba,ba), 0.0, 1.0);
    return length(pa - ba*h) - r;
}

fragment float4 liquid_glass_fragment(
    QuadVertexOut in [[stage_in]],
    constant float &iTime [[buffer(0)]],
    constant float2 &iResolution [[buffer(1)]],
    constant float2 &iEdgeInset [[buffer(2)]],
    constant float2 &iRenderPointUV [[buffer(3)]],
    constant float2 &iItemSize [[buffer(4)]],
    texture2d<float> tex [[texture(0)]]
) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
    
    
    float REFRACT_DIST = iItemSize.y;
    float REFLECT_DIST = iItemSize.x;
    float PILL_RADIUS = iItemSize.y/1.6;
    float PILL_LENGTH = iItemSize.x/2.4;
    
    float2 invRes = 1.0 / iResolution;
    float2 position = in.uv * iResolution + float2(0.0, 8.0);
    float2 center = float2(clamp(iRenderPointUV.x, 0.15 * iResolution.x, 0.85 * iResolution.x), iResolution.y * 0.5);
    
    float2 halfL = float2(PILL_LENGTH * 0.5, 0.0);
    float2 pa = in.uv * iResolution - (center - halfL);
    float2 ba = halfL * 2.0;
    float h = saturate(dot(pa, ba) / dot(ba, ba));
    float d = length(pa - ba * h) - PILL_RADIUS;
    
    float4 bg = tex.sample(s, in.uv);
    float mask = smoothstep(0.0, -2.0, d);
    if (mask <= 0.0) return float4(0.0);

    float sdfFactor = clamp((d + PILL_RADIUS) / PILL_RADIUS, 0.0, 1.0);
    sdfFactor = pow(sdfFactor, 7.0);
    float3 capsuleNormal = normalize(float3(pa - ba * h, 0.0));
    float3 normal = normalize(mix(float3(0.0, 0.2, -0.98), capsuleNormal, sdfFactor));

    float lod = sdfFactor * 2.0 + 0.5;
    float3 iors = float3(1.55, 1.5, 1.45);
    float3 refrRGB;
    
    float3 refrR = refract(float3(0,0,1), normal, 1.0 / iors.r);
    float3 refrG = refract(float3(0,0,1), normal, 1.0 / iors.g);
    float3 refrB = refract(float3(0,0,1), normal, 1.0 / iors.b);

    refrRGB.r = tex.sample(s, (position + refrR.xy * (REFRACT_DIST / max(abs(refrR.z), 0.1))) * invRes, level(lod)).r;
    refrRGB.g = tex.sample(s, (position + refrG.xy * (REFRACT_DIST / max(abs(refrG.z), 0.1))) * invRes, level(lod)).g;
    refrRGB.b = tex.sample(s, (position + refrB.xy * (REFRACT_DIST / max(abs(refrB.z), 0.1))) * invRes, level(lod)).b;

    float fres = F0 + (1.0 - F0) * pow(1.0 - saturate(dot(float3(0,0,-1), normal)), 5.0);
    float3 reflDir = reflect(float3(0,0,1), normal);
    float2 ruv = (position + reflDir.xy * (REFLECT_DIST / max(abs(reflDir.z), 0.1))) * invRes;
    float3 reflCol = tex.sample(s, ruv, level(3.0)).rgb;

    float3 glassRGB = mix(refrRGB, reflCol, fres);
    
    float3 finalRGB = mix(bg.rgb, glassRGB, mask);
    
    return float4(finalRGB, bg.a);
}

fragment float4 liquid_glass_background_fragment(
    QuadVertexOut in [[stage_in]],
    constant float &iTime [[buffer(0)]],
    constant float2 &iResolution [[buffer(1)]],
    texture2d<float> tex [[texture(0)]]
) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
    
    
    float REFRACT_DIST = iResolution.y;
    float REFLECT_DIST = iResolution.x;
    float PILL_RADIUS = iResolution.y/1.75;
    float PILL_LENGTH = iResolution.x/2.4;
    
    float2 invRes = 1.0 / iResolution;
    float2 position = in.uv * iResolution;
    float2 center = float2(iResolution.x * 0.5, iResolution.y * 0.5);
    
    float2 halfL = float2(PILL_LENGTH * 0.5, 0.0);
    float2 pa = in.uv * iResolution - (center - halfL);
    float2 ba = halfL * 2.0;
    float h = saturate(dot(pa, ba) / dot(ba, ba));
    float d = length(pa - ba * h) - PILL_RADIUS;
    
    float4 bg = tex.sample(s, in.uv);
    float mask = smoothstep(0.0, -2.0, d);
    if (mask <= 0.0) return float4(0.0);

    float sdfFactor = clamp((d + PILL_RADIUS) / PILL_RADIUS, 0.0, 1.0);
    sdfFactor = pow(sdfFactor, 7.0);float3 capsuleNormal = normalize(float3(pa - ba * h, 0.0));
    float3 normal = normalize(mix(float3(0.0, 0.2, -0.98), capsuleNormal, sdfFactor));

    float lod = sdfFactor * 2.0 + 0.5;
    float3 iors = float3(1.55, 1.5, 1.45);
    float3 refrRGB;
    
    float3 refrR = refract(float3(0,0,1), normal, 1.0 / iors.r);
    float3 refrG = refract(float3(0,0,1), normal, 1.0 / iors.g);
    float3 refrB = refract(float3(0,0,1), normal, 1.0 / iors.b);

    refrRGB.r = tex.sample(s, (position + refrR.xy * (REFRACT_DIST / max(abs(refrR.z), 0.1))) * invRes, level(lod)).r;
    refrRGB.g = tex.sample(s, (position + refrG.xy * (REFRACT_DIST / max(abs(refrG.z), 0.1))) * invRes, level(lod)).g;
    refrRGB.b = tex.sample(s, (position + refrB.xy * (REFRACT_DIST / max(abs(refrB.z), 0.1))) * invRes, level(lod)).b;

    float fres = F0 + (1.0 - F0) * pow(1.0 - saturate(dot(float3(0,0,-1), normal)), 5.0);
    float3 reflDir = reflect(float3(0,0,1), normal);
    float2 ruv = (position + reflDir.xy * (REFLECT_DIST / max(abs(reflDir.z), 0.1))) * invRes;
    float3 reflCol = tex.sample(s, ruv, level(3.0)).rgb;

    float3 glassRGB = mix(refrRGB, reflCol, fres);
    
    float3 finalRGB = mix(bg.rgb, glassRGB, mask);
    
    return float4(finalRGB, bg.a);
}

