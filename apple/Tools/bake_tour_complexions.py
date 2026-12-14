"""Bake each adult player's hairline and complexion onto the fitted skin UVs.

Run after sculpt_tour_roster.py with the same two directories. Pillow, numpy
and usd-core are required. The fitted CC0 textures provide base colour. An original generated reference
sheet provides local skin detail.
"""
import argparse
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter
from pxr import Usd, UsdGeom, UsdSkel

from sculpt_tour_roster import PROFILES, smooth

# Pigment at the roots, hairline height above the eyes, beard shadow, freckles.
LOOKS = {
    "Woman": ((55,36,29),.054,0,.09), "Mara": ((38,29,25),.050,0,.035),
    "IconPlayer": ((66,41,31),.052,0,.08), "Etta": ((41,33,30),.049,0,.12),
    "Zuri": ((33,27,28),.055,0,.06), "Lina": ((58,37,25),.052,0,.11),
    "Bea": ((71,50,39),.051,0,.20), "Sylvie": ((109,80,52),.056,0,.18),
    "Tessa": ((83,65,53),.054,0,.13), "Faye": ((87,45,33),.052,0,.23),
    "Man": ((47,38,34),.052,.24,.06), "Ilan": ((56,37,26),.055,.27,.075),
    "Nico": ((41,35,31),.050,.20,.08), "Emil": ((109,83,59),.056,.19,.19),
    "Anton": ((59,46,37),.058,.32,.10), "Luca": ((108,89,76),.068,.46,.10),
    "Finn": ((94,55,36),.054,.13,.28), "Remy": ((52,38,29),.054,.16,.10),
    "Tomas": ((39,30,27),.052,.39,.06), "Ellis": ((88,58,42),.054,.20,.23),
}
IRIS_PIGMENTS = {"Hazel": (100, 88, 57), "Steel": (82, 98, 109),
                 "Moss": (76, 91, 66), "Umber": (79, 57, 40)}

# Original strand maps have different UV layouts. Regrade luminance and retain
# the source transparency, strand shadows and flyaway detail on each layout.
STRANDS = {
    "Sylvie":("WomanHair","Honey"),
    "Finn":("NicoHair","Copper"),"Faye":("IconPlayerHair","Auburn"),
    "Tessa":("WomanHair","Ash"),
}
KNOTS = {"Lina":(64,40,28),"Tessa":(84,66,56)}


def raster_head(stage, size, eye, depth=.138):
    return raster_skin(stage,size,lambda xyz: xyz[:,1].min() >= eye-depth and abs(xyz[:,0]).max() <= .108)


def raster_skin(stage, size, include, surfaces=("Skin", "HairRoots", "CrewSkin", "TankSkin")):
    """3D skin positions per texel for the selected triangles, including UV seams."""
    pos = np.full((size,size,3),np.nan,dtype=np.float32)
    for surface in surfaces:
        mesh = UsdGeom.Mesh.Get(stage,"/Athlete/"+surface)
        if not mesh: continue
        vertices = np.asarray(mesh.GetPointsAttr().Get())
        uv = np.array(UsdGeom.PrimvarsAPI(mesh).GetPrimvar("st").Get())*size-.5
        uv[:,1] = size-1-uv[:,1]
        triangles = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
        for tri in triangles:
            xyz = vertices[tri]
            if not include(xyz): continue
            st = uv[tri]
            x0,y0 = np.maximum(0,np.floor(st.min(0))-1).astype(int)
            x1,y1 = np.minimum(size,np.ceil(st.max(0))+2).astype(int)
            dx,dy = np.meshgrid(np.arange(x0,x1)-st[0,0],np.arange(y0,y1)-st[0,1])
            ab,ac = st[1]-st[0],st[2]-st[0]
            det = ab[0]*ac[1]-ab[1]*ac[0]
            if abs(det) < .00001: continue
            b = (dx*ac[1]-dy*ac[0])/det
            c = (dy*ab[0]-dx*ab[1])/det
            covered = (b>=-.0001)&(c>=-.0001)&(b+c<=1.0001)
            pos[y0:y1,x0:x1][covered] = xyz[0]+b[covered,None]*(xyz[1]-xyz[0])+c[covered,None]*(xyz[2]-xyz[0])
    return pos


def pad_islands(pixels, valid, radius):
    """Extend edge texels into the UV gutters sampled by texture filtering."""
    current = valid
    for _ in range(radius):
        expanded = current.copy()
        for axis,step in [(0,1),(1,1),(0,-1),(1,-1)]:
            src = np.roll(current,step,axis)
            fill = src & ~expanded
            pixels[fill] = np.roll(pixels,step,axis)[fill]
            expanded |= src
        current = expanded


def jaw_reflectance(stage, eye, center, output):
    """Temper the grazing reflection on the underside of the fitted jaw."""
    size = 1024
    xyz = raster_head(stage,size,eye,depth=.180)
    valid = np.isfinite(xyz[:,:,1])
    x,y,z = xyz[valid].T
    y = y-eye
    az = np.arctan2(abs(x),center-z)
    edge = np.interp(az,[0,.44,.80,1.07,1.39,1.7],
                        [-.102,-.100,-.092,-.078,-.060,-.054])
    underside = (1-smooth(edge-.012,edge+.015,y))*smooth(-.165,-.136,y)
    underside *= 1-smooth(1.39,1.77,az)
    # Use the same linear 0.27 coefficient as the rest of the body.
    # Both selectable necklines share this unwrap, including the chin seam.
    spec = np.full((size,size),.27,dtype=float)
    spec[valid] -= .237*underside
    # The chin and neck meet in space but sit apart in the texture. Extend
    # both borders so mip filtering cannot pick up a bright line in the gap.
    pad_islands(spec,valid,16)
    pixels = Image.fromarray(np.rint(spec*255).astype("uint8"))
    pixels.filter(ImageFilter.GaussianBlur(.8)).save(output,optimize=True)


def facial_pigment(name, pixels, x, y, az, roots):
    """Register original photographic detail to the six templates in bind space.

    Transfer only local contrast. A broad filter removes the source lighting,
    and animated eyelids, nostrils and the mouth opening keep their own edges.
    Landmarks in the source are measured in units of a 320 px portrait.
    """
    woman = PROFILES[name][0] in ("Woman","Mara","IconPlayer")
    darker = name in ("Mara","Zuri","Etta","Tessa","Lina","Nico","Tomas","Man","Ellis","Finn")
    sheet = Path(__file__).parent/"References"/"AthleteComplexions.jpg"
    with Image.open(sheet) as reference:
        w,h = reference.width//2,reference.height//2
        left,top = int(darker)*w,int(not woman)*h
        patch = reference.crop((left,top,left+w,top+h)).convert("RGB")
    # Vertical anchors: chin, lip line, subnasale, pupils, forehead.
    # Horizontal scale follows the mouth width, nasal wings and eye spacing.
    layout = {
        (True,False):  (163, [304,237,195,123,34], [44,44,24,52,52]),
        (True,True):   (162, [306,242,198,127,34], [43,43,25,53,53]),
        (False,False): (165, [306,229,185,118,33], [45,45,26,52,52]),
        (False,True):  (164, [307,236,188,117,34], [44,44,26,52,52]),
    }
    cx,source_y,source_width = layout[woman,darker]
    seam = -.062 if woman else -.072
    nose = -.039 if woman else -.046
    anchors = [-.094 if woman else -.104,seam,nose,0,.053]
    widths = np.array(source_width)/[.023,.023,.012 if woman else .013,.029 if woman else .031,.029 if woman else .031]
    px = (cx+x*np.interp(y,anchors,widths))*w/320
    py = np.interp(y,anchors,source_y)*h/320
    def sample(image):
        data = np.asarray(image,dtype=float)
        ix,iy = px.clip(0,w-2).astype(int),py.clip(0,h-2).astype(int)
        fx=(px.clip(0,w-2)-ix)[:,None];fy=(py.clip(0,h-2)-iy)[:,None]
        return ((data[iy,ix]*(1-fx)+data[iy,ix+1]*fx)*(1-fy)
                +(data[iy+1,ix]*(1-fx)+data[iy+1,ix+1]*fx)*fy)
    fitted_skin = pixels.copy()
    sharp = sample(patch)
    local = sample(patch.filter(ImageFilter.GaussianBlur(w*.019)))
    broad = sample(patch.filter(ImageFilter.GaussianBlur(w*.080)))
    mask = (1-smooth(.73,1.22,az))*(1-roots)*smooth(anchors[0],anchors[0]+.016,y)*(1-smooth(.040,.054,y))
    sockets = np.exp(-((abs(x)-.029)/.019)**4-((y-.006)/.018)**4)
    nostrils = np.exp(-((abs(x)-.010)/.007)**4-((y-nose)/.005)**2)
    lips = np.exp(-(x/.024)**6-((y-seam)/.010)**4)
    # A frontal plate runs out of parallax at the sides. Fade within the
    # cheek before the projection reaches the ear, brow or a hairline.
    mask *= (1-smooth(.038,.054,abs(x)))*(1-smooth(.73,1.0,az))
    mask *= 1-np.exp(-((abs(x)-.032)/.032)**4-((y-.015)/.014)**4)
    # The closed seam and nostrils are geometric occlusion, not pigmentation.
    protected = np.maximum.reduce([sockets,nostrils,lips])
    detail = np.clip((sharp-local)/(local+25),-.24,.24)
    variation = np.clip((local-broad)/(broad+25),-.12,.12)
    pixels *= 1+(detail*.41+variation*.23)*(mask*(1-protected))[:,None]
    # Transfer broad pigment variation separately from illumination. Normalize
    # chromaticity to cheek skin, so an existing complexion stays recognizable.
    cheek = np.asarray(patch.crop((int(.63*w),int(.49*h),int(.72*w),int(.57*h))),dtype=float)
    reference = np.median(cheek.reshape(-1,3),axis=0)
    chroma = (broad+4)/(reference+4)
    chroma /= (chroma @ np.array([.30,.59,.11]))[:,None]
    pixels *= 1 + np.clip(chroma-1,-.15,.15)*(mask*(1-protected)*.78)[:,None]
    # Keep soft occlusion in the nasal folds, below the lip and around the
    # orbit. Remove the broad left/right daylight gradient from the plate.
    local_luma = local @ np.array([.30,.59,.11])
    broad_luma = broad @ np.array([.30,.59,.11])
    local_value = np.clip(local_luma / np.maximum(1,broad_luma),.78,1.12)
    form = (1-smooth(.035,.050,abs(x)))*(1-smooth(.78,1.03,az))
    form *= (1-sockets)*(1-nostrils)*(1-lips)*smooth(anchors[0],anchors[0]+.019,y)
    form *= 1-smooth(.017,.031,y)
    pixels *= 1+((local_value-1)*form*.55)[:,None]
    # Restoring a little capillary warmth near the cheeks and nose is more
    # stable at playing distance than sharpening the high frequency map.
    flush = np.exp(-((abs(x)-.039)/.024)**2-((y+.025)/.020)**2)
    flush += .43*np.exp(-(x/.012)**2-((y-nose)/.012)**2)
    pixels *= 1+(flush*mask)[:,None]*[.025,-.014,-.016]
    # The portrait plate includes reflected court colour under the jaw.
    # Carry its luminance detail across the fitted skin, using the local
    # albedo for hue. Feather out before the blush or the vermilion border.
    luma = np.array([.30,.59,.11])
    value = (pixels@luma)/np.maximum(1,fitted_skin@luma)
    jaw = 1-smooth(-.066,-.029,y)
    amount = jaw*(1-lips)*(1-nostrils)
    pixels += (fitted_skin*value[:,None]-pixels)*amount[:,None]
    # Keep lip pigmentation related to the player's complexion and restore
    # fine vertical lines, without duplicating the photographed mouth shape.
    lip_detail = np.clip((sharp-local).mean(1),-14,14)
    neutral = pixels @ np.array([.30,.59,.11])
    pigment = neutral[:,None]*[1.18,.94,.90]+lip_detail[:,None]*.32
    pixels += (pigment-pixels)*(lips*mask*(.31 if woman else .46))[:,None]


# Sheer lip stain (red, green, blue multipliers), cheek colour and lid
# definition. Pigment modifies existing skin detail under the court lights.
COURT_MAKEUP = {
    "Woman": ((1.11,.91,1.04),.80,.74), "Mara": ((1.12,.90,1.12),.95,.84),
    "IconPlayer": ((1.10,.94,1.03),.77,.70), "Etta": ((1.12,.90,1.09),.85,.87),
    "Zuri": ((1.13,.91,1.13),.98,.82), "Lina": ((1.12,.93,1.02),.90,.69),
    "Bea": ((1.09,.91,1.06),.72,.76), "Sylvie": ((1.08,.94,1.03),.67,.61),
    "Tessa": ((1.13,.92,1.04),.87,.74), "Faye": ((1.11,.92,1.07),.81,.72),
}


def lip_coverage(x, y, skin):
    # Follow the vermilion boundary in the fitted albedo. This retains the
    # Cupid's bow and narrows naturally into the commissures during a smile.
    red = skin[:,0]-2*skin[:,1]+skin[:,2]
    outline = (1-smooth(.018,.025,abs(x)))*smooth(-.076,-.070,y)*(1-smooth(-.055,-.049,y))
    return smooth(18,54,red)*outline


def court_makeup(name, pixels, skin, x, y, az, roots):
    stain, blush, definition = COURT_MAKEUP[name]
    front = (1-smooth(1.12,1.49,az))*(1-roots)
    side = abs(x)
    # A feathered diagonal from the apple of the cheek toward the temple.
    cheek_y = -.031+.30*(side-.039)
    cheek = np.exp(-((side-.043)/.022)**2-((y-cheek_y)/.015)**2)*front
    pixels *= 1+(cheek*blush)[:,None]*[.056,-.026,.005]
    # A wash of warm taupe above the moving upper lid. The actual lashes
    # supply the sharp edge, so blinking cannot expose a second painted lash.
    arch = .006+.006*(1-np.minimum(1,((side-.030)/.020)**2))
    lid = np.exp(-((side-.033)/.016)**4-((y-arch)/.0050)**2)*front
    pixels *= 1+(lid*definition)[:,None]*[-.078,-.112,-.102]
    lips = lip_coverage(x,y,skin)*front
    pixels *= 1+lips[:,None]*(np.array(stain)-1)


def court_skin_roughness(stage, eye, center, players):
    # The women's rigs share one unwrap. Place a satin highlight on the lip
    # surface so the highlight moves with the light as the head turns.
    rough = np.array(Image.open(players/"SkinRoughness.png").convert("L"),dtype=float)
    size = len(rough)
    base = Image.open(players/"WomanSkin.jpg").convert("RGB").resize((size,size),Image.Resampling.LANCZOS)
    xyz = raster_head(stage,size,eye)
    valid = np.isfinite(xyz[:,:,1])
    x,y,z = xyz[valid].T
    az = np.arctan2(abs(x),center-z)
    lips = lip_coverage(x,y-eye,np.asarray(base,dtype=float)[valid])*(1-smooth(.65,1.05,az))
    rough[valid] -= 40*lips
    Image.fromarray(np.uint8(np.rint(rough).clip(0,255))).save(players/"WomanSkinRoughness.png",optimize=True)


def groom_undercoat(path):
    """Directional fibre colour and a feathered perimeter on the cap UV."""
    rng=np.random.default_rng(9217)
    w,h=1024,512
    y,x=np.indices((h,w))
    t=y/(h-1)
    phi=2*np.pi*x/w
    # USD v=1 falls on row zero, the perimeter of the fitted cap.
    phase=x+8*np.sin(2*phi+3*t)+3*np.sin(11*phi-4*t)+2*np.sin(25*phi+7*t)
    fine=7*np.sin(phase*1.55)+5*np.sin(phase*.81+2*t)
    broad=9*np.sin(phase*.22)+6*np.sin(phase*.091+np.cos(phi*4))
    value=np.uint8(np.clip(204+fine+broad+rng.normal(0,3,(h,w)),0,255))
    edge=(.035+.016*np.sin(phase*.13)+.009*np.sin(phase*.76)+.008*np.cos(phase*1.35))
    coverage=smooth(edge-.025,edge+.067,t)
    alpha=np.uint8(255*coverage)
    Image.fromarray(np.stack([value,value,value,alpha],axis=-1)).save(path,optimize=True)


def strand_ribbon(path):
    """A small mipmapped strip of tapered fibres shared by all hair cards."""
    rng=np.random.default_rng(19262)
    w,h=128,256
    im=Image.new("RGBA",(w,h))
    draw=ImageDraw.Draw(im)
    for _ in range(82):
        root=rng.uniform(1,w-1); tip=rng.uniform(.66,1)*h
        phase=rng.random()*2*np.pi; amplitude=rng.uniform(1.0,5.0)
        shade=int(rng.uniform(124,247))
        pts=[]
        for t in np.linspace(0,1,28):
            width=1-.55*t*t
            px=w*.5+(root-w*.5)*width+amplitude*np.sin(4*t+phase)
            pts.append((px,t*tip))
        draw.line(pts,fill=(shade,shade,shade,int(rng.uniform(140,255))),width=int(rng.integers(1,4)))
    im.save(path,optimize=True)


def bake_skin(name, base, xyz, eye, center, output):
    rgb, height, beard, freckles = LOOKS[name]
    valid = np.isfinite(xyz[:,:,1])
    x,y,z = xyz[valid].T
    y = y-eye
    az = np.arctan2(abs(x),-(z-center))
    # A peaked, softly irregular forehead turns into a triangular sideburn
    # in front of the ear, then drops behind the ear into the nape.
    border = np.interp(az,[0,.28,.57,.85,1.03,1.18,1.31,1.45,1.63,1.88,2.15,2.55,np.pi],
           [height-.004,height,height+.005,height+.003,height-.011,.019,-.022,-.009,.012,-.010,-.042,-.067,-.075])
    border += .0013*np.sin(az*45+x*14)+.0006*np.cos(az*137)
    roots = smooth(border-.004,border+.004,y)
    # The outer helix sits clear of the scalp, even on a close crop.
    roots *= 1-smooth(.065,.080,abs(x))*(1-smooth(-.003,.026,y))*smooth(1.34,1.53,az)*(1-smooth(1.95,2.23,az))
    rng = np.random.default_rng(6289+list(PROFILES).index(name))
    noise = rng.normal(0,1,len(x))
    grain = 1+.105*noise+.074*np.sin(az*265+y*400+.7*np.sin(y*158+az*11))
    undercoat = np.array(rgb)*grain[:,None]
    pixels = base[valid].astype(float)
    facial_pigment(name,pixels,x,y,az,roots)
    if name in COURT_MAKEUP:
        court_makeup(name,pixels,base[valid].astype(float),x,y,az,roots)
    elif PROFILES[name][0] in ("Man","Ilan","Nico"):
        # The diffuse map already contains a wide, baked socket shadow.
        # Ease it toward adjacent cheek skin so the moving lid supplies
        # its own shadow. Keep the narrow rim, pores and skin chroma.
        across = abs(x)-.0294
        below = -.006+.0025*np.minimum(1,(across/.015)**2)-y
        lower_lid = np.exp(-(across/.017)**4)*smooth(.001,.005,below)*(1-smooth(.011,.021,below))
        lower_lid *= (1-smooth(.72,1.08,az))*(1-roots)
        luminance = pixels @ np.array([.30,.59,.11])
        cheek = (abs(across)<.012)&(below>.016)&(below<.024)&(az<.80)
        target = .90*np.median(luminance[cheek])
        lift = np.clip((target-luminance)*.32,0,14)
        pixels *= (1+lower_lid*lift/np.maximum(1,luminance))[:,None]
    if name == "Luca":
        # The scalp shows through a shaved cut. Follicles make a gradual edge.
        forehead = (abs(x)<.036)&(y>.032)&(y<.05)&(az<.60)
        tone = np.median(pixels[forehead],axis=0)
        undercoat = .72*tone+.28*undercoat+noise[:,None]*3
    pixels += (undercoat-pixels)*roots[:,None]
    front = 1-smooth(1.2,1.55,az)
    if beard:
        jawline = (1-smooth(-.080,-.038,y+.016*np.cos(az*2)))*front
        lip = np.exp(-(x/.026)**2-((y+.057)/.008)**2)
        shadow = (jawline+lip*.82)*(1-smooth(-.119,-.137,y))
        # Preserve the lips, nostrils and the lighter zone under the lower lip.
        cutout = np.exp(-(x/.024)**4-((y+.072)/.010)**2)
        pixels -= ((.46+np.clip(noise,0,2)*.44)*np.clip(shadow-cutout,0,1)*beard)[:,None]*[61,55,47]
    across_nose = np.exp(-((y+.029)/.015)**2)*front
    speckle = (noise>1.48)*across_nose*freckles
    pixels -= speckle[:,None]*[66,74,72]
    adjusted = base.copy()
    adjusted[valid] = np.uint8(np.clip(pixels,0,255))
    # Pad the new scalp colour across unwrap boundaries before mip generation.
    # Only missing neighbours change. Texture outside the head stays original.
    pad_islands(adjusted,valid,4)
    Image.fromarray(adjusted).save(output/(f"Court{name}Skin.jpg"),quality=94,subsampling=0,optimize=True)


def hair_colour(source, target, rgb):
    im = Image.open(source).convert("RGBA")
    data = np.array(im)
    lum = data[:,:,:3] @ np.array([.26,.59,.15])
    values = lum[data[:,:,3]>170]
    black, mid, high = np.percentile(values,[4,55,96])
    pigment = np.array(rgb)
    for k in range(3):
        data[:,:,k] = np.interp(lum,[0,max(1,black),mid,high,255],
                    [3,pigment[k]*.42,pigment[k]*1.13,min(250,pigment[k]*1.62+22),250]).astype('uint8')
    out = Image.fromarray(data)
    if target.suffix==".jpg": out.convert("RGB").save(target,quality=89)
    else: out.save(target,optimize=True)


def undercoats(folder):
    rng=np.random.default_rng(87312)
    h,w=512,1024
    y,x=np.indices((h,w))
    phase=x+.8*np.sin(y*.028+x*.112)+2.6*np.sin(y*.012+x*.042)
    fibres=3.8*np.sin(phase*1.17)+5.4*np.sin(phase*.55)+7.1*np.sin(phase*.183)
    groups=8*np.sin(x*.065+y*.009)+4*np.cos(x*.12-y*.016)
    grain=rng.normal(0,2,(h,w))
    gold=np.array([105,78,51])+(fibres+groups+grain)[:,:,None]*[1,.88,.67]
    Image.fromarray(np.uint8(np.clip(gold,0,255))).save(folder/'FeatheredGold.jpg',quality=93)
    for name,pigment,sign in [('Ilan',(65,45,33),1),('Remy',(53,39,30),-1),
                              ('Anton',(56,46,38),1),('Ellis',(80,52,37),-1)]:
        # Long comb lines turn with the side part. Fine fibres break into
        # irregular segments in the cropped area around the ear and nape.
        v=y/h
        sweep=x+sign*(38*np.sin(np.pi*v)+12*v*np.sin(x/w*6.28))
        sweep+=1.7*np.sin(y*.018+x*.039)+.95*np.sin(y*.053+x*.058)
        fine=3.3*np.sin(sweep*2.03)+2.9*np.cos(sweep*1.09)
        tuft=4.6*np.cos(sweep*.19+np.sin(y*.015))+2.1*np.sin(sweep*.39)
        grain=rng.normal(0,1.8,(h,w))
        strand=np.array(pigment)+(fine+tuft+grain)[:,:,None]*[1,.84,.70]
        Image.fromarray(np.uint8(np.clip(strand,0,255))).save(folder/(name+'Sweep.jpg'),quality=93)
    # Mild overlapping, irregular coils retain contrast between the 3D wisps
    # even once the arena camera has reduced them to a handful of pixels.
    base=np.array([39,30,27])+rng.normal(0,3,(h,w,1))
    im=Image.fromarray(np.uint8(np.clip(base,0,255)));draw=ImageDraw.Draw(im)
    for _ in range(22000):
        px=rng.uniform(-10,w+10);py=rng.uniform(-10,h+10);r=rng.uniform(2,5.6)
        width=rng.uniform(.6,1.6);angle=rng.random()*6.28
        arc=np.linspace(angle,angle+rng.uniform(2.2,6.4),10)
        line=[(px+np.cos(a)*r*width,py+np.sin(a)*r) for a in arc]
        v=int(rng.uniform(23,57))
        draw.line(line,fill=(v+6,v-2,v-5),width=1)
    im.save(folder/'CroppedCoils.jpg',quality=93)


def eyes(source, target, pigment):
    # The two iris islands have independent positions in the eye texture.
    # Preserve the pupil, limbal ring, sclera and radial fibre contrast.
    base=np.array(Image.open(source).convert("RGB"),dtype=float)
    yy,xx=np.indices(base.shape[:2])
    for cx,cy in [(74.4,181.9),(180.7,77.5)]:
        r=np.hypot(xx-cx,yy-cy)
        mask=smooth(9.4,12.0,r)*(1-smooth(26.0,29.0,r))
        lum=base@np.array([.31,.55,.14])
        structure=np.clip(lum/44,.30,1.50)
        colour=structure[:,:,None]*np.array(pigment)
        base+=(colour-base)*mask[:,:,None]
        # Leave a little more sclera around each iris and catch the studio
        # light on its corneal surface at close range.
        sample = Image.fromarray(np.uint8(np.clip(base,0,255)))
        zoom = 1.055
        warped = np.array(sample.transform(sample.size,Image.Transform.AFFINE,
            (zoom,0,cx*(1-zoom),0,zoom,cy*(1-zoom)),Image.Resampling.BILINEAR))
        inside = 1-smooth(29,40,r)
        base += (warped-base)*inside[:,:,None]
        highlight = np.exp(-((xx-cx+5.8)/1.6)**2-((yy-cy+7.8)/1.9)**2)
        base += (210-base)*highlight[:,:,None]*.37
        # In daylight the pupil contracts. Sample the adjacent iris fibres
        # into the outer pupil while retaining the original limbal ring.
        dilation = 1+.34*(1-smooth(6,16,r))
        sx=np.rint(cx+(xx-cx)*dilation).astype(int).clip(0,base.shape[1]-1)
        sy=np.rint(cy+(yy-cy)*dilation).astype(int).clip(0,base.shape[0]-1)
        base += (base[sy,sx]-base)*(1-smooth(12,16,r))[:,:,None]
        sclera=smooth(25,30,r)*(1-smooth(65,76,r))
        upper=1-smooth(-25,12,yy-cy)
        base *= 1-(sclera*(.044+.105*upper))[:,:,None]
    Image.fromarray(np.uint8(np.clip(base,0,255))).save(target,quality=92)


def tour_court_complexion(model, source, target):
    """Match facial midtones to each player's own neck and bake local shading masks."""
    stage = Usd.Stage.Open(str(model))
    rig = UsdSkel.Skeleton.Get(stage, "/Athlete/Rig")
    joints = {key.split("/")[-1]:np.asarray(bind)[3,:3] for key,bind in
              zip(rig.GetJointsAttr().Get(),rig.GetBindTransformsAttr().Get())}
    base = np.array(Image.open(source).convert("RGB"))
    eye_y = joints["eyeR"][1]
    center = joints["head"][2]

    def coordinates(size):
        xyz = raster_head(stage,size,eye_y,depth=.210)
        valid = np.isfinite(xyz[:,:,1])
        x,y,z = xyz[valid].T
        return valid, np.abs(x), eye_y-y, np.arctan2(abs(x),center-z)

    valid, x, below, angle = coordinates(len(base))
    pixels = base[valid].astype(float)
    cheek = (x>.027)&(x<.057)&(below>.016)&(below<.047)&(angle<.91)
    neck = (x<.052)&(below>.143)&(below<.186)&(angle<1.48)
    forehead = (x<.034)&(below>-.039)&(below<-.024)&(angle<.65)
    jaw = (x>.022)&(below>.075)&(below<.103)&(angle<1.20)
    neck_color = np.median(pixels[neck],axis=0)

    # The forehead and chin carry different colour casts in the source
    # scans. Match each region to its own neck while retaining darker jaw
    # contours, warm cheeks and small variations such as freckles.
    def correction(region, offset):
        return np.clip(neck_color+offset-np.median(pixels[region],axis=0),-27,16)

    forehead_delta = correction(forehead,[1,-2,-3])
    cheek_delta = correction(cheek,[1,-3,-3])
    jaw_delta = correction(jaw,[-12,-13,-12])
    delta = np.stack([np.interp(below,[-.033,.032,.088],
                                [forehead_delta[c],cheek_delta[c],jaw_delta[c]])
                      for c in range(3)],axis=1)
    face = smooth(-.063,-.036,below)*(1-smooth(.089,.134,below))*(1-smooth(.93,1.56,angle))
    lip = np.exp(-(x/.025)**4-((below-.065)/.013)**4)
    eye = np.exp(-((x-.031)/.020)**4-(below/.014)**4)
    weight = face*(1-.90*np.maximum(lip,eye))
    # Compress broad painted highlights before the renderer adds its own.
    luma = np.array([.26,.63,.11])
    flare = np.maximum(0,(pixels-neck_color)@luma-11)
    pixels += weight[:,None]*(.84*delta-.36*flare[:,None])
    # Correct low-chroma green/gray patches along the lower cheek without
    # filling in their shadows. Compare the red/green separation at equal
    # brightness to the player's own neck.
    relative_light = np.clip((pixels@luma)/(neck_color@luma),.60,1.10)
    red_green = (neck_color[0]-neck_color[1])*relative_light
    cast = np.clip(red_green-(pixels[:,0]-pixels[:,1])-4,0,24)
    pixels += (weight*cast)[:,None]*[.54,-.42,.13]
    base[valid] = np.uint8(np.rint(pixels).clip(0,255))
    pad_islands(base,valid,4)
    Image.fromarray(base).save(target,quality=94,subsampling=0,optimize=True)

    if model.stem[5:] not in COURT_MAKEUP:
        return

    bake_skin_zones(stage, eye_y, center, target.with_name(model.stem+"SkinZones.png"))


def bake_skin_zones(stage, eye_y, center, output):
    xyz = raster_head(stage, 512, eye_y, depth=.210)
    valid = np.isfinite(xyz[:, :, 1])
    x, y, z = xyz[valid].T
    x = np.abs(x)
    below = eye_y - y
    angle = np.arctan2(x, center-z)
    zones = np.zeros((*valid.shape,3),dtype=np.uint8)
    cheeks = np.exp(-((x-.049)/.022)**2-((below-.036)/.024)**2)*(1-smooth(.86,1.21,angle))
    ears = np.exp(-((x-.076)/.016)**2-((below-.018)/.039)**2)*smooth(1.22,1.56,angle)*(1-smooth(1.94,2.35,angle))
    bridge = .26*np.exp(-(x/.029)**2-((below-.027)/.016)**2)*(1-smooth(.60,1.0,angle))
    visor = (1-smooth(.010,.055,below))*smooth(-.073,-.047,below)*(1-smooth(.79,1.46,angle))
    glare = np.exp(-((below-.028)/.057)**2)*(1-smooth(.92,1.49,angle))
    zones[valid] = np.uint8(np.rint(255*np.stack([np.minimum(1,cheeks+.82*ears+bridge),visor,glare],axis=1)))
    pad_islands(zones,valid,5)
    Image.fromarray(zones).save(output, optimize=True)


def expression_complexion(name, model, source, target):
    """Lightly grade the fitted skin, using the current landmarks and pores."""
    stage = Usd.Stage.Open(str(model))
    rig = UsdSkel.Skeleton.Get(stage, "/Athlete/Rig")
    joints = {str(key).rsplit("/", 1)[-1]: np.asarray(pose)[3, :3] for key, pose in
              zip(rig.GetJointsAttr().Get(), rig.GetBindTransformsAttr().Get())}
    base = np.array(Image.open(source).convert("RGB"))
    eye_x, eye_y, _ = joints["eyeR"]
    xyz = raster_head(stage, len(base), eye_y, depth=.125)
    valid = np.isfinite(xyz[:, :, 1])
    x, y, z = xyz[valid].T
    angle = np.arctan2(abs(x), joints["head"][2]-z)
    front = 1-smooth(.87, 1.26, angle)
    woman = name in COURT_MAKEUP
    pixels = base[valid].astype(float)

    # Carry a touch of warmth across the cheek, with a soft transition
    # below the eyes. Keep the narrow lash edge and the original skin tone.
    across, below = abs(x)-abs(eye_x), eye_y-y
    cheek = np.exp(-((abs(x)-.042)/.024)**2-((below-.029)/.023)**2)
    pixels *= 1+(cheek*front)[:, None]*([.032, .004, -.009] if woman else [.022, .009, .003])
    orbital = np.exp(-(across/.016)**4)*smooth(.004, .009, below)*(1-smooth(.018, .030, below))
    color = pixels @ np.array([.30, .59, .11])
    adjacent = (abs(across)<.018) & (below>.025) & (below<.042) & (angle<.85)
    if adjacent.any():
        gleam = np.clip((.94*np.median(color[adjacent])-color)*.22, 0, 10)
        pixels *= 1+(gleam*orbital*front/np.maximum(1, color))[:, None]
    # A soft lip tint keeps the skin transition visible in both open and
    # closed smiles. The lip outline comes from the original texture.
    lips = lip_coverage(x, y-eye_y, base[valid])*front
    if woman:
        soft = (pixels @ np.array([.30, .59, .11]))[:, None]*np.array([1.12, .98, .95])
        pixels += (soft-pixels)*(lips*.21)[:, None]

    result = base.copy()
    result[valid] = np.uint8(np.clip(np.rint(pixels), 0, 255))
    pad_islands(result, valid, 3)
    Image.fromarray(result).save(target, quality=94, subsampling=0, optimize=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("templates",type=Path)
    parser.add_argument("players",type=Path)
    parser.add_argument("--expression-output", type=Path,
                        help="Refine existing skin maps from finished player meshes into this directory.")
    parser.add_argument("--court-output", type=Path,
                        help="Grade the finished tour skin maps and bake women's exertion and lighting masks.")
    args = parser.parse_args()
    if args.court_output:
        if args.court_output.resolve() == args.players.resolve():
            parser.error("Use a separate directory for court output.")
        args.court_output.mkdir(parents=True, exist_ok=True)
        for name in PROFILES:
            filename = f"Court{name}Skin.jpg"
            tour_court_complexion(args.templates/f"Court{name}.usdz",args.players/filename,
                                 args.court_output/filename)
        return
    if args.expression_output:
        args.expression_output.mkdir(parents=True, exist_ok=True)
        for name in PROFILES:
            filename = f"Court{name}Skin.jpg"
            expression_complexion(name, args.templates/f"Court{name}.usdz",
                                  args.players/filename, args.expression_output/filename)
        for tone, pigment in IRIS_PIGMENTS.items():
            eyes(args.players/"AthleteEyes.jpg", args.expression_output/(tone+"Eyes.jpg"), pigment)
        return
    for template in dict.fromkeys(p[0] for p in PROFILES.values()):
        body = "Woman" if template in ("Woman","Mara","IconPlayer") else "Man"
        base = np.array(Image.open(args.players/(body+"Skin.jpg")).convert("RGB"))
        stage = Usd.Stage.Open(str(args.templates/f"Court{template}.usdz"))
        rig = UsdSkel.Skeleton.Get(stage,"/Athlete/Rig")
        anchors = {str(k).split("/")[-1]:np.asarray(v)[3,:3] for k,v in zip(rig.GetJointsAttr().Get(),rig.GetBindTransformsAttr().Get())}
        eye, center = anchors["eyeR"][1],anchors["head"][2]
        if template == "Woman":
            court_skin_roughness(stage,eye,center,args.players)
        if template in ("Man","Woman"):
            jaw_reflectance(stage,eye,center,args.players/(template+"SkinSpecular.png"))
        xyz = raster_head(stage,len(base),eye)
        for name,profile in PROFILES.items():
            if profile[0]==template: bake_skin(name,base,xyz,eye,center,args.players)
    groom_undercoat(args.players/"GroomUndercoat.png")
    strand_ribbon(args.players/"GroomFibres.png")
    undercoats(args.players)
    for tone,rgb in IRIS_PIGMENTS.items():
        eyes(args.players/"AthleteEyes.jpg",args.players/(tone+"Eyes.jpg"),rgb)
    for name,(source,variant) in STRANDS.items():
        hair_colour(args.players/(source+".png"),args.players/(variant+"Strands.png"),LOOKS[name][0])
    for name,rgb in KNOTS.items():
        hair_colour(args.players/"MaraKnot.jpg",args.players/(name+"Knot.jpg"),rgb)
    for name,variant in [("Faye","AuburnWaves"),("Emil","WheatWaves")]:
        hair_colour(args.players/"IconWaves.png",args.players/(variant+".png"),LOOKS[name][0])


if __name__=="__main__":
    main()
