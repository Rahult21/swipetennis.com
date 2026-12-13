"""Fit Sara's swept hair to the frontal scalp and bake a tapered, head-bound hairline."""

import argparse
import ast
import math
import random
import re
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from PIL import Image, ImageDraw


def ramp(x, lo, hi):
    t = np.clip((x-lo)/(hi-lo),0,1)
    return t*t*(3-2*t)


def fall(x, center, radius):
    return ramp(1-np.abs(x-center)/radius,0,1)


def edge(a):
    side = np.abs(a)
    return (1.738-.064*ramp(side,.32,1.49)+.003*np.sin(4.6*a)-.003*np.cos(2.8*a)
            -.015*ramp(side,.78,1.34)+.012*ramp(side,1.43,1.68))


def fit_front(p):
    # Match the bind-space crown fit used on the imported locks.
    x,y,z = p.T.copy()
    crown = fall(y,1.85,.106)
    y += (-.016+.004*np.sin(38*x+12*z))*crown
    z += .006*crown
    fringe = fall(z,-.145,.055)*fall(y,1.707,.051)
    temple = fall(np.abs(x),.092,.065)*fall(y,1.777,.083)
    fore = fall(z,-.139,.078)*fall(y,1.771,.064)
    part = fall(x,-.017,.045)*fall(y,1.758,.046)
    return np.column_stack((x*(1-.087*temple),y+.008*fringe-.009*temple,z+.009*fore*(1-.65*part)))


def attr(mesh,key):
    return np.array(ast.literal_eval(re.search(' '+key+r' = (\[.*?\])',mesh).group(1)))


def write_attrs(mesh, updates):
    for key, array in updates.items():
        values = array.tolist()
        if values and isinstance(values[0],list):
            values = list(map(tuple,values))
        mesh = re.sub(' '+key+r' = \[.*?\]',lambda _: ' '+key+' = '+str(values),mesh,count=1)
    return mesh


def scalp_sampler(skin):
    # Project the actual head's horizontal rings into a small radial lookup.
    # The sheet follows the forehead and turns behind both temples.
    head = attr(skin,'points')[:29568].reshape(154,192,3)
    angles = np.linspace(-1.80,1.80,241)
    levels = np.linspace(1.605,1.782,145)
    rings_y, rings_r = [], []
    for ring in head[40:148]:
        x,y,z = ring.T
        a = np.arctan2(x,-(z+.035))
        rings_y.append(np.interp(angles,a,y,period=2*np.pi))
        rings_r.append(np.interp(angles,a,np.hypot(x,z+.035),period=2*np.pi))
    table = np.array([np.interp(levels,y,r) for y,r in zip(np.array(rings_y).T,np.array(rings_r).T)])
    def sample(a,y):
        h = np.clip((a-angles[0])/(angles[1]-angles[0]),0,len(angles)-1.00001)
        v = np.clip((y-levels[0])/(levels[1]-levels[0]),0,len(levels)-1.00001)
        i,j = h.astype(int),v.astype(int)
        dh,dv = h-i,v-j
        return ((1-dh)*((1-dv)*table[i,j]+dv*table[i,j+1])
                +dh*((1-dv)*table[i+1,j]+dv*table[i+1,j+1]))
    return sample


def scalp_sheet(sample,head_joint):
    a,d = np.meshgrid(np.linspace(-1.72,1.72,157),np.linspace(-.62,2.38,31))
    def point(a,d):
        y = edge(a)+.016*d
        r = sample(a,y)+.00055+.004*ramp(d,.18,1.65)
        return np.stack((r*np.sin(a),y,-.035-r*np.cos(a)),axis=-1)
    p = point(a,d)
    n = np.cross(point(a,d+.002)-point(a,d-.002),point(a+.002,d)-point(a-.002,d))
    n /= np.linalg.norm(n,axis=-1,keepdims=True)
    v = np.arange(a.size).reshape(a.shape)
    tl,tr,bl,br = (x.ravel() for x in (v[:-1,:-1],v[:-1,1:],v[1:,:-1],v[1:,1:]))
    triangles = np.vstack([np.column_stack([tl,bl,tr]),np.column_stack([tr,bl,br])])
    return {'points':p.reshape(-1,3),'normals':n.reshape(-1,3),
            'primvars:st':np.column_stack(((a.ravel()+1.72)/3.44,(8+512*(d.ravel()+.62)/5.20)/528)),
            'faceVertexCounts':np.full(len(triangles),3),'faceVertexIndices':triangles.ravel(),
            'primvars:skel:jointIndices':np.tile([head_joint,0,0,0],a.size),
            'primvars:skel:jointWeights':np.tile([1.,0.,0.,0.],a.size),
            'extent':np.array([p.min(axis=(0,1)),p.max(axis=(0,1))])}


def fit_roots(mesh,sample):
    p = attr(mesh,'points')
    n = attr(mesh,'normals')
    uv = attr(mesh,'primvars:st')
    ids = attr(mesh,'primvars:skel:jointIndices').reshape(-1,4)
    weights = attr(mesh,'primvars:skel:jointWeights').reshape(-1,4)
    tris = attr(mesh,'faceVertexIndices').reshape(-1,3)
    q = fit_front(p)
    a = np.arctan2(q[:,0],-(q[:,2]+.035))
    depth = (q[:,1]-edge(a))/.016
    frontal = 1-ramp(np.abs(a),1.48,1.72)
    r = np.hypot(q[:,0],q[:,2]+.035)
    seat = np.maximum(0,r-sample(a,q[:,1])-.00070)
    seat *= (1-ramp(depth,.30,1.90))*frontal
    # Leave interior vertices on their original side of the head. Draw the
    # flared low ends inward so oblique views see rooted hairs, not loops.
    p[:,0] -= np.sin(a)*seat
    p[:,2] += np.cos(a)*seat
    blend = .72*frontal*(1-ramp(depth,.4,1.65))*ramp(seat,.001,.012)
    radial = np.column_stack((np.sin(a),np.full_like(a,.15),-np.cos(a)))
    changed = blend>0
    n[changed] = n[changed]*(1-blend[changed,None])+radial[changed]*blend[changed,None]
    n[changed] /= np.maximum(1e-8,np.linalg.norm(n[changed],axis=1,keepdims=True))
    cut = depth-.18+5*ramp(np.abs(a),1.48,1.72)
    cut[np.abs(a)>=1.72] = 1
    kept = tris[np.all(cut[tris]>=0,axis=1)].tolist()
    crossing = tris[(np.min(cut[tris],axis=1)<0)&(np.max(cut[tris],axis=1)>=0)]
    # The runtime drops the former cap by its original UV pitch. Clipped
    # fragments lose that signature and would poke through the finished locks.
    crossing = crossing[np.abs(np.ptp(uv[crossing,0],axis=1)-.0078125) >= .000001]
    added = [[],[],[],[],[]]
    cache = {}
    for tri in crossing:
        polygon = []
        for start,end in zip(tri,np.roll(tri,-1)):
            if cut[start]>=0:
                polygon.append(int(start))
            if (cut[start]<0)==(cut[end]<0):
                continue
            key = tuple(sorted((start,end)))
            if key not in cache:
                t = cut[start]/(cut[start]-cut[end])
                cache[key] = len(p)+len(added[0])
                for dest,data in zip(added[:3],(p,n,uv)):
                    dest.append(data[start]*(1-t)+data[end]*t)
                influence = {}
                for v,f in [(start,1-t),(end,t)]:
                    for j,w in zip(ids[v],weights[v]):
                        influence[j] = influence.get(j,0)+w*f
                pairs = sorted(influence.items(),key=lambda pair:-pair[1])[:4]
                pairs.extend([(0,0)]*(4-len(pairs)))
                added[3].append([j for j,_ in pairs])
                total = sum(w for _,w in pairs)
                added[4].append([w/total for _,w in pairs])
            polygon.append(cache[key])
        kept.extend((polygon[0],polygon[i],polygon[i+1]) for i in range(1,len(polygon)-1))
    pos,norm,st,bind,amount = [np.vstack((old,new)) for old,new in zip((p,n,uv,ids,weights),added)]
    # A cut between a low and a high row can still bridge well in front
    # of the curved temple. Seat the interpolated points in fitted space.
    fitted = fit_front(pos)
    angle = np.arctan2(fitted[:,0],-(fitted[:,2]+.035))
    depth = (fitted[:,1]-edge(angle))/.016
    mask = (1-ramp(np.abs(angle),1.53,1.76))*(1-ramp(depth,1.60,3.12))
    radius = np.hypot(fitted[:,0],fitted[:,2]+.035)
    limit = sample(angle,fitted[:,1])-.0018+.004*ramp(depth,1.38,2.55)
    pull = np.maximum(radius-limit,0)*mask
    changed = pull>.00001
    target = fitted[changed].copy()
    target[:,0] -= np.sin(angle[changed])*pull[changed]
    target[:,2] += np.cos(angle[changed])*pull[changed]
    for _ in range(3):
        pos[changed] += target-fit_front(pos[changed])
    faces = np.asarray(kept)
    return {'points':pos,'normals':norm,'primvars:st':st,'primvars:skel:jointIndices':bind.ravel(),
            'primvars:skel:jointWeights':amount.ravel(),'faceVertexCounts':np.full(len(faces),3),
            'faceVertexIndices':faces.ravel()}


def fibre_map(path):
    rng = random.Random(4817)
    width,height = 3072,512
    y,x = np.mgrid[:height,:width]
    u = (x+.5)/width
    d = 4.58-5.20*(y+.5)/height
    def contour(x):
        return .034*np.sin(2*np.pi*3.1*x+.6)+.018*np.sin(2*np.pi*9.6*x)+.009*np.sin(2*np.pi*23.3*x+.8)
    fade = ramp(u,0,.028)*ramp(1-u,0,.028)
    guide = d-contour(u)
    # Build the dense crown and the root bed in one coordinate system.
    # Nearby ribbon surfaces therefore sample the same swept pigment.
    angle = 3.44*u-1.72
    track = angle+(.048*d+.006*d*d)*np.tanh(2.4*(angle+.14))+.010*np.sin(4*angle+.8*d)
    pigment_rng = np.random.default_rng(829)
    def streak(freq):
        knots = np.linspace(-3,3,round(6*freq))
        return np.interp(track,knots,pigment_rng.uniform(-1,1,len(knots)))
    pigment = 5.8*streak(17)+3.8*streak(79)+4.3*streak(265)+2.8*streak(709)
    lift = 3.8*ramp(d,.65,3.8)
    image = np.zeros((height,width,4),dtype=np.uint8)
    for channel,(base,gain) in enumerate([(46,1.0),(35,.85),(31,.76)]):
        image[:,:,channel] = np.uint8(base+gain*(pigment+lift))
    base = ramp(guide,.11,1.65)**1.35
    image[:,:,3] = np.uint8(255*base*fade)
    canvas = Image.fromarray(image)
    # Stratifying the lateral roots removes clusters caused by independent
    # random positions, while depth, curvature, thickness and tint still vary.
    for i in range(9400):
        baby = i<2200
        count = 2200 if baby else 7200
        index = i if baby else i-2200
        start = .003+.994*(index+rng.random())/count
        a = start*3.44-1.72
        root = (rng.triangular(-.62,.52,.025) if baby else rng.triangular(-.33,1.40,.59))+contour(start)
        length = rng.uniform(.20,.59) if baby else rng.uniform(.52,1.32)
        flow = math.tanh(2.4*(a+.14))
        sweep = (-.014*flow+rng.uniform(-.0028,.0028))*width*length
        curl = rng.uniform(-.0024,.0024)*width*(1.25 if baby else 1)
        t = np.linspace(0,1,13)
        rx = start*width+sweep*t+curl*np.sin(np.pi*t)
        ry = (4.58-root-t*length)*height/5.20
        dx,dy = np.gradient(rx),np.gradient(ry)
        scale = rng.uniform(.32,.67)*(.75 if baby else 1)
        thickness = scale*np.sin(np.pi*(.018+.965*t))**.62/np.hypot(dx,dy)
        vx,vy = -dy*thickness,dx*thickness
        lo = np.floor([min(rx-vx)-2,min(ry-vy)-2]).astype(int)
        hi = np.ceil([max(rx+vx)+2,max(ry+vy)+2]).astype(int)
        scale_aa = 3
        patch = Image.new('RGBA',tuple((hi-lo)*scale_aa))
        outline = np.concatenate([np.column_stack([rx-vx,ry-vy]),np.column_stack([rx+vx,ry+vy])[::-1]])
        tone = rng.uniform(-5,10)+(6 if baby else 0)
        color = tuple(int(v+tone*k) for v,k in [(47,1),(36,.85),(32,.76)])
        alpha = rng.uniform(.30,.59) if baby else rng.uniform(.54,.82)
        alpha *= float(ramp(start,0,.028)*ramp(1-start,0,.028))
        ImageDraw.Draw(patch).polygon([tuple(p) for p in (outline-lo)*scale_aa],fill=(*color,int(255*alpha)))
        canvas.alpha_composite(patch.resize(tuple(hi-lo),Image.Resampling.LANCZOS),tuple(lo))
    # Normalize the local average across about 4 mm of scalp. Preserve each
    # strand's tapered profile and let the coverage increase with root depth.
    pixels = np.array(canvas)
    alpha = pixels[:,:,3].astype(np.float32)/255
    window = 43
    pad = np.pad(alpha,((0,0),(window//2,window//2)),mode='edge')
    sums = np.pad(np.cumsum(pad,axis=1,dtype=np.float64),((0,0),(1,0)))
    average = (sums[:,window:]-sums[:,:-window])/window
    density = ramp(guide,-.52,1.65)**1.20*fade
    thinner = alpha*density/np.maximum(average,.0001)
    fuller = 1-(1-alpha)*(1-density)/np.maximum(1-average,.0001)
    adjusted = np.where(average>density,thinner,fuller)
    # At the very edge only individual hairs introduce pigment.
    sparse = np.minimum(adjusted,alpha)
    adjusted = sparse+ramp(guide,.04,.39)*(adjusted-sparse)
    pixels[:,:,3] = np.uint8(255*np.clip(adjusted,0,1))
    canvas = Image.fromarray(pixels)
    # A repeated sampler can blend the dark crown into the bare forehead at
    # lower mip levels. Keep an empty border below the tips and extend the crown above.
    padded = Image.new('RGBA',(width,height+16))
    padded.paste(canvas,(0,8))
    padded.paste(canvas.crop((0,0,width,1)).resize((width,8)),(0,0))
    padded.save(path)


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument('source',type=Path)
    args.add_argument('output',type=Path)
    opts = args.parse_args()
    if opts.source.resolve()==opts.output.resolve(): args.error('Supply distinct source and output paths')
    with TemporaryDirectory() as tmp:
        folder = Path(tmp)
        with ZipFile(opts.source) as package:
            layer = next(p for p in package.namelist() if p.endswith('.usdc'))
            atlas = next(p for p in package.namelist() if p.endswith('SaraAtlas.png'))
            package.extract(atlas,folder)
        subprocess.run(['usdcat',str(opts.source.resolve()),'-o','groom.usda'],cwd=folder,check=True)
        file = folder/'groom.usda'
        scene = file.read_text()
        if 'def Mesh "SaraHairline"' in scene: raise ValueError('Source already contains the new hairline')
        match = re.search(r'    def Mesh "SaraHair".*?\n    \}',scene,re.S)
        hair = match.group()
        skin = re.search(r'    def Mesh "SaraSkin".*?\n    \}',scene,re.S).group()
        scalp = scalp_sampler(skin)
        joints = [j.split('/')[-1] for j in attr(scene,'joints')]
        strip = write_attrs(hair,scalp_sheet(scalp,joints.index('head')))
        strip = strip.replace('"SaraHair"','"SaraHairline"').replace('/Looks/Hair>','/Looks/Hairline>')
        scene = scene[:match.start()]+write_attrs(hair,fit_roots(hair,scalp))+'\n\n'+strip+scene[match.end():]
        material = re.search(r'        def Material "Hair".*?\n        \}',scene,re.S)
        extra = material.group().replace('"Hair"','"Hairline"').replace('/Looks/Hair/','/Looks/Hairline/')
        extra = extra.replace(atlas,'0/SaraHairline.png').replace('float inputs:roughness = 0.46',
            'float inputs:roughness = 0.77\n                float inputs:opacity.connect = </Athlete/Looks/Hairline/Albedo.outputs:a>')
        extra = extra.replace('token inputs:sourceColorSpace', 'token inputs:wrapS = "clamp"\n                token inputs:wrapT = "clamp"\n                token inputs:sourceColorSpace')
        extra = extra.replace('color3f outputs:rgb','float outputs:a\n                color3f outputs:rgb')
        file.write_text(scene[:material.end()]+'\n\n'+extra+scene[material.end():])
        fibre_map(folder/'0/SaraHairline.png')
        subprocess.run(['usdcat','groom.usda','-o',layer],cwd=folder,check=True)
        subprocess.run(['usdzip',str(opts.output.resolve()),layer,atlas,'0/SaraHairline.png'],cwd=folder,check=True)


if __name__=='__main__':
    main()
