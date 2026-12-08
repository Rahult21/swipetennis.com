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
static inline void shadeRaul(realitykit::surface_parameters parameters, bool night, bool portrait = false) {
    constexpr sampler linearAtlas(coord::normalized, address::clamp_to_edge,
                                   filter::linear, mip_filter::linear);
    const half3 complexion = half3(parameters.material_constants().base_color_tint());
    const float2 size(1536, 3584);
    const float2 st = parameters.geometry().uv0();
    float2 pixel = float2(st.x, 1.0f - st.y) * size;
    // The hair uses its own strip of the shared atlas.
    if (st.y >= 0.44f && st.y <= 0.70f) {
        // Restrain the painted crosswise streaks, keeping the fibre detail
        // and allowing the broad, swept normals to carry the highlight.
        const auto atlas = parameters.textures().base_color();
        const half3 pigment = atlas.sample(linearAtlas, pixel / size).rgb;
        const half3 broad = atlas.sample(linearAtlas, pixel / size, bias(2.0f)).rgb;
        const half3 brown = half3(0.019h, 0.010h, 0.007h);
        auto hair = parameters.surface();
        hair.set_base_color(mix(mix(pigment, broad, 0.30h), brown, 0.48h) * complexion);
        hair.set_roughness(0.73h);
        hair.set_specular(0.12h);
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
    const float blink = saturate(expression.x / 0.94f);
    const float brow = 1.0f - smoothstep(0.0f,1.0f,length((eye + float2(0,42))/float2(82,27)));
    // Select the expression by face side, keeping each brow continuous
    // across the pupil. Relax the inner ends of the angled brows.
    const float smile = pixel.x < 768 ? expression.y : expression.z;
    const float inner = (pixel.x < 768 ? eye.x : -eye.x);
    // Open the photographed lids about their own iris centre. Pin the
    // corners and brow, returning to the original UVs before lid contact.
    const float open = 1.0f - smoothstep(0.0f,0.62f,blink);
    const float span = (1.0f - smoothstep(26.0f,62.0f,abs(eye.x)))
                     * (1.0f - smoothstep(17.0f,39.0f,abs(eye.y)));
    // At full-body scale the dark brow and top lid occupy the same
    // filtered texel. Separate them as the photograph gets smaller.
    const float distant = portrait ? smoothstep(2.0f,9.0f,fwidth(eye.y)) : 0.0f;
    const float aperture = 0.18f - 0.06f*smile + (portrait ? 0.045f + 0.145f*distant : 0.0f);
    const float2 sampleEye = eye - float2(0.0f,eye.y * span * open * aperture);
    const float pupil = 1.0f - smoothstep(17.0f,32.0f,length(eye));
    pixel.x -= pupil * expression.w;
    pixel.x -= (eye.x - expression.w) * pupil * open * 0.085f;
    pixel.y += sampleEye.y - eye.y;
    pixel.y += brow * (smile * 4.0f + 5.0f * smoothstep(-36.0f,38.0f,inner));
    pixel.y += brow * distant * (6.0f + 1.5f*smile);
    float2 mouth = pixel - float2(768,514);
    float corner = 1.0f - smoothstep(0.0f,1.0f,length((abs(mouth)-float2(100,0))/float2(103,67)));
    pixel.y += corner * (13.0f * (mouth.x < 0 ? expression.y : expression.z) - 5.0f);
    auto surface = parameters.surface();
    const float2 blush = (abs(pixel - float2(768,396)) - float2(127,0)) / float2(85,65);
    const half warmth = half(1.0f - smoothstep(0.0f,1.0f,length(blush)));
    half3 pigment = parameters.textures().base_color().sample(linearAtlas, pixel / size).rgb;
    if (portrait && abs(eye.x) < 75.0f && abs(eye.y) < 38.0f) {
        // Keep the original iris, lash line and catchlight legible before
        // the animated eyelid covers the photographed eye.
        const half3 detail = parameters.textures().base_color().sample(
            linearAtlas, pixel / size, bias(-0.85f)).rgb;
        pigment = mix(pigment, detail, half(span * open * distant));
    }
    // Cover the painted iris from both sides, with most of the travel
    // in the upper lid. Sample the skin below the lashes, leaving the
    // brow and the open eye in their original atlas positions.
    if (blink > 0.0f && abs(eye.x) < 79.0f && abs(eye.y) < 38.0f) {
        const float x2 = eye.x * eye.x;
        const float seam = 12.0f + 0.054f*inner - 0.00095f*x2;
        const float upper = mix(-20.0f + 0.0066f*x2 + 0.055f*inner, seam, blink);
        const float lower = mix(22.0f - 0.0026f*x2 + 0.055f*inner, seam, blink);
        const float edge = 1.0f - smoothstep(54.0f,78.0f,abs(eye.x));
        const float socket = edge * smoothstep(-27.0f,-15.0f,eye.y)
                                  * (1.0f-smoothstep(20.0f,36.0f,eye.y));
        const float exposed = smoothstep(upper-1.5f,upper+1.5f,eye.y)
                            * (1.0f-smoothstep(lower-1.5f,lower+1.5f,eye.y));
        const float2 skinUV = (float2(st.x,1.0f-st.y)*size
                            + float2(0,40.0f-0.68f*eye.y)) / size;
        const half3 skin = parameters.textures().base_color().sample(linearAtlas,skinUV,level(1.5f)).rgb;
        const half shade = half(0.68f + 0.25f*smoothstep(-18.0f,9.0f,eye.y));
        const half cover = half(socket * smoothstep(0.0f,0.27f,blink)
                              * (1.0f-exposed*(1.0f-smoothstep(0.85f,1.0f,blink))));
        pigment = mix(pigment,skin*shade,cover);
        const float lash = 1.0f-smoothstep(0.55f,2.65f,abs(eye.y-upper));
        pigment *= 1.0h - half(0.74f*lash*edge*smoothstep(0.0f,0.34f,blink));
    }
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
    // The downward-facing cheek continues around to the temple. Follow
    // its slope across the atlas, fading into the jaw and nasal sidewall.
    half cheekFill = 0.0h;
    half sideFill = 0.0h;
    if (eye.y > 40.0f && pixel.y < 660.0f) {
        const float side = abs(pixel.x - 768.0f);
        const float outer = smoothstep(110.0f,280.0f,side);
        const float cheek = smoothstep(18.0f,85.0f,side)
                          * (1.0f - smoothstep(310.0f,440.0f,side));
        const float band = smoothstep(370.0f,426.0f,pixel.y)
                         * (1.0f - smoothstep(436.0f,486.0f+40.0f*outer,pixel.y));
        const float jaw = smoothstep(88.0f,170.0f,side)
                        * smoothstep(364.0f,420.0f,pixel.y)
                        * (1.0f - smoothstep(485.0f,660.0f,pixel.y));
        cheekFill = half(cheek * (0.86f*band + 0.14f*jaw));
        // At the outer cheek the surface also turns away sideways. Spread
        // the fill further down that slope to avoid a bright horizontal rim.
        const float slope = smoothstep(132.0f,220.0f,side)
                          * (1.0f - smoothstep(278.0f,407.0f,side));
        sideFill = half(slope * smoothstep(379.0f,430.0f,pixel.y)
                              * (1.0f - smoothstep(455.0f,550.0f,pixel.y)));
        // His right cheek turns away sooner than the opposite side. Carry
        // its fill inward under the cheekbone and taper toward the jaw.
        const float right = 768.0f - pixel.x;
        const float hollow = smoothstep(68.0f,180.0f,right)
                           * (1.0f - smoothstep(194.0f,303.0f,right));
        const float depth = smoothstep(382.0f,429.0f,pixel.y)
                          * (1.0f - smoothstep(453.0f,528.0f+54.0f*outer,pixel.y));
        sideFill += 1.22h * half(hollow * depth);
        // Reduce the broad red cast without blurring pores or stubble.
        const half3 broad = parameters.textures().base_color().sample(linearAtlas,pixel/size,level(4.0f)).rgb;
        pigment += cheekFill * clamp(half3(0.57h,0.28h,0.145h)-broad,-0.08h,0.08h) * 0.32h;
        pigment *= 1.0h + 0.27h * cheekFill;
    }
    // Let shade fall from the jaw onto the upper throat and gather
    // softly along the collar, without painting a line across the chin.
    half light = 1.0h;
    if (pixel.x < 1040 && pixel.y >= 800 && pixel.y <= 1022) {
        light = 0.77h + 0.23h*half(smoothstep(854.0f,900.0f,pixel.y))
              - 0.115h*half(smoothstep(898.0f,930.0f,pixel.y));
    }
    half moisture = 0.0h;
    half cornea = 0.0h;
    half3 eyeLight = 0.0h;
    if (pixel.y < 1022.0f) {
        const half lips = portraitZone(pixel, float2(768, 514), float2(112, 30));
        const half luminance = dot(pigment, half3(0.2126h, 0.7152h, 0.0722h));
        pigment = mix(pigment, half3(luminance), 0.16h * (1.0h - lips));
        const half forehead = portraitZone(pixel, float2(768, 232), float2(124, 74));
        const half nose = portraitZone(pixel, float2(768, 375), float2(40, 92));
        const half lowerLip = portraitZone(pixel, float2(768,527), float2(90,14));
        moisture = max(max(forehead, nose), 0.84h * lowerLip);
        // Tighten the reflection only within the opening between the
        // lids. The painted eye already includes a small catchlight.
        const float2 opening = float2(eye.x, sampleEye.y - 3.0f - 0.0014f*eye.x*eye.x);
        cornea = half(1.0f - smoothstep(0.63f,1.0f,length(opening/float2(57,17))))
               * half(1.0f - smoothstep(0.0f,0.78f,expression.x));
        pigment += cornea * half3(0.009h,0.007h,0.005h);
        if (portrait) {
            // A soft window reflection follows the photographed iris.
            // Limit the light to the open lids so a blink stays opaque.
            const float2 iris = float2(eye.x-expression.w, sampleEye.y);
            const float white = smoothstep(18.0f,29.0f,length(iris));
            const float shine = 1.0f-smoothstep(1.2f,5.0f+2.6f*distant,
                                                length(iris-float2(0,-5)));
            const float rim = 1.0f-smoothstep(0.64f,1.0f,length(opening/float2(53,16)));
            const half exposed = half(rim*open);
            pigment += exposed * half(white) * half3(0.14h,0.16h,0.17h);
            eyeLight = exposed * (half(0.034f+0.09f*distant)*half(white)
                                  + half(shine*(0.16f+0.31f*distant))) * half3(0.96h,0.99h,1.0h);
            pigment += half(brow*distant)*half3(0.048h,0.028h,0.016h);
        }
        // Retain the source hair strokes without a near-black brow band.
        pigment += half(brow) * half3(0.020h,0.012h,0.008h);
    }
    const half3 skinTone = light * pigment * complexion
                         * (1.0h + warmth * (1.0h-0.8h*cheekFill) * half3(0.045h,-0.045h,-0.021h));
    surface.set_base_color(skinTone);
    // A bounded diffuse fill keeps the recessed side from going dark
    // again when the head turns. It follows the selected complexion.
    half fill = 0.104h * cheekFill + 0.145h * sideFill;
    // At Midnight Pier the downward slope under each cheekbone loses
    // the overhead key during a low return. Ease off as the head rises.
    if (night && eye.y > 40.0f && pixel.y < 482.0f) {
        const float side = abs(pixel.x - 768.0f);
        const float cheek = smoothstep(12.0f,74.0f,side)
                          * (1.0f - smoothstep(151.0f,260.0f,side));
        const float slope = smoothstep(389.0f,424.0f,pixel.y)
                          * (1.0f - smoothstep(436.0f,482.0f,pixel.y));
        const float down = -parameters.geometry().normal().y;
        fill += 0.148h * half(cheek * slope * smoothstep(0.15f,0.66f,down));
    }
    surface.set_emissive_color(fill * skinTone + eyeLight);
    surface.set_specular(0.18h + 0.12h * moisture + 0.15h * cornea - 0.045h * cheekFill);
    surface.set_roughness(0.68h - 0.18h * moisture - 0.39h * cornea);
    surface.set_metallic(0.0h);
}

[[visible]]
void raulPortrait(realitykit::surface_parameters parameters) {
    shadeRaul(parameters, false);
}

[[visible]]
void raulLobbyPortrait(realitykit::surface_parameters parameters) {
    shadeRaul(parameters, false, true);
}

[[visible]]
void raulNightPortrait(realitykit::surface_parameters parameters) {
    shadeRaul(parameters, true);
}

// Sara's atlas stores the face in the upper left quadrant. Tint only
// the cheekbones, nose and ears so her neck and hands retain their tone.
static inline void shadeSaraComplexion(realitykit::surface_parameters parameters, bool nightCourt) {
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
    const half chin = portraitZone(face,float2(0.0f,0.601f),float2(0.073f,0.043f));
    const half moisture = max(max(forehead,bridge),0.46h*chin);
    const half faceMask = portraitZone(st,float2(0.25f,0.805f),float2(0.206f,0.198f));
    const half3 smoothColor = pigment.sample(atlas,uv,level(2.0f)).rgb;
    color += faceMask*(0.30h*(color-smoothColor)+color*half3(0.017h,0.041h,0.059h));
    // The atlas has a painted crease below each lid and a second shadow
    // above each lip corner. Lift only their low-frequency deficit against
    // nearby cheek skin, leaving the lash and mouth edges outside the fade.
    const half underEye = portraitZone(face,float2(0.081f,0.808f),float2(0.068f,0.027f))
                        * half(1.0f-smoothstep(0.815f,0.825f,face.y));
    const half smile = portraitZone(face,float2(0.064f,0.669f),float2(0.033f,0.025f))
                     * half(smoothstep(0.658f,0.666f,face.y));
    if (underEye + smile > 0.0h) {
        const float2 neighbor = uv + float2(0.0f,face.y > 0.74f ? 0.022f : -0.022f);
        const half3 cheek = pigment.sample(atlas,neighbor,level(3.5f)).rgb;
        const half3 lift = clamp(cheek-smoothColor,0.0h,0.16h);
        color += (0.70h*underEye + 0.86h*smile)*lift;
        // The corners also turn down from the light as the smile lifts.
        color *= 1.0h + 0.12h*smile;
    }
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
    // UV1 is zero without the optional bind-space masks. The signed
    // first channel distinguishes arm from leg, the second marks joints.
    const float2 regions = parameters.uniforms().custom_parameter().w > 0.5f
                         ? parameters.geometry().uv1() : float2(0.0f);
    const half arm = half(saturate(regions.x));
    const half leg = half(saturate(-regions.x));
    const half joint = half(saturate(regions.y)) * max(arm,leg);
    const half3 flush = warmth*half3(0.042h,-0.038h,-0.022h)
                      + joint*half3(0.043h,-0.038h,-0.034h);
    const half3 shade = arm*half3(0.016h,-0.006h,-0.017h)
                      + leg*half3(-0.012h,0.004h,0.014h);
    const half3 skinTone = color * complexion * (1.0h + flush + shade);
    surface.set_base_color(skinTone);
    if (nightCourt) {
        // Midnight Pier's overhead lights leave the underside of the
        // cheek in shade. Carry a little reflected skin tone down that
        // slope, fading before the hairline, jaw and atlas seam.
        const half slope = portraitZone(face,float2(0.125f,0.711f),float2(0.102f,0.102f));
        const half lateral = half(smoothstep(0.028f,0.068f,face.x)
                                * (1.0f-smoothstep(0.174f,0.201f,face.x)));
        const half fill = 0.074h*slope*lateral + 0.032h*underEye + 0.054h*smile;
        surface.set_emissive_color(skinTone*min(fill,0.085h)*(1.0h-half(seam)));
    }
    surface.set_roughness(0.67h - 0.20h*moisture - 0.055h*warmth
                          - 0.085h*arm - 0.045h*leg + 0.086h*joint);
    surface.set_specular(0.19h + 0.105h*moisture + 0.034h*arm + 0.019h*leg);
    surface.set_metallic(0.0h);
}

[[visible]]
void saraComplexion(realitykit::surface_parameters parameters) {
    shadeSaraComplexion(parameters,false);
}

[[visible]]
void saraNightComplexion(realitykit::surface_parameters parameters) {
    shadeSaraComplexion(parameters,true);
}

// Compress the baked contrast between adjacent locks. Keep the finer
// fibres from the atlas and let the room lighting describe the crown.
[[visible]]
void saraHair(realitykit::surface_parameters parameters) {
    constexpr sampler atlas(coord::normalized, address::clamp_to_edge,
                            filter::linear, mip_filter::linear);
    const float2 st = parameters.geometry().uv0();
    const float2 uv(st.x, 1.0f - st.y);
    const auto hair = parameters.textures().base_color();
    const half3 fibre = hair.sample(atlas,uv).rgb;
    const half3 lock = hair.sample(atlas,uv,bias(2.0f)).rgb;
    const half3 brown = half3(0.023h,0.015h,0.013h);
    auto surface = parameters.surface();
    // U crosses the sweep and V follows it. Break up the broad sheen
    // with a few curved fibres, fading them before they become subpixel.
    const float across = st.x + 0.0008f*sin(st.y*14.0f + st.x*87.0f);
    const float phase = across*1690.0f;
    const float detail = 1.0f - smoothstep(0.8f,2.9f,fwidth(phase));
    const half strands = half(detail*powr(0.5f+0.5f*sin(phase),5.0f));
    const half3 body = mix(mix(fibre,lock,0.50h),brown,0.33h);
    surface.set_base_color(body*(1.0h+0.085h*strands));
    surface.set_roughness(0.68h-0.035h*strands);
    surface.set_specular(0.165h);
    surface.set_metallic(0.0h);
}

// The imported pupil vertices centre on (0.14728, 0.37157), while
// the photographed iris centres on (0.125, 0.375). Align the atlas
// to the rig so a neutral gaze points ahead on both eyes.
[[visible]]
void saraEye(realitykit::surface_parameters parameters) {
    constexpr sampler atlas(coord::normalized, address::clamp_to_edge,
                            filter::linear, mip_filter::linear);
    const float2 st = parameters.geometry().uv0();
    // Widen the iris around the calibrated pupil. Offset some of the
    // extra vertical stretch from the lids so the iris stays round.
    const float2 offset = (st - float2(0.14728f,0.37157f)) * float2(1.035f,1.235f);
    const float2 uv = float2(0.125f,0.625f) + float2(offset.x,-offset.y);
    const half3 pigment = parameters.textures().base_color().sample(atlas,uv).rgb;
    const half sclera = half(smoothstep(0.033f,0.040f,length(offset)));
    const half lid = half(smoothstep(0.004f,0.030f,offset.y));
    const float radius = length(offset - float2(-0.010f,0.010f));
    const half glint = half(1.0f - smoothstep(0.0006f,0.0036f,radius));
    auto surface = parameters.surface();
    surface.set_base_color(pigment * (1.0h - 0.14h*sclera - 0.26h*lid));
    surface.set_emissive_color(half3(0.32h,0.35h,0.38h)*glint);
    surface.set_roughness(0.245h);
    surface.set_specular(0.31h);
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
