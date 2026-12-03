#include <metal_stdlib>
#include <RealityKit/RealityKit.h>

using namespace metal;

[[visible]]
void tourSkin(realitykit::surface_parameters parameters) {
    constexpr sampler textureSampler(coord::normalized, address::clamp_to_edge,
                                     filter::linear, mip_filter::linear);
    const float2 st = parameters.geometry().uv0();
    const float2 uv(st.x, 1.0f - st.y);
    const auto textures = parameters.textures();
    auto surface = parameters.surface();
    const half3 zones = textures.custom().sample(textureSampler, uv).rgb;
    const float4 motion = parameters.uniforms().custom_parameter();
    const half flush = half(motion.x) * zones.r;
    const half3 skin = textures.base_color().sample(textureSampler, uv).rgb
        * half3(parameters.material_constants().base_color_tint());
    // Multiply the underlying pigment so the flush follows the selected complexion.
    surface.set_base_color(skin * (1.0h + flush * half3(0.17h, -0.15h, -0.12h)));
    const half visorShade = half(motion.y) * zones.g;
    surface.set_ambient_occlusion(1.0h - 0.42h * visorShade);
    surface.set_specular(0.15h * (1.0h - 0.28h * zones.b));
    surface.set_roughness(0.76h);
    const float3 pores = float3(realitykit::unpack_normal(textures.normal().sample(textureSampler, uv).rgb));
    surface.set_normal(normalize(mix(float3(0, 0, 1), pores, 0.55f)));
    surface.set_metallic(0.0h);
}
