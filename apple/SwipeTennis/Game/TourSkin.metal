#include <metal_stdlib>
#include <RealityKit/RealityKit.h>

using namespace metal;

static half portraitZone(float2 point, float2 center, float2 radii) {
    return half(1.0f - smoothstep(0.0f, 1.0f, length((point - center) / radii)));
}

// The earlier RealityKit mesh API exposes only the pigment UV. Stay inside
// the shared limb islands and fade before the adjacent hand and face tiles.
static float2 tourAtlasLimb(float2 st) {
    const float u = min(st.x,0.765f-st.x);
    if (st.y > .787f && st.y < .892f && u > .042f && u < .176f)
        return float2(1.f+(.110f-u)*3.95f, (st.y-.82f)*1.96f);
    if (st.y > .204f && st.y < .450f && u > .129f && u < .37f)
        return float2(-1.f+(st.y-.285f)*3.55f, (u-.21f)*1.7f);
    return float2(0);
}

// A sparse layer of curved, tapered strands. Jitter the roots and direction
// in material space. Integrate the width over a pixel as the camera recedes.
static float fineStrands(float2 mm, float pixel) {
    float2 cell = mm / float2(5.4f,13.f);
    // Stagger adjacent columns before picking the strand in each cell.
    cell.y += fract(floor(cell.x)*.618034f)*4.31f;
    float3 r = fract(floor(cell).xyx*float3(.1031f,.1030f,.0973f));
    r += dot(r,r.yzx+33.33f);
    r = fract((r.xxy+r.yzz)*r.zyx);
    const float2 local = fract(cell);
    const float t = (local.y-.04f-.24f*r.x)/(.53f+.18f*r.y);
    const float curve = (r.z-.5f)*.59f*(t-.5f)+(.58f*r.x-.13f)*t*(1.f-t);
    const float distance = abs(local.x-.22f-.52f*r.y-curve)*5.4f;
    const float width = (.14f+.11f*r.x)*(1.f-.7f*saturate(t));
    const float coverage = saturate((width-distance)/pixel+.5f)*min(1.f,2.f*width/pixel);
    return coverage*smoothstep(0.f,.10f,t)*(1.f-smoothstep(.62f,1.f,t))*(.25f+.75f*r.z);
}

struct LimbFinish {
    half3 color;
    half gloss;
    half joint;
};

static LimbFinish finishLimb(float2 local, half3 skin, float hair) {
    const float d = abs(local.x)-1.f;
    const bool arm = local.x > 0;
    const float mask = arm ? smoothstep(-.26f,-.135f,d)*(1.f-smoothstep(.207f,.268f,d))
                           : smoothstep(-.39f,-.235f,d)*(1.f-smoothstep(.315f,.425f,d));
    const float2 dx = dfdx(local)*1000.f, dy = dfdy(local)*1000.f;
    const float2 footprint = abs(dx)+abs(dy);
    const float pixel = max(.16f,max(footprint.x,footprint.y));
    if (mask <= 0.f) return { skin,0.h,0.h };
    // Preserve the base hue. Broaden reflected light on the forearm and
    // shin, with less sheen and a little warmth over flexing joints.
    const half deep = 1.h-smoothstep(.042h,.235h,skin.g);
    const half joint = half(1.f-smoothstep(.006f,arm ? .074f : .089f,abs(d)));
    const half distal = half(smoothstep(.022f,.132f,d));
    const half gleam = half(mask)*(.46h+.54h*distal)*(1.h-.79h*joint);
    half3 grade = arm ? half3(.048h,.016h,-.009h) : half3(.005h,.046h,.069h);
    grade += distal*half3(.025h,.047h,.045h);
    grade += joint*half3(.022h,-.101h,-.122h);
    grade += deep*(.052h+.08h*distal)*half3(.88h,1.h,1.08h);
    // Soft longitudinal variation along the shin. The change is tint
    // relative and ends at the kneecap and above the ankle.
    const float center = abs(local.y)-.21f-.095f*d;
    const half shin = arm ? 0.h : distal*half(1.f-smoothstep(.003f,.058f,abs(center)));
    grade += shin*(.076h+.096h*deep)*half3(.92h,1.h,1.04h);
    grade += joint*deep*half3(.029h,-.036h,-.048h);
    half3 tone = skin*(1.h+half(mask)*grade);
    if (hair > 0.f && pixel < 2.45f) {
        const float reach = arm ? smoothstep(-.155f,.06f,d)*(1.f-smoothstep(.19f,.246f,d))
                                : .47f+.53f*smoothstep(.015f,.105f,d);
        float2 mm = float2(local.y,d)*1000.f;
        // Suppress stretched marks where the limb turns edge-on.
        const float area = abs(dx.x*dy.y-dx.y*dy.x);
        const float facing = smoothstep(.08f,.34f,area/(pixel*pixel));
        mm.x += .105f*mm.y+3.5f*sin(mm.y*.052f+mm.x*.039f);
        mm.y += 3.1f*sin(mm.x*.097f+mm.y*.017f);
        const float strands = fineStrands(mm,pixel)+.73f*fineStrands(mm*float2(-.94f,1.13f)+float2(23,41),pixel);
        const half density = half(facing*mask*reach*hair*(1.f-smoothstep(.85f,2.45f,pixel))*min(1.f,strands));
        tone *= 1.h-density*half3(.68h,.74h,.76h);
    }
    return { tone,gleam*(1.h+.33h*deep),joint*half(mask) };
}

// Transfer the low-frequency cheek colour, including hue. Preserve a
// bounded amount of local detail, so freckles survive without carrying a
// baked ring through to a second layer of shading in the stadium.
static half3 cheekTone(half3 pigment, half3 broad, half3 cheek, half weight) {
    const half3 texture = clamp(pigment-broad,-.085h*cheek,.095h*cheek);
    return mix(pigment,cheek*.977h+texture*.78h,weight);
}

// Carry the player's own cheek hue around the turn toward the ear.
// Keep local luminance detail and let the material tint act once, below.
static half3 sideComplexion(half3 pigment, half3 sample, half weight) {
    const half3 luma(.2126h,.7152h,.0722h);
    const half value = dot(pigment,luma)/max(.001h,dot(sample,luma));
    // Lift the baked hollow before the light adds its own shadow.
    // A little skin-coloured bounce keeps the lower cheek from going
    // grey under a cool environment without flattening fine detail.
    const half3 tone = sample * half3(1.026h,.996h,.935h);
    return mix(pigment,tone*clamp(value,.89h,1.12h),weight);
}

// Trade part of the direct diffuse response for light reflected from
// nearby skin. Using the tinted material for both terms retains the
// player's undertone. The remaining direct response still models depth.
static void faceDiffuse(realitykit::surface_parameters parameters, half3 base,
                        half3 reflected, half share, half diffuseLevel) {
    auto surface = parameters.surface();
    surface.set_base_color(base*(1.h-share));
    surface.set_emissive_color(reflected+base*(share*diffuseLevel));
}

// The shared chart runs from forehead to chin along U. Leave the lids,
// nostril openings and animated lip seam outside the skin correction.
static float tourSkinWeight(float u, float across) {
    const float face = smoothstep(.804f,.818f,u)*(1.f-smoothstep(.929f,.963f,u))
                     * (1.f-smoothstep(.068f,.103f,across));
    const float eye = length(float2((u-.838f)/.009f,(across-.034f)/.022f));
    const float lip = length(float2((u-.909f)/.0145f,across/.0185f));
    const float nostril = length(float2((u-.8785f)/.0036f,(across-.0081f)/.0034f));
    const float exposed = smoothstep(.76f,1.46f,eye)*smoothstep(.94f,1.26f,lip)
                        * smoothstep(.68f,1.68f,nostril);
    return face*exposed;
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
    const uint flags = uint(motion.y);
    const bool mara = (flags & 2u) != 0;
    const bool balanceFace = (flags & 4u) != 0;
    const bool night = (flags & 8u) != 0;
    const bool stockFace = (flags & 16u) != 0;
    const half flush = (0.24h + 0.76h * half(motion.x)) * zones.r;
    half3 pigment = textures.base_color().sample(textureSampler, uv).rgb;
    // Mara's inner mouth occupies a separate island from both lip rings.
    // Shade the cavity at depth without colouring the moving outer edge.
    if (mara && st.y < .144f && abs(st.x-.841f) < .073f) {
        const float inside = smoothstep(.012f,.028f,st.y)
                           * (1.f-smoothstep(.126f,.144f,st.y))
                           * (1.f-smoothstep(.047f,.073f,abs(st.x-.841f)));
        pigment *= mix(half3(1.h),half3(.16h,.105h,.12h),half(inside));
    }
    // Saved photo atlases predate the baked transition. Soften only the
    // pigment border, retaining the player's lip colour and moving seam.
    if (motion.z == 0.5f) {
        const float side = (st.y - 0.48316f) / 0.0204f;
        const float seam = 0.90306f + 0.0047f*min(1.0f,side*side);
        const float height = (st.x-seam)/(st.x < seam ? 0.0094f : 0.022f);
        const float r = length(float2(side,height));
        if (r > 0.48f && r < 1.55f) {
            const float2 offset = float2(height,-side)*(0.0032f/r);
            const half3 adjacent = (textures.base_color().sample(textureSampler,uv+offset).rgb
                                  + textures.base_color().sample(textureSampler,uv-offset).rgb)*0.5h;
            const float border = smoothstep(0.48f,0.82f,r)*(1.0f-smoothstep(1.08f,1.55f,r));
            pigment = mix(pigment,adjacent,half(0.72f*border));
        }
    }
    // The common tour atlas runs from brow to chin along U. Work in
    // reflected V around the nose, on the same side as the sampled cheek.
    const bool roster = abs(motion.z) >= 1.f;
    const half maturity = roster ? half(abs(motion.z)-1.f) : .5h;
    half lowerLid = 0.h;
    const float across = abs(uv.y-.51684f);
    const float lateral = (across-.031f)/.021f;
    const float depth = uv.x-.841f+.003f*min(1.f,lateral*lateral);
    if (roster && depth > .001f && depth < .026f && abs(lateral) < 1.08f) {
        lowerLid = half((1.f-smoothstep(.50f,1.08f,abs(lateral)))
                        *smoothstep(.001f,.0055f,depth)*(1.f-smoothstep(.012f,.026f,depth)));
        const float side = uv.y < .51684f ? -1.f : 1.f;
        const float v = .51684f + side*max(.020f,across);
        const auto map = textures.base_color();
        const half3 broad = map.sample(textureSampler,uv,level(3.f)).rgb;
        const half3 cheek = .5h*(map.sample(textureSampler,float2(.865f,v),level(3.5f)).rgb
                                +map.sample(textureSampler,float2(.868f,v+side*.006f),level(3.5f)).rgb);
        pigment = cheekTone(pigment,broad,cheek,lowerLid*(motion.z < 0.f ? .94h : .74h));
    }
    // Separate baked shadows from the fine texture before relighting.
    // Midtones come from this atlas, sampled between the socket and
    // cheek hollow. Mirrored UVs keep the two halves consistent.
    half fresh = 0.h;
    half even = 0.h;
    half sideCheek = 0.h;
    if (stockFace && uv.x > .804f && uv.x < .963f && across < .122f) {
        const half coverage = balanceFace ? half(tourSkinWeight(uv.x,across)) : 0.h;
        const auto map = textures.base_color();
        const half3 cheeks = .5h*(map.sample(textureSampler,float2(.863f,.47884f),level(4.f)).rgb
                                + map.sample(textureSampler,float2(.863f,.55484f),level(4.f)).rgb);
        const half3 broad = map.sample(textureSampler,uv,level(3.2f)).rgb;
        const half lower = half(smoothstep(.823f,.854f,uv.x));
        even = coverage*(.30h+.70h*lower);
        fresh = mara ? coverage : 0.h;
        pigment = cheekTone(pigment,broad,cheeks,coverage*(mara ? .86h : .42h+.33h*lower));
        pigment *= 1.h+fresh*half3(.075h,.034h,.032h);
        sideCheek = half(smoothstep(.843f,.862f,uv.x)*(1.f-smoothstep(.917f,.952f,uv.x))
                       * smoothstep(.019f,.039f,across)*(1.f-smoothstep(.088f,.122f,across)));
        pigment = sideComplexion(pigment,cheeks,.96h*sideCheek);
    }
    const half3 skin = pigment * half3(parameters.material_constants().base_color_tint());
    // Multiply the underlying pigment so the flush follows the selected complexion.
    const float2 region = motion.w > 0.f ? parameters.geometry().uv1()
                        : motion.w < 0.f ? tourAtlasLimb(st) : float2(0);
    const LimbFinish limb = finishLimb(region,skin,max(0.f,abs(motion.w)-1.f));
    const half deep = 1.h-smoothstep(.042h,.235h,skin.g);
    const half cheek = zones.r*(.58h+.42h*deep);
    const half3 base = limb.color * (1.h + flush * half3(.17h,-.15h,-.12h)
                                   + cheek * half3(.066h,.012h,-.011h));
    const half3 reflected = skin*(.083h*fresh+deep*cheek*half3(.074h,.060h,.049h)
                                + lowerLid*(.046h+.038h*deep));
    faceDiffuse(parameters,base,reflected,max(.34h*even,.66h*sideCheek),night ? .51h : .78h);
    const half visorShade = half(flags & 1u) * zones.g;
    surface.set_ambient_occlusion(1.0h - 0.26h * visorShade);
    // The cheek and forehead masks follow each athlete’s own skin atlas.
    const half face = max(zones.r, zones.g);
    // Keep a broad, low highlight on the cheek instead of a flat matte
    // patch. The map moves with the skin and never includes the sclera.
    const half cheekSheen = mara ? zones.r*(1.h-.65h*lowerLid) : 0.h;
    const half sheen = zones.g*(.52h+.48h*deep);
    // Sweat collects first on the brow and upper cheeks. A broader,
    // weaker highlight follows the forearms as the rally continues.
    const half damp = smoothstep(.14h,.94h,half(motion.x)) *
                      max(.44h*limb.gloss,max(.72h*zones.r,zones.g));
    const half specular = .126h*damp+.20h*(1.h-.28h*zones.b)-.075h*face+.043h*cheekSheen+.085h*sheen+.068h*limb.gloss;
    surface.set_specular(specular*(1.h-.85h*sideCheek));
    const half ageTexture = maturity-.5h;
    surface.set_roughness(.66h-.17h*damp+.095h*face-.055h*cheekSheen-.039h*fresh-.124h*sheen-.11h*limb.gloss+.036h*limb.joint
                          +ageTexture*(.022h+.043h*face)+.028h*lowerLid);
    const float3 pores = float3(realitykit::unpack_normal(textures.normal().sample(textureSampler, uv).rgb));
    // Resolve the pore normal in portraits and fade it at replay distance.
    const float footprint = max(fwidth(uv.x),fwidth(uv.y))*1024.f;
    const float relief = (1.f-.68f*float(sideCheek))*(.29f+.26f*float(maturity))*(1.f-.44f*float(lowerLid))
                       *(1.f-smoothstep(.8f,3.8f,footprint));
    surface.set_normal(normalize(mix(float3(0,0,1),pores,relief)));
    surface.set_metallic(0.0h);
}

// Raúl uses a separate photographic atlas. Limb materials never receive
// the expression uniforms used by the head, even during a blink or smile.
// The two exposed quads share an atlas tile. Use the knee-relative
// height when available, with the imported rows for older devices.
// The centre follows the slight diagonal of the texture on both legs.
static half3 raulQuadTone(float2 pixel, float2 region, bool measured) {
    const float h = measured ? region.x+1.f : (3076.f-pixel.y)*.0021f;
    const float mask = smoothstep(.012f,.055f,h)*(1.f-smoothstep(.215f,.275f,h));
    const float side = measured && region.y < 0.f ? -1.f : 1.f;
    const float x = side*(pixel.x-372.f-31.f*min(h,.15f))*.0043f;
    const float inner = 1.f-smoothstep(.002f,.052f,abs(x+.035f));
    const float low = 1.f-smoothstep(.009f,.081f,abs(h-.062f));
    const float sweep = smoothstep(.031f,.12f,h);
    const float ridge = abs(x-.008f+.10f*(h-.09f));
    const float line = 1.f-smoothstep(.001f,.019f,abs(ridge-.028f));
    const float light = 1.f-smoothstep(.004f,.028f,ridge);
    const float contour = .085f*inner*low+sweep*(.076f*light-.116f*line);
    return 1.h+half(mask)*(half(contour)*half3(.85h,1.h,1.12h)+half3(.023h,.004h,-.009h));
}

[[visible]]
void raulLimbs(realitykit::surface_parameters parameters) {
    constexpr sampler atlas(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
    const float2 st = parameters.geometry().uv0();
    const float2 uv = float2(st.x,1.f-st.y);
    const float4 control = parameters.uniforms().custom_parameter();
    // The hands use the same honey base through the webbing and thumb.
    // The height channel follows the original knuckles as the fingers curl.
    if (control.x > 2.5f) {
        const float y = control.w > .5f && control.x < 3.5f ? parameters.geometry().uv1().y : .99f;
        const half knuckle = half(1.f-smoothstep(.002f,.020f,abs(y-.964f)));
        const half pad = half(1.f-smoothstep(.918f,.952f,y));
        const half wrist = half(smoothstep(.975f,1.033f,y));
        half3 tone = mix(half3(.61h,.277h,.155h),half3(.58h,.269h,.145h),wrist);
        tone *= 1.h + knuckle*half3(.021h,-.063h,-.046h) + pad*half3(.062h,.015h,.051h);
        auto hand = parameters.surface();
        hand.set_base_color(tone*half3(parameters.material_constants().base_color_tint()));
        hand.set_roughness(.69h-.046h*knuckle);
        hand.set_specular(.18h);
        hand.set_metallic(0.h);
        return;
    }
    const bool arm = control.x > 0.f;
    const auto map = parameters.textures().base_color();
    half3 source = map.sample(atlas,uv).rgb;
    const float row = uv.y*3584.f;
    if (!arm) {
        const half3 local = map.sample(atlas,uv,level(3.f)).rgb;
        const half detail = clamp((source.g-local.g)*.42h,-.026h,.026h);
        const half shade = half(.86f+.14f*smoothstep(2999.f,3035.f,row));
        source = (half3(.54h,.247h,.126h)+detail)*shade;
    }
    const float2 fallback = arm ? float2(1.f+(.281f-st.y)*5.3f,st.x*5.f)
                                : float2(-1.f-(row-3076.f)*.00183f,st.x*6.f);
    const float2 region = control.w > .5f ? parameters.geometry().uv1() : fallback;
    // The arm photograph contains a deep crease from a different pose.
    // Keep fine skin detail but let the moving surface cast its own shadow.
    if (arm) {
        const half elbow = half(1.f-smoothstep(.045f,.143f,abs(region.x-1.f)));
        const half3 local = map.sample(atlas,uv,level(2.5f)).rgb;
        const half3 detail = clamp(source-local,-.016h,.016h);
        // Across the close-up elbow keep only fine grain. The source
        // photograph's flexion line otherwise moves across the new hinge.
        const half coverage = control.x > 1.5f
            ? half(1.f-smoothstep(.080f,.169f,abs(region.x-1.f))) : .94h*elbow;
        source = mix(source,half3(.59h,.274h,.142h)+detail,coverage);
    }
    // Broad transitions only. Keep local muscle definition in the normals.
    if (control.x == 2.f || control.x == -3.f) {
        const float distance = abs(region.x)-1.f;
        const half joint = half(1.f-smoothstep(.015f,.114f,abs(distance)));
        const half distal = half(smoothstep(.018f,.163f,distance));
        const half cuff = half(smoothstep(arm ? .065f : .159f,arm ? .142f : .246f,-distance));
        source *= half3(.99h,1.01h,1.075h) + joint*half3(.03h,-.042h,-.027h)
                + distal*half3(.021h,.040h,.048h) - cuff*half3(.067h,.084h,.075h);
    }
    // The lobby (-3) models both quadriceps heads in the surface.
    // Retain the existing atlas treatment on Avatar Select (-2).
    if (control.x < -1.5f && control.x > -2.5f) {
        source *= raulQuadTone(float2(st.x*1536.f,row),region,control.w > .5f);
    }
    const half3 skin = source*half3(parameters.material_constants().base_color_tint());
    const LimbFinish limb = finishLimb(region,skin,control.y);
    auto surface = parameters.surface();
    surface.set_base_color(limb.color);
    const half damp = smoothstep(.14h,.94h,half(control.z))*limb.gloss;
    surface.set_roughness(.70h-.13h*limb.gloss+.03h*limb.joint-.083h*damp);
    surface.set_specular(.17h+.064h*limb.gloss+.054h*damp);
    surface.set_metallic(0.h);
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
        // Restrain the painted crosswise streaks, keeping the fibre detail
        // and allowing the broad, swept normals to carry the highlight.
        const auto atlas = parameters.textures().base_color();
        const half3 pigment = atlas.sample(linearAtlas, pixel / size).rgb;
        const half3 broad = atlas.sample(linearAtlas, pixel / size, bias(2.0f)).rgb;
        const half3 brown = half3(0.019h, 0.010h, 0.007h);
        auto hair = parameters.surface();
        hair.set_base_color(mix(mix(pigment, broad, 0.18h), brown, 0.36h) * complexion);
        hair.set_roughness(0.65h);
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
    float4 expression = parameters.uniforms().custom_parameter();
    const half load = smoothstep(.14h,.94h,half(2.f*fract(expression.w)));
    expression.w = floor(expression.w);
    const float2 eye = pixel - (pixel.x < 768 ? float2(663,320) : float2(880,323));
    // Decode RaulExpression.material. Even multiples of two carry the
    // gesture values, leaving [0,1] for each independent corner and blink.
    const bool homeSkin = expression.x >= 1024.f;
    expression.x -= homeSkin ? 1024.f : 0.f;
    const bool rooted = expression.x >= 512.0f;
    expression.x -= rooted ? 512.0f : 0.0f;
    const bool skinned = expression.x >= 256.0f;
    expression.x -= skinned ? 256.0f : 0.0f;
    const float3 gesture = floor(expression.xyz*0.5f);
    expression.xyz -= gesture*2.0f;
    const float focus = gesture.x/64.0f;
    const float rounding = gesture.y/64.0f;
    const float voice = gesture.z/64.0f;
    const float blink = saturate(expression.x / 0.94f);
    const float brow = 1.0f - smoothstep(0.0f,1.0f,length((eye + float2(0,42))/float2(82,27)));
    const float smile = mix(expression.y,expression.z,smoothstep(741.0f,795.0f,pixel.x));
    const float inner = (pixel.x < 768 ? eye.x : -eye.x);
    const float vertical = round(expression.w / 128.0f);
    const float2 glance = float2(expression.w - 128.0f*vertical, vertical) / 8.0f;
    const float distant = smoothstep(2.0f,9.0f,fwidth(eye.y));
    const float residual = skinned ? 0.32f : 1.0f;
    // The mesh carries the brow ridge. Keep a little rotation around
    // the inner end of the photographed arch as the brow contracts.
    const float arch = smoothstep(-36.0f,38.0f,inner);
    pixel.y += brow * (5.0f*arch + 2.0f*distant);
    pixel.y += brow * (residual*(3.8f*smile-0.36f*glance.y)-focus*(1.0f+3.0f*arch));
    // Thin the outer third about the photographed brow arch.
    const float tail = smoothstep(16.0f,70.0f,-inner)*brow;
    pixel.y += (eye.y+42.0f)*0.42f*tail;
    // Follow the cheek into each corner. The skinned head already moves
    // the landmarks in 3D, so only the fine crease travels on the atlas.
    const float lift = smile*(1.0f-0.56f*rounding);
    const float2 cheekDelta = (abs(pixel-float2(768,434))-float2(146,0))/float2(118,75);
    const float cheekMotion = 1.0f-smoothstep(0.08f,1.0f,length(cheekDelta));
    pixel.y += residual*cheekMotion*lift*8.0f;
    const float2 local = pixel-float2(768,514);
    const float corner = 1.0f-smoothstep(0.0f,1.0f,length((abs(local)-float2(100,0))/float2(103,67)));
    // The painted smile hooks up at its tips. Relax the tips more than
    // the lip pad so a quiet mouth stays level rather than turning down.
    const float tip = smoothstep(68.0f,122.0f,abs(local.x));
    const float rest = 1.85f+6.0f*tip;
    pixel.y += corner*(residual*(13.0f*lift-3.0f*voice)-rest+2.0f*lift);
    // Narrow the vowel horizontally without drawing the nose or beard in.
    const float pad = 1.0f-smoothstep(0.52f,1.0f,length(local/float2(175,55)));
    pixel.x += local.x*residual*pad*(0.18f*rounding-0.044f*lift);
    const float2 mouth = pixel-float2(768,514);
    const float fullness = 1.0f-smoothstep(0.35f,1.0f,length(mouth/float2(112,32)));
    pixel.y -= (mouth.y-1.5f)*fullness*(0.045f+0.065f*rounding);
    // Keep the aperture on the curved lip line, even in a one-sided smile.
    // Lower the jaw while the upper lip only rolls up slightly.
    const float sideLip = min(1.0f,abs(mouth.x)/109.0f);
    const float lipSpan = 1.0f-smoothstep(0.0f,0.88f-0.18f*rounding,sideLip);
    const float gap = voice*(skinned ? 11.0f : 18.0f)*lipSpan;
    const float seam = pixel.y-516.0f+3.0f*sideLip*sideLip-0.36f*gap;
    const float slide = smoothstep(-1.0f,1.0f,seam)-0.14f;
    pixel.y -= gap*slide*(1.0f-smoothstep(16.0f,63.0f,abs(seam)));
    auto surface = parameters.surface();
    const float2 blush = (abs(pixel - float2(768,396)) - float2(127,0)) / float2(85,65);
    const half warmth = half(1.0f - smoothstep(0.0f,1.0f,length(blush)));
    half3 pigment = parameters.textures().base_color().sample(linearAtlas, pixel / size).rgb;
    // Use Raul's own lip and adjoining skin samples. Fade the pigment
    // inside the outer border while retaining the crease and stubble.
    if (abs(mouth.x) < 150.0f && abs(mouth.y) < 40.0f) {
        const auto atlas = parameters.textures().base_color();
        const float side = mouth.x / 109.0f;
        const float across = pixel.y - 516.0f + 3.0f*side*side;
        const float r = length(float2(side, across/(across < 0.0f ? 13.0f : 19.0f)));
        const float skinY = across < 0.0f ? 492.0f : 542.0f;
        const half3 skin = atlas.sample(linearAtlas,float2(pixel.x,skinY)/size,level(2.0f)).rgb;
        const half3 lip = atlas.sample(linearAtlas,float2(768,523)/size,level(3.0f)).rgb;
        const half3 transition = mix(lip,skin,half(smoothstep(0.48f,1.12f,r)));
        const float blend = smoothstep(1.5f,4.0f,abs(across))*(1.0f-smoothstep(1.0f,1.34f,r));
        pigment = mix(pigment,transition,half(0.72f*blend));
        const float crease = smoothstep(86.0f,116.0f,abs(mouth.x))
                           * (1.0f-smoothstep(116.0f,148.0f,abs(mouth.x)))
                           * (1.0f-smoothstep(4.0f,14.0f,abs(across)));
        pigment = mix(pigment,skin,half(crease*(0.64f-0.38f*lift)));
    }
    if (gap > 0.0f) {
        const float opening = (1.0f-smoothstep(0.0f,2.0f,abs(seam)-0.54f*gap))*smoothstep(0.0f,2.5f,gap);
        const half reflected = half(smoothstep(0.0f,0.65f,seam/max(gap,0.01f)));
        const half3 inside = mix(half3(0.029h,0.009h,0.009h),half3(0.092h,0.025h,0.022h),reflected);
        pigment = mix(pigment,inside,half(opening));
    }
    half cornea = 0.0h;
    half3 eyeLight = 0.0h;
    if (abs(eye.x) < 74.0f && abs(eye.y) < 39.0f) {
        // Pin both corners to the photo. The upper lid follows a downward
        // glance, the lower rises with the cheek. They meet on one arc.
        const float x2 = eye.x*eye.x;
        const float edge = 1.0f-smoothstep(43.0f,66.0f,abs(eye.x));
        const float span = 1.0f-smoothstep(14.0f,55.0f,abs(eye.x));
        const float top = -15.0f+0.0068f*x2+0.069f*inner;
        const float bottom = 18.0f-0.0032f*x2+0.053f*inner;
        const float meet = 10.5f-0.0024f*x2+0.061f*inner;
        const float follow = 0.62f*glance.y+3.3f*focus-1.8f*distant;
        const float upper = mix(top+span*follow,meet,blink);
        const float lower = mix(bottom+span*(0.21f*glance.y-4.3f*smile-1.6f*focus),meet,blink);
        const float aperture = min(eye.y-upper,lower-eye.y);
        const float visible = smoothstep(-1.4f,1.4f,aperture)*smoothstep(0.0f,3.0f,lower-upper);
        const float socket = edge*smoothstep(top-10.0f,top-2.0f,eye.y)
                                  *(1.0f-smoothstep(bottom+1.0f,bottom+11.0f,eye.y));

        // Translate the original iris and pupil together. Fade travel
        // across the sclera and stop sampling before the baked lashes.
        const float2 iris = eye-glance;
        const float travel = 1.0f-smoothstep(21.0f,46.0f,abs(iris.x));
        float2 source = eye-travel*glance;
        const float sx = clamp(pixel.x < 768 ? source.x : -source.x,-55.0f,55.0f);
        source.y = clamp(source.y,-12.5f+0.0053f*sx*sx+0.069f*sx,
                                  15.0f-0.0024f*sx*sx+0.053f*sx);
        const float2 center = float2(st.x,1.0f-st.y)*size-eye;
        const auto atlas = parameters.textures().base_color();
        const half3 globe = atlas.sample(linearAtlas,(center+source)/size,bias(-0.68f)).rgb;
        const float2 skinUV = (center+float2(eye.x,41.0f+0.27f*eye.y))/size;
        const half3 skin = atlas.sample(linearAtlas,skinUV,level(1.5f)).rgb;
        const float fold = 1.0f-smoothstep(0.6f,3.6f,abs(eye.y-upper+7.0f));
        const float shade = 0.64f+0.27f*smoothstep(-18.0f,12.0f,eye.y)-0.09f*fold;
        const half shadow = half(0.67f+0.33f*smoothstep(0.0f,8.0f,eye.y-upper));
        pigment = mix(pigment,mix(skin*half(shade),globe*shadow,half(visible)),half(socket));
        const float lash = 1.0f-smoothstep(0.6f,3.3f+0.9f*distant,abs(eye.y-upper));
        const float fine = 1.0f-smoothstep(0.4f,2.5f,abs(eye.y-lower));
        pigment *= 1.0h-half(edge*(0.74f*lash+0.17f*fine*(1.0f-blink)));

        // Use the very same opening for the iris, sheen and catchlight.
        // No independent highlight can shine through a closed lid.
        cornea = half(socket*visible);
        const half white = half(smoothstep(19.0f,28.0f,length(iris)));
        const half shine = half(1.0f-smoothstep(1.0f,4.8f+2.6f*distant,length(iris-float2(0,-5))));
        pigment += cornea * (half3(0.006h,0.005h,0.004h)+white*half3(0.036h,0.043h,0.048h));
        eyeLight = cornea*(white*half(0.009f+0.025f*distant)+shine*half(0.074f+0.10f*distant))
                 * half3(0.96h,0.99h,1.0h);
    }
    // Restore broad skin tone from the adjacent cheek while retaining the
    // atlas's fine detail. Keep the lower lash line outside the correction.
    if (eye.y > 22.0f && eye.y < 124.0f && abs(eye.x) < 92.0f) {
        const half underEye = portraitZone(eye,float2(0,64),float2(92,62))
                            * half(smoothstep(22.0f,41.0f,eye.y));
        const auto color = parameters.textures().base_color();
        const half3 local = color.sample(linearAtlas,pixel/size,level(3.0f)).rgb;
        const float lateral = pixel.x < 768.f ? -1.f : 1.f;
        const float2 cheekUV = float2(pixel.x+12.f*lateral,pixel.y-eye.y+101.f)/size;
        const half3 cheek = color.sample(linearAtlas,cheekUV,level(3.5f)).rgb;
        pigment = cheekTone(pigment,local,cheek,.91h*underEye);
    }
    // Use the scan for fine detail. Reduce the fixed photographic
    // highlights before the scene lights the cheek, brow and nose again.
    const float side = abs(pixel.x-768.0f);
    const float2 cheekUV = (float2(side,pixel.y)-float2(167,427))/float2(219,116);
    const half cheekFill = half((1.0f-smoothstep(0.27f,1.0f,length(cheekUV)))
                         * smoothstep(41.0f,90.0f,side)*smoothstep(350.0f,390.0f,pixel.y));
    const half foreheadSkin = portraitZone(pixel,float2(768,200),float2(225,85));
    const half noseSkin = portraitZone(pixel,float2(768,410),float2(55,74));
    const half beard = half(smoothstep(490.0f,581.0f,pixel.y)*(1.0f-smoothstep(625.0f,712.0f,pixel.y))
                           * (1.0f-smoothstep(169.0f,284.0f,side)));
    const half curl = rooted ? portraitZone(pixel,float2(577,201),float2(118,54)) : 0.h;
    const half skin = max(max(cheekFill,foreheadSkin),max(max(beard,noseSkin),curl));
    half textureRelief = 0.0h;
    if (skin > 0.0h) {
        const auto atlas = parameters.textures().base_color();
        // The old flat portrait has a painted curl low on one temple.
        // Replace it with adjacent forehead colour under the moving hair.
        if (curl > 0.h) {
            const half3 temple = atlas.sample(linearAtlas,float2(pixel.x,242.f)/size,level(2.f)).rgb;
            pigment = mix(pigment,temple,smoothstep(0.h,0.46h,curl)*0.91h);
        }
        const half3 broad = atlas.sample(linearAtlas,pixel/size,level(3.6f)).rgb;
        const half3 tone = half3(0.605h,0.279h,0.151h);
        const half3 correction = clamp(tone-broad,-0.19h,0.115h);
        // Keep the small variations in pores and beard texture anchored
        // to the atlas. Suppress them as the face recedes on court.
        const half detail = clamp(pigment.g-broad.g,-0.05h,0.05h);
        textureRelief = detail*skin*half(1.0f-distant);
        pigment += correction * (0.47h*cheekFill+0.55h*foreheadSkin+0.37h*noseSkin+0.24h*beard);
        pigment += textureRelief*0.24h;
        pigment *= 1.0h + cheekFill*half3(0.026h,-0.043h,0.022h)
                         + beard*half3(-0.029h,0.007h,0.082h);
    }
    // Let shade fall from the jaw onto the upper throat and gather
    // softly along the collar, without painting a line across the chin.
    half light = 1.0h;
    if (pixel.x < 1024 && pixel.y >= 800 && pixel.y <= 1022) {
        // The neck starts under the ear at row 800. Let the jaw's
        // shadow build gradually below the overlap of the two shells.
        const float shade = smoothstep(821.f,859.f,pixel.y)
                          * (1.f-smoothstep(859.f,900.f,pixel.y));
        // The neck shares the jaw's undertone. Leave the ear tiles to
        // the right of the neck alone.
        light = 1.h - .16h*half(shade)
              - .115h*half(smoothstep(898.f,930.f,pixel.y));
    }
    if (homeSkin) {
        const half throat = half(smoothstep(800.f,879.f,pixel.y)*(1.f-smoothstep(970.f,1022.f,pixel.y)));
        pigment *= 1.h + cheekFill*half3(.041h,-.013h,.010h)
                       + foreheadSkin*half3(.019h,.022h,.014h)
                       + throat*half3(.029h,.006h,.021h);
    }
    half moisture = 0.0h;
    if (pixel.y < 1022.0f) {
        const half lips = portraitZone(pixel, float2(768, 514), float2(112, 30));
        const half luminance = dot(pigment, half3(0.2126h, 0.7152h, 0.0722h));
        pigment = mix(pigment, half3(luminance), 0.16h * (1.0h - lips));
        const half forehead = portraitZone(pixel, float2(768, 232), float2(124, 74));
        const half nose = portraitZone(pixel, float2(768, 375), float2(40, 92));
        const half lowerLip = portraitZone(pixel, float2(768,527), float2(90,14));
        moisture = max(max(forehead, nose), 0.84h * lowerLip);
        pigment += half(brow*distant)*half3(0.048h,0.028h,0.016h);
        // Retain the source hair strokes without a near-black brow band.
        const half darkHair = half(brow)*(1.0h-smoothstep(0.035h,0.16h,luminance));
        pigment = mix(pigment,half3(0.045h,0.022h,0.014h),0.36h*darkHair);
        pigment += half(brow) * half3(0.020h,0.012h,0.008h);
    }
    // The atlas unwraps the head once and mirrors the neck. Both sides
    // of the seam borrow the same midtone from below the jaw, before
    // applying the player's tint and the procedural hairline.
    // The fitted head and throat encode the same blend across the
    // intersection in UV1. Retain the atlas fallback for older meshes.
    const float2 jawRegion = parameters.geometry().uv1();
    const half mandible = half(smoothstep(0.f,.97f,-jawRegion.y-1.f));
    if ((pixel.y > 510.f && pixel.y < 915.f) || mandible > 0.h) {
        const bool head = pixel.y < 799.f;
        const float cheek = min(pixel.x, size.x-pixel.x);
        // The chin's underside and the throat straddle the last dark
        // row of the face photo. Continue the same tone all the way
        // around the junction, leaving the beard above it intact.
        const float jaw = smoothstep(510.f,581.f,pixel.y-128.f*smoothstep(350.f,717.f,cheek));
        const float neck = (1.f-smoothstep(857.f,915.f,pixel.y))
                         * (1.f-smoothstep(800.f,990.f,pixel.x));
        const half join = max(mandible,half(head ? jaw : neck));
        if (join > 0.h) {
            const auto atlas = parameters.textures().base_color();
            const half3 base = atlas.sample(linearAtlas,float2(365.f,875.f)/size,level(3.f)).rgb;
            pigment = mix(pigment,base*.96h,join);
            light = mix(light,1.h,join);
        }
    }
    // Beyond the cheekbone the photographed atlas repeats a dark
    // patch toward each ear. Take colour from the clean inner cheek.
    const float2 cheekPad = (float2(side,pixel.y)-float2(281,436))/float2(192,124);
    const half sideCheek = half(1.f-smoothstep(.36f,1.f,length(cheekPad)))
                         * half(smoothstep(338.f,391.f,pixel.y));
    if (sideCheek > 0.h) {
        const float2 innerCheek(pixel.x < 768.f ? 634.f : 902.f,420.f);
        const half3 tone = parameters.textures().base_color().sample(linearAtlas,innerCheek/size,level(4.f)).rgb;
        const auto atlas = parameters.textures().base_color();
        const half3 detail = atlas.sample(linearAtlas,pixel/size,level(0.f)).rgb
                           - atlas.sample(linearAtlas,pixel/size,level(2.5f)).rgb;
        pigment = sideComplexion(pigment,tone,.78h*sideCheek)
                + clamp(detail,-.08h*tone,.08h*tone)*(.54h*sideCheek);
    }
    // At the cap intersection fade into short irregular roots. Address
    // the original head UVs, independent of the animated brow and eyes.
    half roots = 0.0h;
    const float angle = (st.x-0.5f)*6.2831853f;
    const float footprint = fwidth(angle);
    // Include the lower nape rows. The per-column depth still excludes
    // skin below each hairline, including the original match cut.
    if (rooted && pixel.y < 648.0f) {
        const float2 rootUV = float2((st.x*256.f+0.5f)/257.f,0.5f);
        const float2 code = float2(parameters.textures().custom().sample(linearAtlas,rootUV,level(0.f)).rg);
        const float row = (0.22257143f-(1.f-st.y))*(108.f/0.222f);
        const float depth = row-(255.f*code.x+code.y);
        if (depth > -4.f) {
            // Keep broad density variation when a strand covers less than
            // a screen pixel. Match the lean of the short scalp ribbons.
            const float front = 1.f-smoothstep(0.76f,1.52f,abs(angle));
            const float lean = 0.018f*front+0.011f*sin(angle);
            const float along = angle-depth*(lean+0.006f*sin(24.f*angle));
            const float groups = sin(39.f*along)+0.55f*sin(71.f*along+0.72f);
            const float strokes = sin(207.f*along+1.9f*sin(43.f*along))
                                + 0.67f*sin(377.f*along+depth*0.1f);
            const float detail = 1.f-smoothstep(0.004f,0.019f,footprint);
            const float taper = smoothstep(0.65f,1.5f,abs(angle));
            const float line = depth+0.31f*groups+detail*0.54f*strokes;
            const float density = smoothstep(-1.47f-0.62f*taper,2.64f,line);
            roots = half(1.f-(1.f-density)*(1.f-0.45f*density));
        }
    }
    const half3 diffuse = light * pigment * complexion
                        * (1.0h + warmth * half3(0.021h,-0.026h,-0.011h));
    const half3 skinTone = mix(diffuse,half3(0.045h,0.022h,0.016h),roots*0.99h);
    // Use the displaced facial coordinates so the protection around his
    // mouth and eyes follows speech, smiles and blinks. Retain stubble.
    const half plane = half(smoothstep(306.f,368.f,pixel.y)*(1.f-smoothstep(570.f,693.f,pixel.y))
                          * (1.f-smoothstep(198.f,320.f,side)));
    const half bare = plane*(1.h-roots)*(1.h-cornea)
                    * half(smoothstep(.78f,1.36f,length(mouth/float2(116,40))))
                    * half(smoothstep(.70f,1.35f,length(eye/float2(81,39))));
    const half fill = (0.048h*cheekFill+0.026h*beard+0.023h*foreheadSkin)*(1.h-roots);
    const half3 reflected = fill*skinTone*half3(1.h,0.81h,0.69h)+eyeLight;
    const half lateral = sideCheek*(1.h-roots)*(1.h-cornea);
    const half scatter = max(bare*(.28h-.12h*beard),.44h*lateral);
    // The chin shades the front of the neck more than the nape.
    const half throatLight = half(jawRegion.x);
    faceDiffuse(parameters,skinTone,reflected*(1.h-mandible),
                mix(scatter,.955h,mandible),mix(.76h,throatLight,mandible));
    const half damp = load*max(moisture,.53h*warmth)*(1.h-cornea)*(1.h-roots);
    const half shine = moisture*(1.h-roots);
    const half gloss = 0.15h+0.092h*shine+0.11h*damp+0.18h*cornea-0.020h*cheekFill-.105h*lateral;
    surface.set_specular(mix(gloss,.008h,mandible));
    surface.set_roughness(0.69h-0.12h*shine-0.14h*damp-0.41h*cornea
                         +0.052h*beard-0.38h*textureRelief);
    surface.set_metallic(0.0h);
}

// The cap and raised layers share a root-to-crown coordinate. Anchor
// the hairline and move the tips together in the player's local space.
[[visible]]
void raulHairMovement(realitykit::geometry_parameters parameters) {
    auto geometry = parameters.geometry();
    const float weight = smoothstep(0.06f,0.56f,geometry.uv0().y);
    const float2 offset = parameters.uniforms().custom_parameter().xy;
    geometry.set_model_position_offset(float3(offset.x,0.f,offset.y)*weight);
}

[[visible]]
void raulHair(realitykit::surface_parameters parameters) {
    const float2 st = parameters.geometry().uv0();
    const float band = floor(st.x);
    const float edge = 1.f-smoothstep(0.028f,0.19f,st.y);
    const float a = (st.x-0.5f)*6.2831853f;
    const float footprint = fwidth(a);
    const float tip = smoothstep(0.72f,1.f,st.y);
    float variation;
    if (band < 1.f) {
        // In the same flow coordinates as the raised ridges. Broader
        // locks survive at distance after the individual fibres fade.
        const float locks = sin(21.f*a+0.58f*sin(7.f*a))+0.38f*sin(37.f*a+0.61f);
        const float sweep = a+0.008f*sin(12.f*a+6.f*st.y);
        const float fibres = sin(171.f*sweep+2.f*sin(47.f*sweep))+sin(311.f*sweep+sin(13.f*a));
        const float grain = fibres*(1.f-smoothstep(0.004f,0.019f,footprint));
        const float sheen = locks*(1.f-smoothstep(0.045f,0.18f,footprint));
        const float part = 1.f-smoothstep(0.02f,0.125f,abs(a+0.59f));
        variation = (1.f-tip)*(0.28f*sheen+0.17f*grain-0.32f*part);
    } else {
        const float tint = fract(st.x)-0.5f;
        const float grain = sin(37.f*a+4.1f*st.y)+0.56f*sin(79.f*a+1.73f*st.y);
        const float fibres = grain*(1.f-smoothstep(0.016f,0.075f,footprint));
        variation = tint*0.87f + (band < 2.f ? 0.045f+0.24f*fibres : 0.27f);
    }
    auto hair = parameters.surface();
    // A matte root and a softer chestnut reflection on the swept tips.
    const half roots = half(edge*edge*(band < 1.f ? 1.f : 0.24f));
    const half3 pigment = half3(0.035h,0.016h,0.012h)+roots*half3(0.039h,0.023h,0.013h);
    const half3 tone = pigment*half(1.f+variation)+half(tip)*half3(0.004h,0.002h,0.001h);
    // Fine hair scatters more light than a dense lock. Band four
    // carries a stable, per-strand tint and stays fixed at the root.
    const half3 strand = half3(0.053h,0.026h,0.015h)
                       + half(fract(st.x))*half3(0.091h,0.049h,0.030h);
    hair.set_base_color(band >= 4.f ? strand : tone);
    hair.set_roughness(half(0.49f+0.16f*edge-0.10f*variation));
    hair.set_specular(half(0.21f-0.074f*edge+0.15f*variation));
    hair.set_metallic(0.0h);
}

// Sara's atlas stores the face in the upper left quadrant. Tint only
// the cheekbones, nose and ears so her neck and hands retain their tone.
static inline float saraGrain(float2 p) {
    float2 cell = floor(p), f = fract(p);
    f = f*f*(3.0f-2.0f*f);
    const float4 x = dot(cell,float2(127.1,311.7)) + float4(0,127.1,311.7,438.8);
    const float4 h = fract(sin(x)*43758.5453f);
    return mix(mix(h.x,h.y,f.x),mix(h.z,h.w,f.x),f.y)-0.5f;
}

// Keep the fine, tapered edge aligned on both the forehead and the
// overlapping ribbons. Compress the sparse tips to a narrow transition,
// allowing a few longer temple hairs to sit below the main sweep.
static inline float saraRootDepth(float angle, float depth) {
    const float temple = smoothstep(0.65f,1.45f,abs(angle));
    const float edge = 0.16f*cos(5.0f*angle+0.7f)+0.054f*sin(17.0f*angle)
                     + 0.025f*sin(41.0f*angle+0.6f);
    const float fine = (depth+edge-0.06f)*mix(1.58f,1.22f,temple);
    return mix(fine,depth, smoothstep(0.58f,3.8f,depth));
}

// Flow along the same part as SaraHairline. Resolve small groups first
// and individual threads only when the current pixel can show them.
static inline half saraRootFibres(float angle, float depth) {
    const float flow = angle+(0.048f*depth+0.006f*depth*depth)*tanh(2.4f*(angle+0.14f))
                     + 0.010f*sin(4.0f*angle+0.8f*depth);
    const float wave = flow*124.0f + 0.65f*sin(34.0f*flow+depth);
    const float fine = flow*842.0f+1.3f*sin(wave);
    const float groups = sin(wave)*(1.0f-smoothstep(0.6f,2.8f,fwidth(wave)));
    const float filament = cos(fine)*(1.0f-smoothstep(0.55f,2.6f,fwidth(fine)));
    return half(1.0f+0.16f*groups+0.26f*filament);
}

static inline float2 saraRootMapUV(float angle, float depth) {
    return float2((angle+1.72f)/3.44f,(8.0f+512.0f*(4.58f-depth)/5.20f)/528.0f);
}

// Sample just beyond the painted mouth on Sara's face atlas. Both meshes
// use the same surrounding skin so the vermilion border has no separate band.
static inline half3 saraMouthSkin(texture2d<half> pigment, sampler atlas, float u, float height) {
    const float2 upperUV(u,1.0f-0.703f);
    half3 above = pigment.sample(atlas,upperUV,level(2.0f)).rgb;
    const half center = half(1.0f-smoothstep(0.012f,0.042f,abs(u-0.25f)));
    if (center > 0.0h) {
        // The source skin has a pair of narrow painted highlights here.
        // Average across them before extending this row to the lip border.
        const float2 span(0.013f,0.0f);
        const half3 neighbors = pigment.sample(atlas,upperUV-span,level(2.0f)).rgb
                              + pigment.sample(atlas,upperUV+span,level(2.0f)).rgb;
        above = mix(above,neighbors*0.5h,0.74h*center);
    }
    const half3 below = pigment.sample(atlas,float2(u,1.0f-0.604f),level(2.0f)).rgb;
    return mix(below,above,half(smoothstep(0.624f,0.687f,height)));
}

[[visible]]
void saraLips(realitykit::surface_parameters p) {
    constexpr sampler atlas(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
    const float2 uv = p.geometry().uv0();
    const half3 pigment = p.textures().base_color().sample(atlas,float2(uv.x,1-uv.y)).rgb;
    const float phase = uv.x*900+4*sin(uv.y*17)+2*saraGrain(uv*68);
    const half crease = half((1-smoothstep(0.3f,2.2f,fwidth(phase)))*powr(0.5f+0.5f*cos(phase),6.0f));
    auto surface = p.surface();
    const float span = min(1.0f,abs(uv.x-0.375f)/0.115f);
    const float peakDistance = (span-0.245f)/0.20f;
    const float peak = exp(-peakDistance*peakDistance);
    const float notch = 1.0f-smoothstep(0.0f,0.21f,span);
    const float top = 0.083f+0.010f*peak-0.005f*notch;
    const float depth = max(0.006f,(uv.y>0.118f ? top : 0.104f)*(1.0f-powr(span,1.58f)));
    const half edge = half(smoothstep(0.51f,0.99f,abs(uv.y-0.118f)/depth));
    const half3 skin = saraMouthSkin(p.textures().base_color(),atlas,0.25f+(uv.x-0.375f)*0.56f,
                                      0.658f+(uv.y-0.118f)*0.33f);
    const half3 rose = mix(skin*half3(0.99h,0.62h,0.73h),half3(0.32h,0.121h,0.102h),0.46h);
    // A broad, diffuse highlight describes the lower pad at lobby scale.
    const float lowerPad = (uv.y-0.077f)/0.033f;
    const half light = half((1.0f-span*span)*exp(-lowerPad*lowerPad));
    const half3 lip = mix(rose,pigment,0.16h)*(1-0.045h*crease)*(1.0h+0.105h*light);
    const half upper = half(smoothstep(0.120f,0.151f,uv.y));
    const half3 shaped = lip*(1.0h-upper*half(0.054f-0.038f*peak));
    // A little bounced light under the lower roll keeps the edge soft
    // through a turn. Fade it out at the opening and both mouth corners.
    const half bounce = half((1.f-smoothstep(.060f,.116f,uv.y))*(1.f-span*span));
    const half3 color = mix(shaped,skin,0.57h*edge)*half3(p.material_constants().base_color_tint());
    surface.set_base_color(color*(1.h-.17h*bounce));
    surface.set_emissive_color(color*(.18h*bounce));
    surface.set_opacity(0.91h*(1.0h-edge));
    surface.set_roughness(0.73h+0.08h*crease);
    surface.set_specular(0.12h);
}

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
    // The pinna tile already contains its complexion and conchal warmth.
    // Light the cartilage from its sculpted normals in both court rigs.
    if (st.x > 0.253f && st.x < 0.361f && st.y > 0.503f && st.y < 0.543f) {
        surface.set_base_color(color*complexion);
        surface.set_roughness(0.76h);
        surface.set_specular(0.13h);
        surface.set_metallic(0.0h);
        return;
    }
    const half forehead = portraitZone(st, float2(0.25f, 0.90f), float2(0.087f, 0.062f));
    const half bridge = portraitZone(st, float2(0.25f, 0.775f), float2(0.035f, 0.067f));
    const half chin = portraitZone(face,float2(0.0f,0.601f),float2(0.073f,0.043f));
    const half moisture = max(max(forehead,0.58h*bridge),0.46h*chin);
    const half faceMask = portraitZone(st,float2(0.25f,0.805f),float2(0.206f,0.198f));
    const half3 smoothColor = pigment.sample(atlas,uv,level(2.0f)).rgb;
    const half maturity = half(parameters.uniforms().custom_parameter().y);
    color += faceMask*((.12h+.15h*maturity)*(color-smoothColor)+color*half3(.017h,.041h,.059h));
    // The atlas has a painted crease below each lid and a second shadow
    // above each lip corner. Lift only their low-frequency deficit against
    // nearby cheek skin, leaving the lash and mouth edges outside the fade.
    const half underEye = portraitZone(face,float2(0.081f,0.808f),float2(0.068f,0.027f))
                        * half(1.0f-smoothstep(0.815f,0.825f,face.y));
    // Soften the baked-in nose highlight and upper cheek colour transitions
    // while retaining the animated lid rim, nostrils and lip boundary.
    const half midface = max(bridge,portraitZone(face,float2(.095f,.781f),float2(.086f,.054f)))
                       * half(smoothstep(.729f,.752f,face.y)*(1.f-smoothstep(.807f,.828f,face.y)));
    const half3 diffuseSkin = pigment.sample(atlas,uv,level(5.0f)).rgb;
    color = mix(color,mix(smoothColor,diffuseSkin,.78h),.80h*midface);
    const half smile = portraitZone(face,float2(0.064f,0.669f),float2(0.033f,0.025f))
                     * half(smoothstep(0.658f,0.666f,face.y));
    if (underEye + smile > 0.0h) {
        const float2 neighbor = uv + float2(0.0f,face.y > 0.74f ? 0.022f : -0.022f);
        const half3 cheek = pigment.sample(atlas,neighbor,level(3.5f)).rgb;
        const half3 lift = clamp(cheek-smoothColor,0.0h,0.16h);
        color = cheekTone(color,smoothColor,cheek,.69h*underEye);
        color += .86h*smile*lift;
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
    // The side UVs jump directly from the jaw to a compressed strip
    // behind the ear. Fade across several rows before that jump.
    const half nape = half(smoothstep(0.105f,0.153f,face.x)*smoothstep(0.552f,0.602f,face.y)
                           *(1.0f-smoothstep(0.700f,0.767f,face.y)));
    color = mix(color,neutral,max(max(mask*0.60h,half(seam)),nape));
    const float mouth = length((st-float2(0.25f,0.655f))/float2(0.087f,0.046f));
    if (mouth < 1.45f) {
        half3 perioral = saraMouthSkin(pigment,atlas,st.x,st.y);
        // Preserve a diffuse lower-lip shadow; remove the smaller painted lips
        // under the animated patch, including their obsolete corner marks.
        const half shadow = portraitZone(face,float2(0.0f,0.622f),float2(0.048f,0.014f));
        perioral *= 1.0h-0.075h*shadow;
        // Carry the outer wash of vermilion onto the skin under the feathered
        // geometry. The tapered corners follow the smile; only the mesh carries
        // the meeting line so the opening is free to move during speech.
        const float lateral = saturate(face.x / 0.070f);
        const float mid = 0.658f + 0.002f*lateral*lateral;
        const float span = max(0.002f,1.0f-lateral*lateral);
        const float upper = 0.021f + 0.004f*exp(-((lateral-0.245f)*(lateral-0.245f))/0.040f)
                          - 0.0015f*(1.f-smoothstep(0.f,0.21f,lateral));
        const float vertical = (st.y-mid)/(st.y>mid ? upper : 0.032f);
        const half coverage = half(1.0f-smoothstep(0.36f,1.26f,abs(vertical)/span))
                            * half(1.0f-smoothstep(0.87f,1.0f,lateral));
        const half3 roseSkin = perioral*half3(1.015h,0.69h,0.84h);
        perioral = mix(perioral,roseSkin,coverage);
        color = mix(color,perioral,half(1.0f-smoothstep(0.90f,1.45f,mouth))*(1.0h-half(seam)));
    }
    // Fade the scanned grey cast toward Sara's own clear cheek sample.
    // Leave the moving lip edge and nostril contours in their own light.
    const half clearSkin = half(skin*(1.f-smoothstep(.796f,.841f,face.y))
                            * smoothstep(.79f,1.28f,mouth)*(1.f-seam));
    const half contour = portraitZone(face,float2(.023f,.719f),float2(.026f,.016f));
    const half balance = clearSkin*(1.h-.86h*contour);
    color = cheekTone(color,diffuseSkin,neutral,.43h*balance);
    const half sideCheek = half(side*skin*smoothstep(.598f,.677f,face.y)
                             * (1.f-smoothstep(.786f,.828f,face.y))*(1.f-seam));
    color = sideComplexion(color,neutral,.94h*sideCheek);
    const float2 regions = parameters.uniforms().custom_parameter().w > 0.5f
                         ? parameters.geometry().uv1() : float2(0.0f);
    const bool scalp = regions.y > 1.7f;
    // The coarse neck and dense head occupy separate atlas islands.
    // Match both to the bare skin behind the ear at their intersection.
    const half neck = half(saturate(-regions.y)*smoothstep(.357f,.395f,st.y)*(1.f-smoothstep(.455f,.49f,st.y))
                         * (1.f-smoothstep(.068f,.088f,abs(st.x-.375f))));
    const half jawEdge = half(smoothstep(.544f,.562f,face.y)
                           * (1.f-smoothstep(.615f,.672f,face.y))
                           * smoothstep(.052f,.102f,face.x)*(1.f-smoothstep(.212f,.233f,face.x)));
    const half mandible = half(smoothstep(0.f,.98f,-regions.y-1.f));
    const half join = max(mandible,max(neck,jawEdge));
    color = mix(color,neutral,join);
    // The signed first channel distinguishes arm from leg. The second
    // carries the joint mask on those islands.
    // Both palms share a pigment tile. Some wrists used to blend the
    // upper arm with the leg tint when the fingers crossed the hip line.
    const float tile = 1.f-smoothstep(0.0002f,0.002f,distance(st,float2(.375f)));
    const half hand = (scalp || st.y > .5f) ? 0.h : half(parameters.uniforms().custom_parameter().w > .5f
                    ? saturate(regions.x-1.f) : tile);
    // UVs on the two wrist strips occupy different parts of the atlas.
    // Continue the shared palm pigment through the joint and release it
    // gradually under the cuff. A fixed mip also avoids a dark UV seam.
    const half3 palm = pigment.sample(atlas,float2(.375f,.625f),level(2.f)).rgb;
    color = mix(color,palm,hand);
    const half arm = scalp ? 0.0h : max(hand,half(saturate(regions.x)));
    const half leg = half(saturate(-regions.x));
    const half joint = half(saturate(regions.y)) * max(arm,leg) * (1.h-hand);
    const half3 flush = warmth*half3(0.042h,-0.038h,-0.022h)
                      + joint*half3(0.043h,-0.080h,-0.074h);
    const half3 shade = arm*half3(0.016h,-0.006h,-0.017h)
                      + leg*half3(0.012h,0.044h,0.057h);
    // Fade pores at court distance. The larger flush pattern remains
    // stable when the face covers only a few pixels in a replay.
    const float footprint = max(fwidth(st.x),fwidth(st.y));
    const float pores = 1.0f-smoothstep(0.25f,0.9f,310.0f*footprint);
    const float detail = 1.0f-smoothstep(0.25f,0.9f,110.0f*footprint);
    const half grain = half(detail*saraGrain(st*110)+0.48f*pores*saraGrain(st*310));
    const half flushVariation = half(saraGrain(st*31))*faceMask;
    color *= 1.h + faceMask*(.046h+.042h*maturity)*grain + flushVariation*half3(.061h,-.021h,-.038h);
    const half orbital = portraitZone(face,float2(0.081f,0.854f),float2(0.057f,0.022f));
    // Keep the exertion tint on the fleshy cheek, clear of the eye socket.
    const half effort = smoothstep(.14h,.94h,half(parameters.uniforms().custom_parameter().x));
    const half blush = effort*faceMask*(1.0h-orbital)*half(1.0f-smoothstep(0.15f,1.0f,cheek));
    const half3 bloodTone = warmth*half3(0.009h,-0.006h,-0.004h)
                          + blush*half3(0.034h,-0.016h,-0.012h)
                          + orbital*half3(-0.015h,-0.032h,-0.027h);
    const half3 skinTone = color * complexion * (1.0h + flush + shade + bloodTone);
    half3 scalpTone = skinTone;
    half scalpCover = 0.0h;
    if (scalp && parameters.uniforms().custom_parameter().w > 1.5f) {
        const float angle = regions.y - 5.0f;
        const float depth = saraRootDepth(angle,regions.x-1.0f);
        const float2 rootUV = saraRootMapUV(angle,depth);
        const half4 root = parameters.textures().custom().sample(atlas,rootUV);
        const half frontal = half(1.0f-smoothstep(1.48f,1.72f,abs(angle)));
        // The densest roots form the backing under the swept locks. Applying
        // coverage on the scalp itself keeps the two layers joined through skinning.
        // Fade to bare skin below the lowest tips. Sample across the whole
        // forehead so adjacent pixels use consistent texture derivatives.
        const half tips = half(smoothstep(-0.62f,-0.50f,depth));
        // The short wisps stay distinct over the forehead. Behind them the
        // dense root bed becomes fully brunette before the sweep rises off it.
        const half backing = half(smoothstep(0.34f,1.16f,depth));
        scalpCover = frontal*tips*mix(root.a,1.0h,backing);
        const half3 fibre = root.rgb*saraRootFibres(angle,depth);
        scalpTone = mix(skinTone,fibre,scalpCover);
    }
    // Diffuse court bounce softens the contrast of the turned-in racket
    // palm. Mix the same fraction out of direct light on both hands.
    const half bounce = hand*(nightCourt ? .115h : .18h);
    half3 reflected = skinTone*bounce*(nightCourt ? .68h : .86h);
    if (nightCourt) {
        // Midnight Pier's overhead lights leave the underside of the
        // cheek in shade. Carry a little reflected skin tone down that
        // slope, fading before the hairline, jaw and atlas seam.
        const half slope = portraitZone(face,float2(0.125f,0.711f),float2(0.102f,0.102f));
        const half lateral = half(smoothstep(0.028f,0.068f,face.x)
                                * (1.0f-smoothstep(0.174f,0.201f,face.x)));
        const half fill = 0.074h*slope*lateral + 0.032h*underEye + 0.054h*smile;
        reflected += skinTone*min(fill,0.085h)*(1.0h-half(seam));
    }
    const half scatter = max(.32h*balance,.60h*sideCheek)*(1.h-scalpCover)*(1.h-join);
    faceDiffuse(parameters,scalpTone*(1.h-bounce),reflected,
                mix(scatter,.89h,mandible),nightCourt ? .50h : mix(.76h,.66h,mandible));
    const half damp = effort*max(max(.7h*warmth,moisture),.38h*max(arm,leg));
    const half skinRoughness = 0.67h-.17h*damp + faceMask*(.085h+.05h*maturity+.048h*grain) - 0.14h*moisture - 0.015h*warmth
                             - 0.085h*arm - 0.092h*leg + 0.086h*joint;
    const half skinSpecular = 0.19h+.12h*damp - 0.105h*faceMask + 0.085h*moisture + 0.034h*arm + 0.019h*leg;
    surface.set_roughness(mix(skinRoughness,0.79h,scalpCover));
    surface.set_specular(mix(skinSpecular*(1.h-.85h*sideCheek)*(1.h-.86h*mandible),0.09h,scalpCover));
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
    const float across = st.x + 0.0038f*sin(st.y*10.0f + st.x*37.0f);
    const float phase = across*1690.0f;
    const float detail = 1.0f - smoothstep(0.8f,2.9f,fwidth(phase));
    const half strands = half(detail*powr(0.5f+0.5f*sin(phase),5.0f));
    // The broad swept locks survive minification when individual fibres disappear.
    const float sweep = (st.x+0.004f*sin(9.0f*st.y))*256.0f;
    const half ribbon = half(sin(sweep)*(1.0f-smoothstep(0.6f,2.8f,fwidth(sweep))));
    half3 body = mix(mix(fibre,lock,0.30h),brown,0.20h)*(1.10h+0.17h*ribbon);
    const float fibreID = across*940.0f;
    const float resolved = 1.0f-smoothstep(0.24f,0.82f,fwidth(fibreID));
    const half wisp = half(resolved*saraGrain(float2(fibreID,st.y*7)));
    // Let broader, curved groups carry the sheen as fine fibres recede.
    const float band = st.y*13.0f+1.3f*sin(across*33.0f+st.y*4.0f);
    const half sheen = half(powr(0.5f+0.5f*cos(band),3.0f)
                           *(1.0f-smoothstep(0.6f,2.5f,fwidth(band))));
    // A second family of thinner, slightly diverging strands catches
    // highlights between the broad locks without flickering at distance.
    const float filament = 3150.0f*across+2.8f*sin(st.y*14.0f+st.x*93.0f);
    const half silk = half((1.0f-smoothstep(0.6f,2.7f,fwidth(filament)))
                         *powr(0.5f+0.5f*sin(filament),7.0f));
    body *= 1.02h+0.36h*strands+0.40h*wisp+0.13h*sheen+0.36h*silk;
    half atRoot = 0.0h;
    if (parameters.uniforms().custom_parameter().w > 0.5f) {
        const float2 root = parameters.geometry().uv1();
        const float angle = abs(root.x);
        const float frontal = 1.0f-smoothstep(1.50f,1.80f,angle);
        const float depth = saraRootDepth(root.x,root.y);
        const half3 swept = parameters.textures().custom().sample(atlas,saraRootMapUV(root.x,depth)).rgb
                          * saraRootFibres(root.x,depth);
        atRoot = half(frontal*(1.0f-smoothstep(1.55f,4.15f,depth)));
        // The imported lock strips have independent highlights. Continue
        // one set of curved fibres across them in scalp coordinates. Fade
        // the field near the crown pole and the wrap behind the ear.
        const float part = tanh(2.4f*(root.x+0.14f));
        const float u = root.x + 0.063f*depth*part - 0.021f*depth
                      + 0.022f*sin(root.x*5.0f+0.78f*depth);
        const float bend = 1.5f*sin(14.0f*u+0.42f*depth);
        const float group = 41.0f*u + bend;
        const float thin = 441.0f*u + 2.3f*sin(group) + 0.38f*depth;
        const float visibleGroup = 1.0f-smoothstep(.7f,3.0f,fwidth(group));
        const float visibleHair = 1.0f-smoothstep(.55f,2.8f,fwidth(thin));
        const half glint = half(visibleGroup*(.14f*sin(group)+.08f*sin(2.1f*group))
                              + visibleHair*(.16f*sin(thin)+.09f*sin(1.63f*thin)));
        const half blend = half((1.0f-smoothstep(1.42f,2.38f,angle))
                              * (1.0f-smoothstep(3.2f,5.5f,depth)));
        const half3 lengths = mix(body,half3(.044h,.026h,.020h),.56h)*(1.0h+glint);
        body = mix(body,lengths,blend);
        body = mix(body,swept*(1.0h+.74h*glint),atRoot);
        // At the nape the UVs continue across the centre in head space.
        // Narrow the groups towards the bun and suppress the rectangular
        // highlights baked into the ends of the overlapping ribbons.
        const float rise = root.y-20.0f;
        const float gather = root.x*(1.0f+.052f*rise)
                           + .038f*sin(4.6f*root.x+.8f*rise) + .014f*rise;
        const float wave = 32.f*gather+1.5f*sin(9.f*gather+.7f*rise);
        const float threadPhase = 382.f*gather+1.7f*sin(wave)+rise;
        const float locks = sin(wave)*(1.f-smoothstep(.65f,2.8f,fwidth(wave)));
        const float fibres = sin(threadPhase)*(1.f-smoothstep(.65f,2.8f,fwidth(threadPhase)));
        const half nape = half(smoothstep(12.f,16.f,root.y));
        const half3 gathered = half3(.039h,.023h,.018h)*half(1.f+.16f*locks+.20f*fibres);
        body = mix(body,gathered,.90h*nape);
        atRoot = max(atRoot,.78h*nape);
        // Each fine swept strand joins the dense bed at its own height. Use
        // opaque coverage here so the room does not shine through stacked locks.
        const float flow = root.x+(0.048f*depth+0.006f*depth*depth)*tanh(2.4f*(root.x+0.14f))
                         +0.010f*sin(4.0f*root.x+0.8f*depth);
        const float strand = flow*910.0f;
        const float along = 0.5f+0.5f*sin(6.283185f*strand);
        const float stagger = 0.50f+saraGrain(float2(floor(strand)*1.73f,7.0f));
        const float density = smoothstep(0.45f,1.91f,depth);
        const float side = smoothstep(1.14f,1.51f,angle);
        const float visible = 1.0f-smoothstep(0.24f,0.85f,fwidth(strand));
        const float fringe = 0.64f*stagger+0.36f*along;
        const float cutoff = 0.04f+0.92f*mix(0.50f,fringe,visible);
        surface.set_opacity(half(step(cutoff,mix(density,1.0f,side))));
    }
    surface.set_base_color(body);
    surface.set_roughness(mix(0.64h-0.045h*strands-0.035h*ribbon-0.08h*sheen,0.79h,atRoot));
    surface.set_specular(mix(0.16h+0.085h*sheen,0.09h,atRoot));
    surface.set_metallic(0.0h);
}

// U crosses a fitted lock, V follows it. Keep the broad folds as individual
// fibres fall below a pixel. The pigment comes from the player's own palette.
[[visible]]
void tourHair(realitykit::surface_parameters p) {
    constexpr sampler atlas(coord::normalized, address::clamp_to_edge,
                            filter::linear, mip_filter::linear);
    const float2 st = p.geometry().uv0();
    const float4 control = p.uniforms().custom_parameter();
    const bool cap = control.x < 0.5f;
    const bool braid = control.x > 2.5f;
    const half3 tint = half3(p.material_constants().base_color_tint());
    if (control.w > .5f) {
        // Matching U intervals in TourHair.wave. The core always writes
        // depth. Only the outer cards and single hairs have cutout edges.
        const bool fine = st.x > .68f, card = st.x > .32f && !fine;
        const float u = saturate((st.x-(fine ? .70f : card ? .35f : 0.f))/.30f);
        const float v = st.y;
        const float edge = min(u,1.f-u);
        const float du = fwidth(u);
        const float3 world = p.geometry().world_position();
        const float3 tangent = dfdx(world)*dfdy(st.x)-dfdy(world)*dfdx(st.x);
        const float3 along = tangent*rsqrt(max(1.e-24f,dot(tangent,tangent)));
        const float3 halfVector = normalize(p.geometry().view_direction()+float3(-.48f,.80f,-.25f));
        const float alignment = dot(along,halfVector);
        const float glint = exp2(-12.f*alignment*alignment);
        float coverage = 1.f;
        float value = .66f+.22f*edge;
        float streak = 0.f;
        if (fine) {
            value = 1.62f;
            coverage = .78f;
        } else if (du < .35f) {
            // Advect two scales of pigment and coverage down the strand.
            // Fade subpixel fibres first, then skip the noise at court scale.
            const float path = u+.031f*sin(9.f*v+4.f*u)+.013f*sin(17.f*v-8.f*u);
            const float coarse = saraGrain(float2(4.4f*path,1.7f*v))*(1.f-smoothstep(.08f,.35f,du));
            const float strands = card ? 32.f : 48.f;
            const float detail = 1.f-smoothstep(.60f,3.4f,du*strands);
            const float fibre = saraGrain(float2(path*strands,3.7f*v))*detail;
            streak = .91f*coarse+1.45f*fibre;
            value += streak;
            if (card) {
                const float border = .13f+.26f*coarse+.38f*fibre;
                coverage = smoothstep(border-.07f,border+.07f,edge)
                         * smoothstep(.0f,.19f,v+.17f*fibre+.12f*coarse);
            }
        }
        auto hair = p.surface();
        const half shine = half(max(.0f,(.23f+glint)*((fine ? 1.32f : .45f)+streak)));
        const half3 warm = half3(.021h,.012h,.007h)*shine;
        hair.set_base_color(tint*half(max(.28f,value)) + warm);
        hair.set_emissive_color(warm*.33h + tint*half(.15f*value));
        hair.set_specular(.041h+.041h*shine);
        hair.set_roughness(.72h-.12h*shine);
        hair.set_metallic(0.h);
        hair.set_opacity(half(coverage));
        return;
    }

    const bool lock = control.x > .5f && control.x < 1.5f;
    const float width = cap ? 27.f : (braid ? .56f : 1.f);
    const float arc = st.x*width + (cap ? .13f : .042f)*sin(6.283185f*(st.y+st.x));
    const float phase = arc*6.283185f;
    const float fibre = arc*31.f;
    const float detail = 1.f-smoothstep(.16f,.55f,fwidth(fibre));
    const float fold = sin(phase)*(1.f-smoothstep(.7f,3.f,fwidth(phase)));
    const float grain = saraGrain(float2(fibre,st.y*3.f))*detail;
    const float streaks = saraGrain(float2(arc*6.f,st.y*1.6f))
                        * (1.f-smoothstep(.3f,1.5f,fwidth(arc)*6.f));
    const half3 undercoat = p.textures().base_color().sample(atlas,float2(st.x,1.f-st.y),bias(1.f)).rgb;
    const float center = cap || braid ? 0.f : sin(st.x*3.141593f);
    const float mass = .88f+.075f*fold+.17f*center+.39f*grain+.36f*streaks;
    half3 color = tint*half(mass)*mix(half3(1.h),undercoat,.32h);
    auto surface = p.surface();
    if (cap) {
        // A graduated edge follows the individual forehead and temples.
        // Vary root length in material space so it stays fixed on a turn.
        const float depth = 1.f-st.y;
        const float end = .007f+.006f*fold+.020f*grain+.012f*streaks;
        const float roots = smoothstep(end,end+.061f,depth);
        if (control.z < .5f) surface.set_opacity(half(roots*control.y));
        color *= half(.77f+.23f*smoothstep(.0f,.17f,depth));
    } else if (lock) {
        const float side = min(st.x,1.f-st.x);
        const float tip = smoothstep(.0f,.23f,st.y+.08f*grain+.05f*streaks);
        const float coverage = smoothstep(.0f,.12f,side)*smoothstep(.0f,.15f,1.f-st.y);
        surface.set_opacity(half(tip*coverage));
    }
    // Keep the streaks aligned with the curved geometry. Filter the
    // secondary highlights as the projected width falls below a pixel.
    half glint = 0.h;
    if (control.z > 1.5f && cap) {
        // A soft, short grain below the longer swept locks.
        const float2 cut = float2(132.f*st.x,22.f*st.y);
        const float amount = 1.f-smoothstep(.36f,1.2f,fwidth(cut.x));
        const half fuzz = half(amount*saraGrain(cut+float2(sin(9.f*st.y),0.f)));
        const half fade = half(smoothstep(.80f,1.f,st.y));
        color = mix(color,tint,.40h)*(1.h+.70h*fuzz);
        color += half3(.026h,.008h,.003h)*fade*(1.h+fuzz);
        // The sky reflection can draw a blue stripe between warm locks,
        // even over a solid backing. Keep highlights on the fibres.
        surface.set_base_color(color*half3(.74h,.67h,.57h));
        surface.set_emissive_color(tint*.18h+half3(.004h,.002h,.001h)*(.56h+fuzz));
        surface.set_roughness(.94h);
        surface.set_specular(.005h);
        surface.set_metallic(0.h);
        return;
    } else if (control.z > .5f && !cap) {
        // Keep the foundation quiet. Vary the widths and brightness of
        // the fibres along each lock, filtering them at court distance.
        const float path = st.x+.009f*sin(13.f*st.y+phase);
        const float strand = path*(lock ? 15.f : 28.f);
        const float pixel = fwidth(strand);
        const float visible = 1.f-smoothstep(.46f,1.13f,pixel);
        const float coarse = saraGrain(float2(strand*.48f,st.y*2.f));
        const float detail = saraGrain(float2(strand*1.7f+.9f*coarse,st.y*4.f))*visible;
        const float fine = sin(7.92f*strand+4.f*coarse)*(1.f-smoothstep(.22f,.54f,pixel));
        const float sheen = .5f+.5f*cos(13.f*st.y+1.1f*fold+2.f*coarse);
        glint = half((.39f+.61f*center)*(.31f+.38f*sheen+.59f*detail+.16f*fine));
        color *= half(.97f+.42f*coarse+.68f*detail+.12f*fine);
        color += half3(.021h,.011h,.006h)*glint;
        surface.set_emissive_color(half3(.011h,.005h,.003h)*max(0.h,glint));
    }
    surface.set_base_color(color);
    surface.set_roughness(half(.66f-.04f*fold-.025f*center)-.070h*glint);
    surface.set_specular(half((braid ? .105f : .145f)+.023f*center)+.050h*glint);
    surface.set_metallic(0.h);
}

// The one eye surface samples a single photographed iris and pupil.
// Keep gaze in texture space while the curved rim stays in the socket.
[[visible]]
void saraEye(realitykit::surface_parameters parameters) {
    constexpr sampler atlas(coord::normalized, address::clamp_to_edge,
                            filter::linear, mip_filter::linear);
    const float2 st = parameters.geometry().uv0();
    // Only the iris tracks the ball. Lid occlusion, the tear ducts and
    // the corneal catchlight stay registered to the curved eye patch.
    const float2 socket = st-float2(0.125f,0.375f);
    const float2 gaze = parameters.uniforms().custom_parameter().xy;
    const float2 iris = socket+gaze;
    const float radius = length(iris);
    const float pixel = max(0.001f,fwidth(radius));
    const half sclera = half(smoothstep(0.033f-pixel,0.038f+pixel,radius));
    const float2 uv = st+gaze;
    const half3 pigment = parameters.textures().base_color().sample(atlas,float2(uv.x,1.0f-uv.y)).rgb;
    const half corner = half(smoothstep(0.047f,0.088f,abs(socket.x)));
    const half lid = half(smoothstep(0.002f,0.029f,socket.y));
    const half rim = half(1.0f-smoothstep(0.001f,0.004f+pixel,abs(radius-0.032f)))
                   * half(1.0f-smoothstep(0.003f,0.012f,pixel));
    const half3 tone = mix(half3(0.92h,0.91h,0.90h),half3(0.79h,0.65h,0.62h),corner);
    const float spot = length(socket-float2(-0.010f,0.010f));
    const half glint = half((1.0f-smoothstep(0.0006f,0.0032f+pixel,spot))*min(1.0f,0.003f/pixel));
    auto surface = parameters.surface();
    surface.set_base_color(pigment*mix(half3(1),tone,sclera)*(1.0h-0.27h*lid-0.16h*rim));
    surface.set_emissive_color(half3(0.29h,0.31h,0.33h)*glint);
    // The preview's blue court reflection can cover an entire half iris.
    // Keep the small socket highlight above as the dominant reflection.
    surface.set_roughness(0.64h+0.06h*sclera);
    surface.set_specular(0.026h+0.012h*sclera);
    surface.set_metallic(0.0h);
}

static inline float apparelLine(float distance, float width) {
    const float pixel = max(fwidth(distance), 0.0006f);
    return (1.0f - smoothstep(width, width + pixel, abs(distance))) * min(1.0f, width / pixel);
}

// Tailored panels use UV0 for fold coordinates. UV1 stays in bind space so
// tailoring and sponsor artwork follow the same vertices through animation.
[[visible]]
void tourApparel(realitykit::surface_parameters parameters) {
    constexpr sampler atlas(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
    const float4 style = parameters.uniforms().custom_parameter();
    const uint packedStyle = uint(style.w);
    // Decode the women's smooth panel flag before interpreting men's yoke bits.
    const bool smoothPanel = (packedStyle & (32768 | 4096)) == (32768 | 4096);
    const uint layout = packedStyle & (smoothPanel ? 0xefffu : 0xffffu);
    const float bend = float((packedStyle >> 16) & 15) / 15.f;
    const float turn = (float((packedStyle >> 20) & 15)-7.f) / 7.f;
    const uint piece = layout & 15;
    const uint pattern = (layout >> 4) & 7;
    const uint mark = (layout >> 7) & 7;
    const bool backMark = (layout & 2048) != 0;
    const bool pique = (layout & 1024) != 0;
    const bool mens = (layout & 16384) != 0;
    const bool womens = (layout & 32768) != 0;
    const bool tailored = mens || womens;
    const bool seamless = (layout & 8192) != 0;
    // Only Raúl's stock polo combines the seamless yoke and piqué.
    const bool portraitPolo = seamless && pique && mens;
    const bool lobbyShorts = piece == 7 && seamless && (layout & 4096) != 0;
    const auto textures = parameters.textures();
    const float2 original = parameters.geometry().uv0();
    const float2 cloth = parameters.geometry().uv1();
    const float u = fract(cloth.x);
    const float v = cloth.y;
    const float side = min(min(u, 1.0f-u), abs(u-.5f));
    const half3 tint = half3(parameters.material_constants().base_color_tint());
    const half3 accent = half3(pow(style.rgb, float3(2.2f)));
    half3 color = tint;
    float stitch = 0.0f;
    float facing = 0.0f;
    float textureStrength = pique ? .51f : .34f;
    float roughness = pique ? .68f : .64f;
    float2 slope = float2(0);
    float embroidery = 0.0f;
    if (piece == 0 || piece == 1 || piece == 2) {
        // Sleeve and torso prints use separate mappings. Bold panel edges
        // survive the match camera, while the adjacent seam filters away.
        // The short sleeve covers the upper 45% of the jersey atlas.
        // Match the stripe height at both armholes, including the back.
        // Raul's joined shirt spans a single atlas, without a sleeve seam.
        const bool yoke = (layout & (4096 | 8192)) != 0;
        const float arc = .045f*cos(6.2831853f*u);
        const float upper = seamless ? v - .78f + .024f*cos(12.56637f*u) : yoke
            ? (piece == 1 ? .50f + .446f*v - .78f : v - .78f - arc*smoothstep(.025f,.162f,side))
            : v - (piece == 1 ? .54f : .78f + arc);
        const float flank = side - .055f;
        if (pattern == 1) {
            facing = smoothstep(-.012f,.012f,upper) * .92f;
            stitch = apparelLine(upper + .009f, .0022f);
        } else if (pattern == 2) {
            facing = (1.0f-smoothstep(-.009f,.009f,flank)) * .82f;
            stitch = apparelLine(flank - .004f,.0018f);
        } else if (piece == 2 && pattern == 0) {
            // Heritage polos reserve the contrast dye for their trim.
            color *= yoke ? 1.0h : .91h;
            stitch = apparelLine(flank - .004f,.0018f);
        } else if (pattern == 3) {
            facing = apparelLine(fract(u * 28.0f) - .5f,.045f) * .43f;
        } else if (pattern == 4) {
            const float panel = side - (.086f + .028f * (v-.40f) * (v-.40f));
            stitch = apparelLine(panel,.0019f);
            color *= half(1.0f - .12f*(1.0f-smoothstep(-.012f,.015f,panel)));
        }
        if (piece != 1) {
            // Shallow folds fan away from the tuck. Keep the chest clear
            // for embroidery and feather each fold before the armhole.
            const float gather = smoothPanel ? 0.f : (1.0f-smoothstep(.09f,.38f,v)) * smoothstep(.04f,.11f,v);
            const float phase = 6.2831853f*(12.0f*u + .43f*sin(18.84956f*u) + .87f*v);
            const float crease = sin(phase) + .36f*sin(2.0f*phase+.72f);
            color *= half(1.0f + .048f*gather*crease);
            slope.x += gather * .105f * (cos(phase) + .54f*cos(2.0f*phase+.72f));
            // A diagonal pull from each armhole tapers toward the ribs.
            const float bias = v - .44f - 1.12f*side;
            const float tension = (1.0f-smoothstep(.045f,.21f,side))
                                * (1.0f-smoothstep(.045f,.22f,abs(bias)));
            if (!smoothPanel) slope.y += .092f*tension*cos(45.0f*bias+1.6f*sin(13.0f*u));
            const float inset = 1.0f-smoothstep(.042f,.055f,side);
            roughness += .075f*inset;
            if (!seamless) stitch = max(stitch,apparelLine(side-.052f,.0018f)*.78f);
        }
        if (piece == 1) {
            stitch = max(stitch,max(apparelLine(v-.10f,.0045f),apparelLine(v-.136f,.0030f)));
            color *= half(.89f+.11f*smoothstep(.08f,.105f,v));
            if (womens) {
                stitch = max(apparelLine(v-.074f,.003f),apparelLine(v-.099f,.002f));
                color *= half(1.f-.15f*apparelLine(v-.064f,.008f));
            } else if (pique && !tailored) {
                facing = max(facing,apparelLine(v-.066f,.012f)*.84f);
                facing = max(facing,apparelLine(v-.099f,.005f)*.66f);
            }
        }
    } else if (piece == 4 || piece == 6) {
        // The narrow tipped bands are printed across the existing raised
        // collar/cuff pieces. Longitudinal ribbing follows their knit.
        facing = max(apparelLine(v-.18f,.054f),apparelLine(v-.32f,.040f));
        textureStrength = .56f;
    } else if (piece == 7) {
        // The imported leg panels each start at the inseam. Use the
        // actual distance across the shorts to keep trim at the outside.
        const float panelX = abs(original.x-.011f);
        const float outerSeam = lobbyShorts ? max(0.f,(.222f-panelX)*.83f)
                                            : min(abs(cloth.x-.5f),abs(cloth.x));
        const float hem = v - (.043f + .039f*(1.0f-smoothstep(.01f,.054f,outerSeam)));
        const float pocket = outerSeam - (.064f + .25f*(v-.63f));
        const float pocketEnds = smoothstep(.45f,.49f,v) * (1.0f-smoothstep(.74f,.80f,v));
        const float opening = pocketEnds * apparelLine(pocket,.004f);
        color *= half(1.0f-.24f*opening);
        stitch = max(apparelLine(hem,.0034f), pocketEnds * apparelLine(pocket-.009f,.0029f));
        stitch = max(stitch, apparelLine(v-.883f,.005f) * .81f);
        facing = (1.0f-smoothstep(.008f,.015f,outerSeam)) * .82f;
        if (pattern == 4) {
            facing = max(facing, (1.0f-smoothstep(.016f,.028f,outerSeam)) * (1.0f-smoothstep(.15f,.26f,v)));
        }
        // A few shallow tension lines end at the pocket, leaving the
        // waistband, lower leg and central fly smooth.
        const float crease = v + .085f*cos(u*25.1327f);
        const float fold = sin(42.0f*crease) + .38f*sin(65.0f*crease+.53f);
        const float pull = smoothstep(.32f,.60f,v)*(1.0f-smoothstep(.66f,.87f,v))*(lobbyShorts ? .38f : 1.f);
        color *= half(1.0f + .048f*fold*(1.0f-smoothstep(.04f,.15f,side))*pull);
        slope.y += .096f*pull*cos(42.0f*crease)*(1.0f-smoothstep(.035f,.155f,side));
        // Twin topstitching at the short leg and a low-contrast fly.
        const float fly = abs(cloth.x-.25f);
        const float flyLength = smoothstep(.49f,.57f,v)*(1.0f-smoothstep(.84f,.89f,v));
        color *= half(1.0f-.12f*flyLength*apparelLine(fly,.0032f));
        if (lobbyShorts) {
            // The two wrinkles follow the fitted leg panels. Reduce the
            // regular kit pattern and fade the high points into the fabric.
            const float lip = original.y-.765f;
            const float x = panelX-.107f;
            const float upper = original.y-.894f-3.4f*x*x+.10f*x-.025f*original.x;
            const float lower = original.y-.853f-.19f*x+.032f*original.x;
            const float field = smoothstep(.013f,.051f,panelX)*(1.f-smoothstep(.103f,.202f,panelX));
            const float turn = smoothstep(.042f,.096f,panelX)*(1.f-smoothstep(.124f,.191f,panelX));
            const float foldA = field*(1.f-smoothstep(.001f,.021f,abs(upper)));
            const float foldB = turn*(1.f-smoothstep(.001f,.016f,abs(lower)));
            const float crest = field*(1.f-smoothstep(.003f,.029f,abs(upper-.016f)));
            const float wash = (field+turn)*.5f*(1.f-smoothstep(.032f,.155f,abs(original.y-.868f)));
            color *= 1.h + half(wash)*half3(.065h,.025h,-.006h)
                        + half(.048f*crest-.058f*foldA-.039f*foldB);
            slope.y += .056f*(foldA+.71f*foldB);
            const float pocketLine = panelX-.160f-.29f*(original.y-.91f);
            const float ends = smoothstep(.836f,.874f,original.y)*(1.f-smoothstep(.957f,.991f,original.y));
            const float welt = apparelLine(pocketLine,.0018f)*ends;
            stitch = max(apparelLine(lip,.00085f),apparelLine(lip-.004f,.00075f));
            stitch = max(stitch,ends*apparelLine(pocketLine+.004f,.00085f));
            facing = .26f*smoothstep(.211f,.219f,panelX);
            color *= half(1.f-.17f*welt-.06f*(1.f-smoothstep(-.003f,.003f,lip)));
        }
        const float dart = outerSeam - (.104f+.043f*v);
        slope.x += .055f*sin(65.0f*dart)*smoothstep(.04f,.23f,v)*(1.0f-smoothstep(.40f,.72f,v));
        stitch = max(stitch,apparelLine(hem-.017f,.0028f));
        textureStrength = .35f;
        roughness = .72f;
    } else if (piece == 8) {
        const float pressed = fract(u * 16.0f);
        // A narrow return shadow and a broad lit face read as knife
        // pleats, with the fabric pressed flat through the upper yoke.
        const float pleat = smoothstep(.025f,.18f,pressed) * (1.0f-smoothstep(.18f,.97f,pressed));
        const float release = 1.0f-smoothstep(.57f,.96f,v);
        const bool heritage = pique || pattern == 3;
        const float rear = smoothstep(.17f,.35f,abs(u-.25f)) * (1.0f-smoothstep(.65f,.73f,abs(u-.25f)));
        if (!womens) color *= half(1.0f + (pleat-.48f) * release * (heritage ? .23f : .12f*rear));
        stitch = apparelLine(v-.052f,.0031f);
        // Place the accent on the free edge, clear of the jersey.
        facing = heritage ? apparelLine(v-(womens ? .067f : .70f),womens ? .012f : .016f)
                          : apparelLine(v-.070f,.008f) * .63f;
        if (!heritage && pattern == 2) facing = max(facing, apparelLine(side-.013f,.008f)*.72f);
        if (!womens) slope.x += release*(heritage ? .17f : .083f)*(pleat-.42f);
        roughness = .70f;
        textureStrength = .39f;
    } else if (piece == 10) {
        const half3 baked = textures.base_color().sample(atlas,float2(original.x,1.0f-original.y)).rgb;
        const float dressBand = smoothstep(-.94f,-.86f,v);
        color = mix(baked, tint * (0.53h + baked * 0.47h), half(dressBand));
        const float panel = abs(u-.25f) - (.078f + .038f*pow(v-.55f,2.0f));
        stitch = apparelLine(panel,.0020f) * smoothstep(.015f,.065f,v) * (1.0f-smoothstep(.87f,.99f,v));
        if (!womens) {
            const float pleats = cos(u*100.531f);
            slope.x += .10f*sin(u*100.531f)*dressBand*(1.0f-smoothstep(-.35f,-.04f,v));
            color *= half(1.0f + pleats*.10f*dressBand*(1.0f-smoothstep(-.35f,-.04f,v)));
        }
    }
    if (!womens && (piece == 7 || piece == 8)) {
        const float join = piece == 7 ? .883f : .89f;
        const float belt = smoothstep(join-.004f,join+.004f,v);
        const float welt = apparelLine(v-join,.003f);
        const float channel = apparelLine(v-(join+.014f),.0022f) + apparelLine(v-.978f,.0022f);
        const float contact = smoothstep(.964f,1.0f,v);
        color *= half(1.0f-.082f*belt-.18f*welt+.095f*channel-.15f*contact);
        facing *= 1.0f-belt;
        roughness -= .065f*belt;
    }
    // The hem is part of the jersey. Keep the stitching tonal.
    if (womens && (piece == 0 || piece == 2)) {
        stitch = max(stitch,apparelLine(v-.014f,.0016f)*.76f);
        color *= half(.91f+.09f*smoothstep(0.f,.013f,v));
    }
    // Gentle gathers above the hem. Use continuous UV1
    // coordinates across inserts, leaving the chest clear for the logo.
    if (womens && (piece == 0 || piece == 2 || piece == 10)) {
        const float a = 6.2831853f*u;
        const float h = piece == 10 ? v+.025f : v;
        const float gather = smoothstep(.065f,.135f,h)*(1.f-smoothstep(.17f,.395f,h));
        const float pull = smoothstep(.045f,.12f,side)*(1.f-smoothstep(.12f,.224f,side));
        const float wave = 43.f*h+1.5f*sin(3.f*a)+.6f*cos(5.f*a);
        const float bias = h-.33f-1.29f*(.18f-side)+.031f*sin(3.f*a);
        const float ribs = pull*exp(-44.f*bias*bias);
        const float detail = 1.f-smoothstep(.008f,.032f,fwidth(h));
        const float fold = .68f*gather*sin(wave)+.74f*ribs*sin(56.f*bias);
        // On the one-piece dress use faint tension along the side seams.
        const float tension = (piece == 10 || smoothPanel) ? .10f+.20f*pull : 1.f;
        color *= half(1.f+.126f*detail*fold*tension);
        slope.y += detail*tension*(.17f*gather*cos(wave)+.15f*ribs*cos(56.f*bias));
        if (piece == 0 && pique) {
            const float neck = smoothstep(.81f,.91f,v)*(1.f-smoothstep(.044f,.1f,abs(u-.25f)));
            const float edge = smoothstep(.82f,.85f,v)*(1.f-smoothstep(.009f,.019f,abs(u-.25f)));
            color *= half(1.f-.34f*neck-.24f*edge);
        }
    }
    if (womens && (piece == 8 || piece == 10)) {
        // Sara's dress uses the lower half of the continuous dress atlas.
        // Fade into the original shared sock and shoe material below it.
        const float level = piece == 10 ? (v+.585f)*1.66f : v;
        const float fabric = smoothstep(-.04f,-.008f,level)*(1.f-smoothstep(.94f,1.f,level));
        const float a = 6.2831853f*u;
        const float phase = 12.f*a+.34f*sin(3.f*a)+.18f*(level-.66f);
        const float release = fabric*(1.f-smoothstep(.24f,.79f,level));
        const float ridge = cos(phase)-.28f*sin(2.f*phase);
        const float gather = .34f*sin(55.f*level+2.f*cos(4.f*a)+sin(a));
        const float pull = fabric*smoothstep(.31f,.57f,level)*(1.f-smoothstep(.57f,.86f,level));
        const float detail = 1.f-smoothstep(.28f,1.85f,fwidth(phase));
        const float lip = fabric*(1.f-smoothstep(.024f,.048f,level));
        color *= half(1.f+detail*((pique ? .126f : .089f)*ridge*release+.12f*gather*pull)-.15f*lip);
        slope.x += detail*release*.21f*(sin(phase)+.38f*cos(2.f*phase));
        slope.y += .16f*lip+.12f*pull*gather;
        stitch = max(stitch,fabric*max(apparelLine(level-.035f,.0027f),apparelLine(level-.048f,.002f)));
        roughness += .053f*fabric;
    }
    // Shorts and polo trim use metric or local panel coordinates.
    // Fade fine folds at match distance, leaving the mesh silhouette intact.
    if (tailored) {
        const float x = abs(original.x);
        const float y = original.y;
        const float front = 1.0f - smoothstep(.43f,.55f,u);
        const float detail = 1.0f-smoothstep(.004f,.019f,fwidth(y));
        if (mens && (piece == 0 || piece == 2)) {
            // Folds under the arm run down and in toward the ribs.
            const float ribs = smoothstep(.055f,.14f,x) * (1.0f-smoothstep(.175f,.21f,x));
            const float d = y-1.206f-.64f*x-.026f*sin(19.f*original.x);
            const float pull = ribs * detail * exp(-75.f*d*d) * (portraitPolo ? .22f : 1.f);
            const float t = 114.f*d+1.4f*sin(33.f*x);
            slope += float2(sign(original.x)*.13f,-.19f)*pull*cos(t);
            color *= half(1.f + .115f*pull*sin(t));
            if (portraitPolo) {
                // Follow the curved lower edge of each leaf, leaving
                // the open V and the button placket clear.
                const float lip = 1.505f-.014f*smoothstep(.035f,.085f,x);
                const float shade = smoothstep(lip-.015f,lip+.006f,y)
                    * smoothstep(.012f,.03f,x)*(1.f-smoothstep(.083f,.109f,x));
                const float edge = (1.f-smoothstep(.011f,.015f,x))*smoothstep(1.416f,1.420f,y);
                color *= half(1.f-front*(.38f*shade+.24f*edge));
                const float dy = min(abs(y-1.466f),abs(y-1.435f));
                const float button = 1.f-smoothstep(.003f,.006f,length(float2(x,dy)));
                color = mix(color,accent,half(.18f*button*front*detail));
                stitch = max(stitch,front*edge*apparelLine(x-.011f,.0013f));
            } else if (pique) {
                const float shade = smoothstep(1.44f,1.485f,y)*(1.f-smoothstep(.06f,.113f,x));
                const float edge = (1.f-smoothstep(.013f,.022f,x))*smoothstep(1.406f,1.413f,y);
                color *= half(1.f-front*(.42f*shade+.24f*edge));
            }
        } else if (mens && piece == 1 && !seamless) {
            if (pique) facing = max(facing,smoothstep(.126f,.129f,y));
            stitch = apparelLine(y-.125f,.0011f);
            color *= half(1.f-.2f*apparelLine(y-.127f,.002f));
        } else if (piece == 4 && pique) {
            if (womens) facing = max(apparelLine(y-.84f,.032f),apparelLine(y-.91f,.019f));
            if (portraitPolo) {
                // The roll uses metric UVs, the imported neck tape uses
                // atlas UVs. Keep the tape in shadow under the knit.
                facing = 0.f;
                if (y > 1.4f) {
                    color += .5h*color*(1.h-color);
                    color *= half(1.f+.035f*cos(740.f*original.x)*detail);
                } else {
                    color *= .83h;
                }
            } else {
                const float collarTone = .72f+.24f*sin(2.85f*original.y);
                color *= half(collarTone+.035f*cos(740.f*original.x)*detail);
                stitch = apparelLine(original.y-.936f,.009f);
                slope.y += .22f*smoothstep(.88f,1.f,original.y);
            }
        } else if (piece == 5) {
            if (original.y < 0.f) {
                // Crew necks and tanks retain their existing hem color.
                facing = pique ? .75f : (pattern == 4 ? .54f : .0f);
                color *= half(.68f+.32f*smoothstep(-2.f,-1.8f,original.y));
                stitch = apparelLine(original.y+1.84f,.035f);
            } else {
                const float edge = min(min(original.x,1.f-original.x),original.y*3.8f);
                const float opening = smoothstep(.66f,1.f,original.y)
                    * (1.f-smoothstep(.0f,.38f,abs(original.x-.5f)));
                color *= half(1.f-.8f*opening);
                color *= half(.65f+.25f*smoothstep(.0f,.18f,edge));
                stitch = apparelLine(edge-.11f,.022f);
                slope.x += .21f*(u-.5f);
            }
        } else if (piece == 7) {
            // Three tapered compression folds. Offset the two legs and
            // leave the lower panels smooth below the pocket openings.
            const float dx = x-.091f;
            const float bias = .009f*sin(37.f*original.x+1.f)+.003f*sin(72.f*x+.8f);
            const float rear = smoothstep(.51f,.60f,u)*(1.f-smoothstep(.90f,.97f,u));
            const float curve = y-.918f-2.97f*dx*dx+.52f*bias+.026f*original.x;
            const float r = (curve-.043f+.18f*dx-.0025f*cos(86.f*original.x))/.016f;
            const float s = (curve+.012f-.13f*dx+.003f*sin(original.x*42.f))/.012f;
            const float t = (curve+.068f-.32f*dx+.007f*sin(original.x*38.f))/.019f;
            const float mask = detail*(1.f-.70f*rear)*smoothstep(.002f,.034f,x)*(1.f-smoothstep(.12f,.197f,x));
            const float3 q = float3(r,s,t);
            const float3 ridges = float3(.96f,.81f,.39f)*exp(-q*q);
            const float folds = dot(q,ridges);
            color *= half(1.f + .43f*mask*folds);
            slope.y += .42f*mask*dot(1.f-2.f*q*q,ridges);
            slope.x += .25f*mask*sign(original.x)*folds;
            const float contact = womens ? 0.f : smoothstep(.986f,1.036f,y+.044f*original.x);
            const float seam = lobbyShorts
                ? .29f*apparelLine(original.x-.011f,.0015f)*smoothstep(.796f,.862f,y)
                : (1.f-smoothstep(.0f,.040f,x))*smoothstep(.799f,.910f,y);
            const float gather = smoothstep(.72f,.78f,y)*(1.f-smoothstep(.78f,.90f,y));
            color *= half(1.f+.052f*gather*sin(49.f*y+72.f*original.x));
            color *= half(1.f-.52f*contact-.28f*seam);
            roughness = .79f;
        }
    }
    // Anchor the folds at the waist and let them fan out toward the
    // loaded side. UV1 is continuous across both inserts. The ink and
    // piping below keep their original placement.
    if (piece == 0 || piece == 2 || piece == 10 || piece == 7 || piece == 8) {
        const bool bottom = piece == 7 || piece == 8;
        const float a = u*6.2831853f;
        const float lateral = cos(a);
        const float h = bottom ? (1.f-v)*.72f : (piece == 10 ? v+.025f : v);
        const float band = smoothstep(.012f,.11f,h)*(1.f-smoothstep(.36f,.62f,h));
        const float detail = 1.f-smoothstep(.009f,.036f,fwidth(h));
        const float load = saturate(bend*(.70f+.30f*sin(a))+.76f*abs(turn)+.28f*turn*lateral);
        const float diagonal = h+.095f*turn*lateral+.034f*cos(2.f*a)+.023f*bend*sin(3.f*a);
        const float wave = 46.f*diagonal + 1.07f*sin(18.f*diagonal+a);
        const float strength = band*detail*load*(bottom ? .64f : 1.f);
        color *= half(1.f+.12f*strength*sin(wave));
        slope.y += .216f*strength*cos(wave);
        slope.x -= .14f*strength*turn*sin(a)*cos(wave);
    }
    const half3 dyed = mix(color, accent, half(facing));
    // Tonal thread follows the finished yoke, including its dark panels.
    const half3 stitchTint = (layout & (4096 | 8192)) != 0 ? dyed : color;
    const half3 seam = mix(stitchTint * .70h, stitchTint * 1.16h, half(smoothstep(.1f,.3f,side)));
    color = dyed;
    color = mix(color, seam, half(stitch*.56f));
    if (mark != 0) {
        const bool rear = backMark && u > .5f;
        const bool badge = mark == 5 && !rear;
        float2 center = float2(.33f,pattern == 1 ? .654f : .731f);
        float2 size = float2(.151f,.074f);
        if (mens && pique && piece == 0) {
            center.x += .016f;
            size *= .86f;
        }
        if (badge) size = float2(.046f,.083f);
        if (rear) {
            // Keep the entire wordmark below the two-tone shoulder panel.
            center = float2(.75f,tailored && pattern == 1 ? .69f : .745f);
            size = float2(.184f,.114f);
        }
        if (mark == 4 && piece == 7) {
            center = float2(.364f,.277f); size = float2(.168f,.088f);
        } else if (mark == 4) {
            // Stay forward of the side fold as the hem swings outward.
            center = float2(womens ? .349f : .399f,.257f);
            size = float2(.144f,.127f);
        }
        const float labelU = piece == 7 ? cloth.x : u;
        float2 p = float2((labelU-center.x)/size.x,-(v-center.y)/size.y) + .5f;
        const bool within = all(p > 0.0f) && all(p < 1.0f);
        if (badge) p.x *= .20f;
        const gradient2d filter(dfdx(p), dfdy(p));
        if (within) {
            const half mask = piece == 10 ? textures.normal().sample(atlas,p,filter).r
                                         : textures.base_color().sample(atlas,p,filter).r;
            const half accentLight = dot(accent,half3(.2126h,.7152h,.0722h));
            // The sponsor ink stays uniform across folds and stitched seams.
            const half dye = dot(tailored ? tint : color,half3(.2126h,.7152h,.0722h));
            const half3 ink = dye > .34h
                ? (accentLight < .18h ? accent : half3(.018h,.037h,.058h))
                : half3(.98h,.965h,.91h);
            embroidery = smoothstep(.095f,.77f,float(mask));
            color = mix(color, ink, half(embroidery));
            roughness = mix(roughness,.49f,embroidery);
            textureStrength *= 1.0f-.78f*embroidery;
        }
    }
    // Staggered piqué cells on polos and diagonal micro-twill on shorts.
    // Filter both yarn directions together to avoid horizontal banding.
    const float2 yarn = piece == 7 ? float2(cloth.x+.18f*v,v-.28f*cloth.x) : cloth;
    const float2 grain = yarn * (pique && piece != 7 ? float2(201,103) : float2(225,119));
    const float2 footprint = fwidth(grain);
    const float visible = 1.0f - smoothstep(.28f,.61f,max(footprint.x,footprint.y));
    const float2 phase = 6.2831853f*grain;
    const float2 knit = float2(sin(phase.x+.72f*sin(phase.y)),cos(phase.y+.82f*sin(phase.x)));
    const float relief = knit.x*knit.y*visible;
    color *= half(1.0f+(pique ? .047f : .030f)*relief*(1.0f-embroidery));
    slope += knit*.105f*visible*textureStrength;
    slope *= 1.0f-.55f*embroidery;
    auto surface = parameters.surface();
    surface.set_base_color(color);
    surface.set_normal(normalize(float3(slope,1.0f)));
    surface.set_roughness(half(roughness + .045f*relief));
    surface.set_specular(.22h);
    surface.set_metallic(0.0h);
}

// A warm two-tone wash over the player's own atlas. Keep some court light
// so depth and the time of day remain legible during a replay.
[[visible]]
void illustratedPlayer(realitykit::surface_parameters parameters) {
    constexpr sampler atlas(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
    const float2 st = parameters.geometry().uv0();
    const float2 uv(st.x,1.f-st.y);
    const float4 control = parameters.uniforms().custom_parameter();
    const auto map = parameters.textures().base_color();
    const half3 tint = half3(parameters.material_constants().base_color_tint());
    const float3 n = normalize(parameters.geometry().normal());
    const float facing = abs(dot(n,normalize(parameters.geometry().view_direction())));
    const half paper = half(smoothstep(-.41f,.18f,n.y));
    const half contour = half(1.f-smoothstep(.075f,.23f,facing));
    auto surface = parameters.surface();
    half3 color;
    half damp = 0.h;
    if (control.y < .5f) {
        const half3 zones = parameters.textures().custom().sample(atlas,uv).rgb;
        damp = half(saturate(control.x))*(.42h+.58h*zones.g);
        const half3 local = map.sample(atlas,uv).rgb;
        const half3 wash = map.sample(atlas,uv,bias(1.75f)).rgb;
        const half3 pigment = mix(local,wash,.70h);
        // Soften the baked shadow under the eye but retain the scanned brow.
        const half3 skin = half3(.69h,.365h,.238h);
        const half blend = smoothstep(.043h,.195h,pigment.g);
        color = mix(pigment,skin,blend*.36h)*tint;
        color = color*half3(1.12h,1.07h,1.02h)+half3(.023h,.016h,.016h);
        color *= mix(half3(.83h,.73h,.73h),half3(1.06h,1.04h,1.01h),paper);
        color *= 1.h+zones.r*(.64h+half(control.x)*.36h)*half3(.22h,-.10h,-.08h);
        color *= 1.h-.50h*contour;
        // Follow the mouth seam in the male atlas, including during speech.
        if (control.z >= 0.f) {
            const float side = abs(st.y-.48316f);
            const float curve = smoothstep(.005f,.082f,side);
            const float lip = .903f+.005f*min(1.f,side*side/.00042f);
            const float upper = (1.f-smoothstep(.003f,.009f,abs(st.x-lip+.013f)))
                              * (1.f-smoothstep(.020f,.032f,side));
            const float jaw = smoothstep(.922f-.062f*curve,.935f-.064f*curve,st.x);
            const float edge = (1.f-smoothstep(.066f,.094f,side))
                             * (1.f-smoothstep(.953f-.022f*curve,.981f-.024f*curve,st.x));
            const half amount = half(edge*max(jaw,upper)*smoothstep(.07f,.61f,control.z));
            color = mix(color,color*half3(.25h,.24h,.31h)+.012h,amount);
            const float width = clamp(fwidth(st.x),.0007f,.003f);
            const float line = (1.f-smoothstep(.0006f,.0016f+width,abs(st.x-lip)))
                             * (1.f-smoothstep(.016f,.022f,side));
            color *= 1.h-half(line)*half3(.56h,.72h,.68h);
        }
    } else if (control.y < 1.5f) {
        // Both eyes share the same glance direction and upper catchlight.
        const float2 center = uv.x > .5f ? float2(.704f,.300f) : float2(.292f,.708f);
        const float2 q = (uv-center)/.127f;
        const float r = length(q);
        const float aa = clamp(fwidth(r),.027f,.30f);
        const half3 ink = half3(.012h,.009h,.018h);
        const half3 pigment = map.sample(atlas,center+float2(.070f,.016f),level(2.f)).rgb;
        half3 iris = (pigment*1.7h+half3(.061h,.035h,.018h))*half(.36f+.87f*saturate(q.y+.35f));
        iris = mix(ink,iris,half(smoothstep(.39f-aa,.39f+aa,r)*(1.f-smoothstep(.82f-aa,.82f+aa,r))));
        color = mix(iris,half3(.96h,.90h,.78h),half(smoothstep(1.f-aa,1.f+aa,r)));
        const float glint = length(q-float2(-.32f,-.29f));
        color = mix(color,half3(1.35h,1.26h,1.12h),half(1.f-smoothstep(.14f-aa,.14f+aa,glint)));
    } else {
        const half4 hair = map.sample(atlas,uv);
        if (control.y < 2.5f) surface.set_opacity(hair.a);
        const half band = half(smoothstep(.39f,.46f,n.y)*(1.f-smoothstep(.57f,.68f,n.y)));
        color = tint*(.74h+.49h*paper)+half3(.012h,.009h,.017h);
        color += band*(.46h*tint+half3(.032h,.019h,.013h));
        color *= 1.h-.45h*contour;
    }
    surface.set_base_color(color*.21h);
    surface.set_emissive_color(color*mix(half3(.85h),half3(.44h,.49h,.61h),half(control.w)));
    surface.set_roughness(.96h-.31h*damp);
    surface.set_specular(.13h*damp);
    surface.set_metallic(0.h);
}
