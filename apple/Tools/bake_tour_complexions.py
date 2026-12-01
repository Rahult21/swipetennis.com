"""Bake each adult player's hairline and complexion onto the fitted skin UVs.

Run after sculpt_tour_roster.py with the same two directories. Pillow, numpy
and usd-core are required. All source colour and strand detail comes from the
existing CC0 character textures. No reference-video pixels enter these maps.
"""
import argparse
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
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
# Original strand maps have different UV layouts. Regrade luminance and retain
# the source transparency, strand shadows and flyaway detail on each layout.
STRANDS = {
    "Sylvie":("WomanHair","Honey"),
    "Finn":("NicoHair","Copper"),"Faye":("IconPlayerHair","Auburn"),
    "Tessa":("WomanHair","Ash"),
}
KNOTS = {"Lina":(64,40,28),"Tessa":(84,66,56)}


def raster_head(stage, size, eye):
    """3D skin positions per texel of the head island, including its UV seams."""
    pos = np.full((size,size,3),np.nan,dtype=np.float32)
    for surface in ("Skin","HairRoots"):
        mesh = UsdGeom.Mesh.Get(stage,"/Athlete/"+surface)
        if not mesh: continue
        vertices = np.asarray(mesh.GetPointsAttr().Get())
        uv = np.array(UsdGeom.PrimvarsAPI(mesh).GetPrimvar("st").Get())*size-.5
        uv[:,1] = size-1-uv[:,1]
        triangles = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
        for tri in triangles:
            xyz = vertices[tri]
            if xyz[:,1].min() < eye-.138 or abs(xyz[:,0]).max() > .108: continue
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
    current = valid
    for _ in range(4):
        expanded = current.copy()
        for axis,step in [(0,1),(1,1),(0,-1),(1,-1)]:
            src = np.roll(current,step,axis)
            fill = src & ~expanded
            adjusted[fill] = np.roll(adjusted,step,axis)[fill]
            expanded |= src
        current = expanded
    Image.fromarray(adjusted).save(output/(f"Court{name}Skin.jpg"),quality=89,subsampling=1,optimize=True)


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
        zoom = 1.13
        warped = np.array(sample.transform(sample.size,Image.Transform.AFFINE,
            (zoom,0,cx*(1-zoom),0,zoom,cy*(1-zoom)),Image.Resampling.BILINEAR))
        inside = 1-smooth(29,40,r)
        base += (warped-base)*inside[:,:,None]
        highlight = np.exp(-((xx-cx+5.8)/1.6)**2-((yy-cy+7.8)/1.9)**2)
        base += (224-base)*highlight[:,:,None]*.72
    Image.fromarray(np.uint8(np.clip(base,0,255))).save(target,quality=92)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("templates",type=Path)
    parser.add_argument("players",type=Path)
    args = parser.parse_args()
    for template in dict.fromkeys(p[0] for p in PROFILES.values()):
        body = "Woman" if template in ("Woman","Mara","IconPlayer") else "Man"
        base = np.array(Image.open(args.players/(body+"Skin.jpg")).convert("RGB"))
        stage = Usd.Stage.Open(str(args.templates/f"Court{template}.usdz"))
        rig = UsdSkel.Skeleton.Get(stage,"/Athlete/Rig")
        anchors = {str(k).split("/")[-1]:np.asarray(v)[3,:3] for k,v in zip(rig.GetJointsAttr().Get(),rig.GetBindTransformsAttr().Get())}
        eye, center = anchors["eyeR"][1],anchors["head"][2]
        xyz = raster_head(stage,len(base),eye)
        for name,profile in PROFILES.items():
            if profile[0]==template: bake_skin(name,base,xyz,eye,center,args.players)
    undercoats(args.players)
    for tone,rgb in [("Hazel",(91,79,48)),("Steel",(74,87,96)),("Moss",(67,81,64)),("Umber",(58,44,36))]:
        eyes(args.players/"AthleteEyes.jpg",args.players/(tone+"Eyes.jpg"),rgb)
    for name,(source,variant) in STRANDS.items():
        hair_colour(args.players/(source+".png"),args.players/(variant+"Strands.png"),LOOKS[name][0])
    for name,rgb in KNOTS.items():
        hair_colour(args.players/"MaraKnot.jpg",args.players/(name+"Knot.jpg"),rgb)
    for name,variant in [("Faye","AuburnWaves"),("Emil","WheatWaves")]:
        hair_colour(args.players/"IconWaves.png",args.players/(variant+".png"),LOOKS[name][0])


if __name__=="__main__":
    main()
