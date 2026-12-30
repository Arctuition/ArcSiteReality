//
//  ARFenceLookDetail.metal
//  ArcSiteRealityKit
//
//  Dark board edges and wood grain on the face coordinates of ARFenceLookDetail.swift. Both keep the mean brightness.
//

#include <RealityKit/RealityKit.h>
using namespace metal;

constexpr sampler kGrainSampler(
    coord::normalized,
    address::repeat,
    filter::linear,
    mip_filter::linear,
    max_anisotropy(8)
);

[[visible]]
void lookDetailSurface(realitykit::surface_parameters params) {
    auto constants = params.material_constants();
    auto surface = params.surface();
    float4 look = params.uniforms().custom_parameter();  // edge darkness, edge width in metres, grain
    float3 color = float3(constants.base_color_tint());

    float2 uv = params.geometry().uv0();
    float2 cell = floor(uv);
    float seed = floor(cell.x / 1024.0f);
    bool isFlat = seed < 8.0f;
    seed = isFlat ? seed : seed - 8.0f;
    float2 size = float2(fmod(cell.x, 1024.0f), cell.y) * 0.002f;
    float2 place = saturate((uv - cell - 0.25f) * 2.0f) * size;  // metres from the face's corner
    float2 texel = max(fwidth(uv - cell) * 2.0f * size, 1e-6f);

    if (look.x > 0.0f && isFlat) {
        // Half of the narrow side at most, or a thin face is all edge.
        float width = min(look.y, 0.25f * min(size.x, size.y));
        float2 distances = min(place, size - place);
        bool isAcross = distances.x < distances.y;
        // An edge thinner than a pixel is drawn a pixel wide and that much fainter, so it does not flicker.
        float drawn = max(width, isAcross ? texel.x : texel.y);
        float fade = 1.0f - saturate((isAcross ? distances.x : distances.y) / drawn);
        float inner = (1.0f - 2.0f * width / size.x) * (1.0f - 2.0f * width / size.y);
        float mean = 1.0f - 0.85f * look.x * (1.0f - inner) / 3.0f;
        color *= (1.0f - 0.85f * look.x * width / drawn * fade * fade) / mean;
    }
    if (look.z > 0.0f) {
        float2 at = place / float2(0.5f, 2.0f) + seed * float2(0.381f, 0.617f);
        float tone = params.textures().custom().sample(kGrainSampler, at, gradient2d(dfdx(at), dfdy(at))).r - 0.5f;
        float board = (fmod(seed * 3.0f, 8.0f) - 3.5f) / 3.5f;
        float shade = 1.0f + look.z * (1.1f * tone + 0.07f * board);
        // Late wood is redder as well as darker.
        color *= pow(max(shade, 0.05f), float3(0.85f, 1.0f, 1.2f));
    }

    surface.set_base_color(half3(saturate(color)));
    surface.set_metallic(constants.metallic_scale());
    surface.set_roughness(constants.roughness_scale());
    surface.set_specular(constants.specular_scale());
    surface.set_clearcoat(constants.clearcoat_scale());
    surface.set_clearcoat_roughness(constants.clearcoat_roughness_scale());
    surface.set_ambient_occlusion(1.0h);
    surface.set_opacity(1.0h);
}
