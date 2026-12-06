#include <metal_stdlib>
#include <RealityKit/RealityKit.h>

using namespace metal;

static half portraitZone(float2 point, float2 center, float2 radii) {
    return half(1.0f - smoothstep(0.0f, 1.0f, length((point - center) / radii)));
}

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
    const half flush = (0.24h + 0.76h * half(motion.x)) * zones.r;
    const half3 skin = textures.base_color().sample(textureSampler, uv).rgb
        * half3(parameters.material_constants().base_color_tint());
    // Multiply the underlying pigment so the flush follows the selected complexion.
    surface.set_base_color(skin * (1.0h + flush * half3(0.17h, -0.15h, -0.12h)));
    const half visorShade = half(motion.y) * zones.g;
    surface.set_ambient_occlusion(1.0h - 0.26h * visorShade);
    surface.set_specular(0.20h * (1.0h - 0.28h * zones.b));
    surface.set_roughness(0.68h);
    const float3 pores = float3(realitykit::unpack_normal(textures.normal().sample(textureSampler, uv).rgb));
    surface.set_normal(normalize(mix(float3(0, 0, 1), pores, 0.39f)));
    surface.set_metallic(0.0h);
}

// Raul's face is painted into the upper panel of his 1536 x 3584 atlas.
// Work in source pixels to isolate the eyelids, irises and mouth corners.
[[visible]]
void raulPortrait(realitykit::surface_parameters parameters) {
    constexpr sampler linearAtlas(coord::normalized, address::clamp_to_edge,
                                   filter::linear, mip_filter::linear);
    const half3 complexion = half3(parameters.material_constants().base_color_tint());
    const float2 size(1536, 3584);
    const float2 st = parameters.geometry().uv0();
    float2 pixel = float2(st.x, 1.0f - st.y) * size;
    // The hair uses its own strip of the shared atlas.
    if (st.y >= 0.44f && st.y <= 0.70f) {
        const half3 pigment = parameters.textures().base_color().sample(linearAtlas, pixel / size).rgb;
        const half luminance = dot(pigment, half3(0.2126h, 0.7152h, 0.0722h));
        auto hair = parameters.surface();
        hair.set_base_color(mix(pigment, half3(luminance), 0.18h) * complexion);
        hair.set_roughness(0.57h);
        hair.set_specular(0.24h);
        hair.set_metallic(0.0h);
        return;
    }
    // Keep the sock cuff opaque where the source photo shows bare skin.
    if (pixel.y > 3310.0f && pixel.y < 3355.0f) {
        auto sock = parameters.surface();
        sock.set_base_color(half3(0.016h,0.019h,0.039h));
        sock.set_roughness(0.86h);
        sock.set_specular(0.10h);
        return;
    }
    // Use a common albedo and keep only the fine texture. Let the moving
    // normals and the court lights shape both sides of the body.
    if (pixel.y > 2980.0f && pixel.y < 3300.0f) {
        auto skin = parameters.surface();
        const half3 source = parameters.textures().base_color().sample(linearAtlas, pixel / size).rgb;
        const half3 local = parameters.textures().base_color().sample(linearAtlas, pixel / size, level(3.0f)).rgb;
        const half detail = clamp((source.g-local.g)*0.42h,-0.026h,0.026h);
        const half knee = half(1.0f-smoothstep(0.0f,24.0f,abs(pixel.y-3076.0f)));
        const half shade = half(0.86f + 0.14f*smoothstep(2999.0f,3035.0f,pixel.y));
        skin.set_base_color((half3(0.54h,0.247h,0.126h)+detail-knee*half3(0.01h,0.016h,0.010h))*shade*complexion);
        skin.set_roughness(0.73h);
        skin.set_specular(0.16h);
        skin.set_metallic(0.0h);
        return;
    }
    const float4 expression = parameters.uniforms().custom_parameter();
    const float2 eye = pixel - (pixel.x < 768 ? float2(663,320) : float2(880,323));
    const float lid = (1.0f - smoothstep(38.0f,69.0f,abs(eye.x)))
                    * (1.0f - smoothstep(16.0f,46.0f,abs(eye.y)));
    const float pupil = 1.0f - smoothstep(17.0f,32.0f,length(eye));
    pixel.x -= pupil * expression.w;
    const float brow = 1.0f - smoothstep(0.0f,1.0f,length((eye + float2(0,42))/float2(82,27)));
    pixel.y += brow * (eye.x < 0 ? expression.y : expression.z) * 5.0f;
    pixel.y += lid * expression.x * (eye.y < 10.0f ? -30.0f : 18.0f);
    float2 mouth = pixel - float2(768,514);
    float corner = 1.0f - smoothstep(0.0f,1.0f,length((abs(mouth)-float2(100,0))/float2(103,67)));
    pixel.y += corner * 12.0f * (mouth.x < 0 ? expression.y : expression.z);
    auto surface = parameters.surface();
    const float2 blush = (abs(pixel - float2(768,396)) - float2(127,0)) / float2(85,65);
    const half warmth = half(1.0f - smoothstep(0.0f,1.0f,length(blush)));
    half3 pigment = parameters.textures().base_color().sample(linearAtlas, pixel / size).rgb;
    // Restore broad skin tone from the adjacent cheek while retaining the
    // atlas's fine detail. Keep the lower lash line outside the correction.
    if (eye.y > 22.0f && eye.y < 124.0f && abs(eye.x) < 92.0f) {
        const half underEye = portraitZone(eye,float2(0,64),float2(92,62))
                            * half(smoothstep(22.0f,41.0f,eye.y));
        const auto color = parameters.textures().base_color();
        const half3 local = color.sample(linearAtlas,pixel/size,level(3.0f)).rgb;
        const half3 cheek = color.sample(linearAtlas,(pixel+float2(0,42))/size,level(3.0f)).rgb;
        const half lift = clamp(dot(cheek-local,half3(0.2126h,0.7152h,0.0722h)),0.0h,0.19h);
        pigment += underEye*(0.76h*lift*half3(1.28h,0.97h,0.80h)+half3(0.023h,0.032h,0.035h));
    }
    // Let shade fall from the jaw onto the upper throat and gather
    // softly along the collar, without painting a line across the chin.
    half light = 1.0h;
    if (pixel.x < 1040 && pixel.y >= 800 && pixel.y <= 1022) {
        light = 0.77h + 0.23h*half(smoothstep(854.0f,900.0f,pixel.y))
              - 0.115h*half(smoothstep(898.0f,930.0f,pixel.y));
    }
    half moisture = 0.0h;
    if (pixel.y < 1022.0f) {
        const half lips = portraitZone(pixel, float2(768, 514), float2(112, 30));
        const half luminance = dot(pigment, half3(0.2126h, 0.7152h, 0.0722h));
        pigment = mix(pigment, half3(luminance), 0.16h * (1.0h - lips));
        const half forehead = portraitZone(pixel, float2(768, 232), float2(124, 74));
        const half nose = portraitZone(pixel, float2(768, 375), float2(40, 92));
        moisture = max(forehead, nose);
    }
    surface.set_base_color(light * pigment * complexion * (1.0h + warmth * half3(0.045h,-0.045h,-0.021h)));
    surface.set_specular(0.18h + 0.12h * moisture);
    surface.set_roughness(0.68h - 0.18h * moisture);
    surface.set_metallic(0.0h);
}

// Sara's atlas stores the face in the upper left quadrant. Tint only
// the cheekbones, nose and ears so her neck and hands retain their tone.
[[visible]]
void saraComplexion(realitykit::surface_parameters parameters) {
    constexpr sampler atlas(coord::normalized, address::clamp_to_edge,
                            filter::linear, mip_filter::linear);
    const float2 st = parameters.geometry().uv0();
    const float2 uv(st.x, 1.0f - st.y);
    const float2 face(abs(st.x - 0.25f), st.y);
    const float cheek = length((face - float2(0.102f,0.782f)) / float2(0.074f,0.082f));
    const float nose = length((face - float2(0,0.747f)) / float2(0.041f,0.044f));
    const float ear = length((face - float2(0.211f,0.821f)) / float2(0.034f,0.085f));
    const half warmth = half(1.0f - smoothstep(0.0f,1.0f,min(cheek,min(nose,ear))));
    const auto pigment = parameters.textures().base_color();
    half3 color = pigment.sample(atlas,uv).rgb;
    auto surface = parameters.surface();
    const half3 complexion = half3(parameters.material_constants().base_color_tint());
    const half forehead = portraitZone(st, float2(0.25f, 0.90f), float2(0.087f, 0.062f));
    const half bridge = portraitZone(st, float2(0.25f, 0.775f), float2(0.035f, 0.067f));
    const half moisture = max(forehead, bridge);
    const half faceMask = portraitZone(st,float2(0.25f,0.805f),float2(0.206f,0.198f));
    const half3 smoothColor = pigment.sample(atlas,uv,level(2.0f)).rgb;
    color += faceMask*(0.30h*(color-smoothColor)+color*half3(0.017h,0.041h,0.059h));
    // The scan includes a second shadow under the cheekbones, a dark
    // spot and a hard jaw outline. Match the adjacent neutral skin before
    // lighting, retaining the original lips, nose, blush and wardrobe tint.
    const float side = smoothstep(0.060f,0.098f,face.x);
    const float jaw = 1.0f-smoothstep(0.585f,0.620f,face.y);
    const float lower = 1.0f-smoothstep(0.708f,0.781f,face.y);
    const float skin = smoothstep(0.515f,0.564f,face.y)
                     * (1.0f-smoothstep(0.178f,0.219f,face.x));
    const half mask = half(skin*max(jaw,side*lower));
    const half3 neutral = pigment.sample(atlas,float2(0.461f,0.32f),level(4.0f)).rgb;
    // A narrow strip behind one ear spans both sides of the face atlas.
    // Its U gradient crosses the mouth and eye in a single triangle.
    const float seam = smoothstep(6.0f,14.0f,fwidth(st.x) / max(0.003f,fwidth(st.y)))
                     * smoothstep(0.52f,0.57f,st.y);
    color = mix(color,neutral,max(mask*0.94h,half(seam)));
    surface.set_base_color(color * complexion * (1.0h + warmth * half3(0.07h,-0.073h,-0.035h)));
    surface.set_roughness(0.67h - 0.17h * moisture);
    surface.set_specular(0.19h + 0.12h * moisture);
    surface.set_metallic(0.0h);
}

// Both eye patches use the same atlas scale. A small reflected softbox
// stays on each iris as its patch follows the gaze and closes with the lid.
[[visible]]
void saraEye(realitykit::surface_parameters parameters) {
    constexpr sampler atlas(coord::normalized, address::clamp_to_edge,
                            filter::linear, mip_filter::linear);
    const float2 st = parameters.geometry().uv0();
    const float2 uv(st.x, 1.0f - st.y);
    const half3 pigment = parameters.textures().base_color().sample(atlas, uv).rgb;
    const float dx = min(abs(st.x - 0.138f), abs(st.x - 0.129f));
    const float radius = length(float2(dx, st.y - 0.380f));
    const half glint = half(1.0f - smoothstep(0.0008f, 0.0036f, radius));
    auto surface = parameters.surface();
    surface.set_base_color(pigment);
    surface.set_emissive_color(half3(0.46h,0.51h,0.56h) * glint);
    surface.set_roughness(0.19h);
    surface.set_specular(0.4h);
    surface.set_metallic(0.0h);
}

// Keep the original kit color and folds on their atlas. Tile only the
// lighting detail, so close-up knit stays fine and filters out at court distance.
[[visible]]
void courtFabric(realitykit::surface_parameters parameters) {
    constexpr sampler atlas(coord::normalized, address::clamp_to_edge,
                            filter::linear, mip_filter::linear);
    constexpr sampler fabric(coord::normalized, address::repeat,
                             filter::linear, mip_filter::linear);
    const float2 st = parameters.geometry().uv0();
    const float2 uv(st.x, 1.0f - st.y);
    const float4 weave = parameters.uniforms().custom_parameter();
    const auto textures = parameters.textures();
    const half3 pigment = textures.base_color().sample(atlas, uv).rgb;
    const float3 threads = float3(realitykit::unpack_normal(textures.normal().sample(fabric, uv * weave.x).rgb));
    auto surface = parameters.surface();
    half3 color = pigment * half3(parameters.material_constants().base_color_tint());
    if (weave.w > 0.5f) {
        const float y = (st.y - 0.010f) / 0.15f;
        const float x = abs(st.x - 0.125f) / 0.20f;
        // Only the dress takes the selected dye. Keep the socks and
        // shoes neutral. Antialias the seams at the broadcast distance.
        if (y < 0.55f) color = pigment;
        const float aa = max(0.0005f, fwidth(y));
        const float piping = min(abs(y - 0.735f), abs(y - 1.013f));
        const float edge = 1.0f - smoothstep(0.0015f, 0.0035f+aa, piping);
        const float facing = smoothstep(0.105f, 0.138f, x+0.016f*cos((y-1.15f)*10.0f));
        const float panel = smoothstep(1.025f,1.11f,y) * (1.0f-smoothstep(1.33f,1.435f,y));
        const half3 trim = mix(half3(0.025h,0.145h,0.165h), half3(0.83h,0.91h,0.90h),
                               1.0h-smoothstep(0.13h,0.52h,color.g));
        color = mix(color,trim,half(0.13f*facing*panel));
        color = mix(color,trim,half(edge*0.79f*min(1.0f,0.0035f/aa)));
    }
    surface.set_base_color(color);
    surface.set_normal(normalize(mix(float3(0, 0, 1), threads, weave.y)));
    surface.set_roughness(half(weave.z + 0.16f * length(threads.xy)));
    surface.set_specular(0.22h);
    surface.set_metallic(0.0h);
}

// The tour skort's V coordinates run from 0 at the waist to .297 at the
// folded edge. Keep the piping attached to the same course as it swings.
[[visible]]
void tourSkort(realitykit::surface_parameters parameters) {
    constexpr sampler knit(coord::normalized, address::repeat, filter::linear, mip_filter::linear);
    const float2 st = parameters.geometry().uv0();
    const float2 uv(st.x, 1.0f - st.y);
    const auto textures = parameters.textures();
    const half3 tint = half3(parameters.material_constants().base_color_tint());
    const half3 fabric = textures.base_color().sample(knit, uv).rgb * tint;
    const float course = min(st.y, 1.0f - st.y);
    const float edge = min(abs(course - 0.277f), abs(course - 0.289f));
    const float pixel = max(fwidth(course), 0.0004f);
    const half piping = half(1.0f - smoothstep(0.0008f, 0.0016f + pixel, edge))
                        * half(min(1.0f, 0.003f / pixel));
    const half3 trim = mix(half3(0.74h,0.84h,0.91h), half3(0.13h,0.21h,0.30h),
                           smoothstep(0.4h,0.85h,tint.g));
    const half dart = half(smoothstep(0.095f,0.29f,course) * cos(uv.x*75.3982f));
    auto surface = parameters.surface();
    surface.set_base_color(mix(fabric*(1.0h+0.088h*dart),trim,0.74h*piping));
    surface.set_normal(float3(realitykit::unpack_normal(textures.normal().sample(knit,uv).rgb)));
    surface.set_specular(0.24h+0.10h*piping);
    surface.set_roughness(0.75h-0.18h*piping);
    surface.set_metallic(0.0h);
}
