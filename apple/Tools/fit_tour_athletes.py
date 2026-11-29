"""Finish the six authored court rigs. Optionally write to a separate player directory.

Run after build_athletes, build_icon_player and build_tour_players. The source
meshes stay in bind space; grip, eye, ankle and racket contact anchors stay put.
"""
import argparse
import ast
import json
from math import atan2, cos, exp, sin, tau
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from build_athletes import Part, Vertex, array, fmt, sculpt_mesh, vector
from layered_hair import icon_layers, strand_texture

WOMEN = {"Woman", "Mara", "IconPlayer"}
MODELS = ("Woman", "Mara", "IconPlayer", "Man", "Ilan", "Nico")
BODY = {"Skin", "TankSkin", "CrewSkin", "Tank", "TankBinding", "Shirt", "SidePanel",
        "Shorts", "Liner", "Skort", "Sleeves", "SleeveEdge", "Collar", "CollarEdge"}
TOP = {"Shirt", "SidePanel", "Tank", "TankBinding"}
IDENTITY = ((1,0,0,0),(0,1,0,0),(0,0,1,0),(0,0,0,1))


def smooth(low, high, x):
    u = max(0, min(1, (x-low)/(high-low)))
    return u*u*(3-2*u)


def fit_body(point, who):
    x, y, z = point
    female = who in WOMEN
    delta = y - (1.085 if female else 1.185)
    # The bind-pose arms are outside this envelope. Apply the same small,
    # smooth taper to the underlying skin and every overlapping garment.
    midriff = smooth(-0.25,-0.025,delta)*(1-smooth(0.025,0.245,delta))
    hips = exp(-((delta+0.20)/0.12)**2)
    torso = 1-smooth(0.20,0.34,abs(x))
    trim = (0.30 if female else 0.115)*midriff + (0.075 if female else 0.055)*hips*(1-midriff)
    scale = 1 - trim*torso
    return (x*scale,y,0.012+(z-0.012)*scale)


def trim_limbs(point, segments):
    # Cross sections narrow about their own bone, so the sockets, knees and
    # garment borders still meet. The tapered ends keep joints fully rounded.
    x,y,z = point
    side = -1 if x<0 else 1
    for start,end,radius,strength in segments:
        if not end[1]<y<start[1]: continue
        fraction = (y-start[1])/(end[1]-start[1])
        cx = side*(start[0]+(end[0]-start[0])*fraction)
        cz = start[2]+(end[2]-start[2])*fraction
        gap = ((x-cx)**2+(z-cz)**2)**0.5
        scale = strength*sin(fraction*tau/2)**2*(1-smooth(radius,radius*1.32,gap))
        x -= (x-cx)*scale
        z -= (z-cz)*scale
    return (x,y,z)


def dress_hair(point, who):
    x,y,z = point
    if who == "IconPlayer":
        # The icon has a swept fringe and overlapping waves around the jaw.
        # Fit those waves below the part and turn one side toward the ear.
        depth = 1-smooth(1.38,1.615,y)
        angle = atan2(x,-(z+0.035))
        wave = (0.011*sin((1.59-y)*44+2.1*angle)
                +0.003*sin((1.59-y)*71-3.2*angle))*depth
        tuck = smooth(0.030,0.080,x)*smooth(1.345,1.45,y)*(1-smooth(1.53,1.60,y))
        end = (1-smooth(1.37,1.48,y))*smooth(0.020,0.075,abs(x))
        fringe = (1-smooth(-0.155,-0.113,z))*smooth(1.53,1.58,y)
        return (x*(1-0.075*end)+sin(angle)*wave-0.008*tuck,
                y+0.013*tuck+0.009*end*sin(4*angle+0.3)-0.007*fringe,
                z-cos(angle)*wave+0.029*tuck+0.017*fringe-0.009*end)
    if who == "Woman":
        tail = smooth(0.02,0.092,z)*(1-smooth(1.47,1.565,y))
        length = max(0,min(1,(1.52-y)/0.205))
        bend = tail*length
        return (x*(1-0.17*tail)+bend*(0.018+0.006*sin(4.8*length+z*23)),
                y-0.013*tail,z+bend*(0.014+0.004*sin(44*y+x*58)))
    if who == "Mara":
        return point
    crest = smooth(1.692,1.805,y)
    if who == "Man":
        fringe = crest*(1-smooth(-0.09,-0.005,z))
        return (x-0.009*fringe,y-0.008*crest+0.011*fringe,z-0.006*fringe)
    if who == "Ilan":
        return (x+0.021*crest,y+0.009*crest*(1-smooth(-0.03,0.05,x)),z+0.005*crest)
    # A tapered curl silhouette with slightly uneven tips across the crown.
    taper = 1-smooth(1.665,1.755,y)
    rear = smooth(-0.025,0.050,z)
    return (x*(1-0.09*taper),y+taper*(0.012+0.009*rear)+crest*(0.006*cos(92*x)+0.004*sin(110*z)),
            z-0.009*taper*rear+0.004*crest)


def row(text, name):
    return re.search(r'(?<=\b'+name+r' = )\[.*?\]',text)


def matrix(m):
    return '('+', '.join('('+', '.join(map(fmt,r))+')' for r in m)+')'


def subset_mesh(source, faces):
    kept = sorted(set(faces))
    remap = {old:new for new,old in enumerate(kept)}
    def replace(key,items):
        nonlocal source
        r = row(source,key)
        source = source[:r.start()]+array(items)+source[r.end():]
    for key in ["points","normals","st"]:
        values = ast.literal_eval(row(source,key)[0])
        replace(key,(vector(values[i]) for i in kept))
    replace("faceVertexIndices",(str(remap[i]) for i in faces))
    replace("faceVertexCounts",["3"]*(len(faces)//3))
    for key,show in [("jointIndices",str),("jointWeights",fmt)]:
        values = ast.literal_eval(row(source,key)[0])
        replace(key,(show(values[i*4+k]) for i in kept for k in range(4)))
    return source


def swept_scalp(source):
    """Keep Mara's swept-back scalp cards and replace the separate ponytail."""
    points = ast.literal_eval(row(source,"points")[0])
    faces = ast.literal_eval(row(source,"faceVertexIndices")[0])
    adjacent = [set() for _ in points]
    for a,b,c in zip(faces[::3],faces[1::3],faces[2::3]):
        adjacent[a].update((b,c))
        adjacent[b].update((a,c))
        adjacent[c].update((a,b))
    remaining = set(range(len(points)))
    remove = set()
    while remaining:
        pending = [remaining.pop()]
        island = set(pending)
        while pending:
            more = adjacent[pending.pop()] & remaining
            remaining -= more
            island.update(more)
            pending.extend(more)
        depths = [points[i][2] for i in island]
        if min(depths)>0.032 and max(depths)>0.098:
            remove.update(island)
    return subset_mesh(source,[i for i in faces if i not in remove])


def wrapped_bun(names):
    bun = Part("Knot")
    def strand(i,j):
        a,latitude = tau*(i%48)/48,tau*(j/24-0.5)/2
        c = cos(latitude)
        coil = 1+0.037*cos(10*a+3.6*sin(latitude))*c*c
        x = -0.003+0.038*coil*c*cos(a)
        y = 1.598+0.036*coil*sin(latitude)-0.006*cos(a)*c
        z = 0.088+0.034*coil*c*sin(a)
        away = smooth(0.057,0.105,z)
        return Vertex((-10*x,10*(y-0.88),-10*z),(i/48,j/24),
                      {"head":1-away,"tailBase":away*0.64,"tailTip":away*0.36})
    for i in range(48):
        for j in range(24):
            bun.add([strand(i,j),strand(i,j+1),strand(i+1,j+1),strand(i+1,j)])
    return bun.usd(names)


def knot_texture(path):
    width,height = 512,256
    pixels = bytearray()
    for row_number in range(height):
        v = row_number/height
        for column in range(width):
            u = column/width
            strand = u+0.12*sin(tau*v)+0.015*sin(tau*(3*v+u))
            fibre = 0.50+0.22*cos(tau*107*strand)+0.16*cos(tau*(167*strand+v))+0.09*sin(tau*49*strand)
            lock = 0.82+0.18*cos(tau*(9*strand+0.16*sin(tau*v)))
            pixels.extend(int(lock*(low+amplitude*fibre)) for low,amplitude in ((28,61),(17,40),(12,29)))
    with TemporaryDirectory() as folder:
        ppm = Path(folder)/"knot.ppm"
        ppm.write_bytes(f"P6\n{width} {height}\n255\n".encode()+pixels)
        subprocess.run(["sips","-s","format","jpeg",ppm,"--out",path],check=True,stdout=subprocess.DEVNULL)


def skin_arrays(source, indices, weights):
    for name,items in [('jointIndices',map(str,indices)),('jointWeights',map(fmt,weights))]:
        r = row(source,name)
        source = source[:r.start()]+array(items)+source[r.end():]
    return source


def finish(text, who):
    joints = ast.literal_eval(row(text,'joints')[0])
    if any('/seam' in j for j in joints):
        raise ValueError("Input already has fitted garment joints")
    bind = ast.literal_eval(row(text,'bindTransforms')[0])
    rest = list(ast.literal_eval(row(text,'restTransforms')[0]))
    bind = list(bind)
    lookup = {name.split("/")[-1]:i for i,name in enumerate(joints)}
    at = lambda name: bind[lookup[name]][3][:3]
    bones = [(at("upperArmR"),at("forearmR"),0.066,0.064),
             (at("thighR"),at("shinR"),0.104,0.067 if who in WOMEN else 0.053)]
    def moved(matrix,position):
        return (*matrix[:3],(*position,1))
    def control(name,position,parent="root"):
        idx = len(joints)
        joints.append(parent+"/"+name)
        bind.append(moved(IDENTITY,position))
        # These parent bind axes are identity in all six authored rigs.
        origin = bind[joints.index(parent)][3][:3]
        rest.append(moved(IDENTITY,[v-p for v,p in zip(position,origin)]))
        return idx
    if who in {"Woman","Mara"}:
        tip = (0.003,1.466,0.100) if who=="Woman" else (0.001,1.557,0.096)
        for name,position in [("tailBase",(0,1.596,0.062)),("tailTip",tip)]:
            i = lookup[name]
            bind[i] = moved(bind[i],position)
            rest[i] = bind[i]

    rings_by_height = {}
    def skirt(source):
        points = ast.literal_eval(row(source,"points")[0])
        indices = ast.literal_eval(row(source,"jointIndices")[0])
        weights = ast.literal_eval(row(source,"jointWeights")[0])
        rings = {}
        for i,point in enumerate(points):
            rings.setdefault(point[1],[]).append(i)
        for tier,y in enumerate(sorted(rings,reverse=True)[4:]):
            ring = rings[y]
            center = sum(points[i][2] for i in ring)/len(ring)
            ring.sort(key=lambda i:atan2(points[i][0],center-points[i][2])%tau)
            if len(ring)!=64: raise ValueError("Expected the authored 64-column skort")
            guides = [control(f"drape{tier}_{j//4}",points[ring[j]]) for j in range(0,64,4)]
            rings_by_height[y] = (center,[(atan2(points[ring[j]][0],center-points[ring[j]][2])%tau,guides[j//4]) for j in range(0,64,4)])
            for j,i in enumerate(ring):
                t = (j%4)/4
                indices[4*i:4*i+4] = [guides[j//4],guides[(j//4+1)%len(guides)],0,0]
                weights[4*i:4*i+4] = [1-t,t,0,0]
        return skin_arrays(source,indices,weights)

    # Each seam control is local to the original skinning bone. At zero wind
    # it therefore reproduces that bone's exact deformation, even in a lunge.
    seams = {}
    def seam(parent, part):
        key = (parent,part)
        if key not in seams:
            seams[key] = len(joints)
            joints.append(joints[parent]+'/seam'+part)
            bind.append(bind[parent])
            rest.append(IDENTITY)
        return seams[key]

    extra_meshes = []
    def mesh(match):
        part, source = match[1], match[0]
        if part == 'Hair':
            if who == "Mara": source = swept_scalp(source)
            source = sculpt_mesh(source,lambda p:dress_hair(p,who))
            if who == "IconPlayer":
                # The bob falls from each temple and the nape. A ponytail
                # pivot behind the skull pulls both cheek pieces sideways.
                points = ast.literal_eval(row(source,"points")[0])
                indices = ast.literal_eval(row(source,"jointIndices")[0])
                weights = ast.literal_eval(row(source,"jointWeights")[0])
                pins = [control("lock"+name,anchor,"root/head") for name,anchor in [
                    ("L",(-0.067,1.565,-0.049)),("R",(0.067,1.565,-0.049)),("N",(0,1.54,0.03))]]
                for i,(x,y,z) in enumerate(points):
                    ids,ws = indices[4*i:4*i+4],weights[4*i:4*i+4]
                    free = sum(w for j,w in zip(ids,ws) if j in (lookup["tailBase"],lookup["tailTip"]))
                    if free < 0.001: continue
                    crown = sum(w for j,w in zip(ids,ws) if j==lookup["crown"])
                    nape = smooth(-0.005,0.074,z)*(1-smooth(0.043,0.10,abs(x)))
                    indices[4*i:4*i+4] = [lookup["head"],lookup["crown"],pins[int(x>=0)],pins[2]]
                    weights[4*i:4*i+4] = [1-crown-free,crown,free*(1-nape),free*nape]
                names = [path.split("/")[-1] for path in joints]
                influences = [{names[j]:w for j,w in zip(indices[i:i+4],weights[i:i+4]) if w>0}
                              for i in range(0,len(weights),4)]
                extra_meshes.append(icon_layers(points,influences,names))
                return skin_arrays(source,indices,weights)
            if who not in {"Mara","Woman"}:
                return source
            # The ends of both tied styles used to inherit rib-cage rotation.
            # A player looking over one shoulder must take the whole tail along.
            points = ast.literal_eval(row(source,"points")[0])
            indices = ast.literal_eval(row(source,"jointIndices")[0])
            weights = ast.literal_eval(row(source,"jointWeights")[0])
            for i,(x,y,z) in enumerate(points):
                entries = {}
                for j,w in zip(indices[4*i:4*i+4],weights[4*i:4*i+4]):
                    if w <= 0: continue
                    if j == lookup["chest"]: j = lookup["tailTip"]
                    entries[j] = entries.get(j,0)+w
                if who=="Woman":
                    free = max(1-entries.get(lookup["head"],0),
                               smooth(0.044,0.074,z)*(1-smooth(1.565,1.595,y)))
                    end = 1-smooth(1.399,1.484,y)
                    entries = {lookup["head"]:1-free,lookup["tailBase"]:free*(1-end),
                               lookup["tailTip"]:free*end}
                crest = entries.get(lookup["head"],0)*0.70*smooth(1.59,1.652,y)
                if crest > 0:
                    entries[lookup["head"]] -= crest
                    entries[lookup["crown"]] = crest
                values = sorted(entries.items(),key=lambda entry:-entry[1])
                values += [(0,0)]*(4-len(values))
                indices[4*i:4*i+4] = [j for j,_ in values]
                weights[4*i:4*i+4] = [w for _,w in values]
            return skin_arrays(source,indices,weights)
        if part not in BODY:
            return source
        def shape(point):
            fit = fit_body(point,who)
            if part=="Skort":
                x,y,z = fit
                drop = 1-smooth(at("thighR")[1]-0.13,at("thighR")[1]+0.04,y)
                return (x*(1-0.083*drop),y,z*(1-0.038*drop))
            return trim_limbs(fit,bones)
        source = sculpt_mesh(source,shape)
        if part == "Skin" and who in {"Man","Nico"}:
            # A short cut exposes dark roots between the crown cards in a gust.
            # Share the actual scalp surface so a separate cap cannot lift off.
            points = ast.literal_eval(row(source,"points")[0])
            faces = ast.literal_eval(row(source,"faceVertexIndices")[0])
            crown = max(p[1] for p in points)-0.051
            skin,roots = [],[]
            for tri in zip(faces[::3],faces[1::3],faces[2::3]):
                group = roots if min(points[i][1] for i in tri)>crown else skin
                group.extend(tri)
            extra_meshes.append(subset_mesh(source,roots).replace('"Skin"','"HairRoots"').replace('/Looks/Skin>','/Looks/HairRoots>'))
            return subset_mesh(source,skin)
        if part=="Skort":
            return skirt(source)
        if part not in TOP | {'Shorts'}:
            return source
        points = ast.literal_eval(row(source,'points')[0])
        indices = ast.literal_eval(row(source,'jointIndices')[0])
        weights = ast.literal_eval(row(source,'jointWeights')[0])
        low = min(p[1] for p in points)
        # Side panels and binding share vertices with the shirt and tank.
        # Use one anatomical height, independent of the material subset.
        if part in TOP:
            low = 0.875 if who in WOMEN else 0.975
        for i,(x,y,z) in enumerate(points):
            if part in TOP:
                loose = 0.68*(1-smooth(0.01,0.165,y-low))
            else:
                loose = 0.46*(1-smooth(0.025,0.19,y-low))
            if loose < 0.002:
                continue
            # Blend adjacent fabric panels smoothly around the circumference.
            # Anchored upper edges carry the original bone influences.
            right = smooth(-0.065,0.065,x)
            region = 'Top' if part in TOP else 'Hem'
            base = [(parent,w) for parent,w in zip(indices[4*i:4*i+4],weights[4*i:4*i+4]) if w>0]
            # Preserve every parent influence. Assign spare slots to the
            # strongest blends so a flexed thigh keeps its bind-space fit.
            options = [(1-loose,None),(loose*(1-right),'L'),(loose*right,'R')]
            options = sorted(((f,k) for f,k in options if f>0.00001),key=lambda pair:-pair[0])
            slots = [1]*len(base)
            for _ in range(4-len(base)):
                candidates = [(weight*options[slots[n]][0],n) for n,(_,weight) in enumerate(base)
                              if slots[n]<len(options)]
                if not candidates: break
                slots[max(candidates)[1]] += 1
            entries = []
            for (parent,w),count in zip(base,slots):
                chosen = options[:count]
                total = sum(f for f,_ in chosen)
                for fraction,label in chosen:
                    j = parent if label is None else seam(parent,region+label)
                    entries.append((w*fraction/total,j))
            entries.sort(reverse=True)
            entries += [(0,0)]*(4-len(entries))
            indices[4*i:4*i+4] = [j for _,j in entries]
            weights[4*i:4*i+4] = [w for w,_ in entries]
        return skin_arrays(source,indices,weights)

    def lining(match):
        source = match[0]
        points = ast.literal_eval(row(source,"points")[0])
        ids = ast.literal_eval(row(source,"jointIndices")[0])
        weights = ast.literal_eval(row(source,"jointWeights")[0])
        hip = at("thighR")[1]
        levels = sorted(rings_by_height)
        for i,(x,y,z) in enumerate(points):
            # Sew the outer face of the undershorts to the inside of the
            # skirt. The leg openings and inner thighs keep their own bones.
            u = smooth(hip-0.135,hip-0.043,y)
            edge = max(smooth(0.048,0.111,abs(x)),smooth(0.029,0.075,abs(z+0.016)))
            amount = u*edge
            if amount<0.001: continue
            upper = next((j for j,level in enumerate(levels) if level>=y),len(levels)-1)
            lower = max(0,upper-1)
            fraction = max(0,min(1,(y-levels[lower])/max(0.0001,levels[upper]-levels[lower])))
            influences = {j:w*(1-amount) for j,w in zip(ids[4*i:4*i+4],weights[4*i:4*i+4]) if w>0}
            for level,share in [(levels[lower],1-fraction),(levels[upper],fraction)]:
                center,angles = rings_by_height[level]
                angle = atan2(x,center-z)%tau
                hi = next((k for k,(az,_) in enumerate(angles) if az>angle),0)
                az,l = angles[hi-1]
                bz,r = angles[hi]
                t = (angle-az)%tau/((bz-az)%tau)
                for bone,w in [(l,1-t),(r,t)]:
                    influences[bone] = influences.get(bone,0)+w*share*amount
            parts = sorted(influences.items(),key=lambda v:-v[1])[:4]
            total = sum(w for _,w in parts)
            parts += [(0,0)]*(4-len(parts))
            ids[4*i:4*i+4] = [j for j,_ in parts]
            weights[4*i:4*i+4] = [w/total for _,w in parts]
        def compression_fit(point):
            x,y,z = point
            upper = smooth(hip-0.13,hip+0.027,y)
            # Pull the liner toward each leg below the fork and toward the
            # pelvis above it. Its outer waistband sits inside the skirt.
            center = at("thighR")[0]*(1 if x>=0 else -1)*(1-upper)*smooth(0,0.055,abs(x))
            fit = 0.88-0.15*upper
            return (center+(x-center)*fit,y,-0.026+(z+0.026)*fit)
        return sculpt_mesh(skin_arrays(source,ids,weights),compression_fit)

    text = re.sub(r'    def Mesh "(\w+)" .*?\n    }',mesh,text,flags=re.S)
    text = re.sub(r'    def Mesh "Liner" .*?\n    }',lining,text,flags=re.S)
    if extra_meshes:
        template,material = ("Hair","Waves") if who=="IconPlayer" else ("Skin","HairRoots")
        looks = re.search(r'        def Material "'+template+r'".*?\n        }',text,re.S).group()
        text = text.replace(looks,looks+"\n"+looks.replace(template,material),1)
        at_end = text.rfind("}")
        text = text[:at_end]+"\n".join(extra_meshes)+"\n"+text[at_end:]
    if who in {"Mara","Woman"}:
        # A small woven elastic shows where the free hair is fastened.
        tie = Part("HairTie")
        def band(i,j):
            a,b = tau*(i%24)/24,tau*(j%8)/8
            radius = 0.0156+0.0031*cos(b)
            x = radius*cos(a)
            y = 1.594+0.49*radius*sin(a)-0.87*0.0031*sin(b)
            z = 0.063+0.87*radius*sin(a)+0.49*0.0031*sin(b)
            return Vertex((-10*x,10*(y-0.88),-10*z),(i/24,j/8),{"head":1.0})
        for i in range(24):
            for j in range(8):
                tie.add([band(i,j),band(i+1,j),band(i+1,j+1),band(i,j+1)])
        looks = re.search(r'        def Material "Wristband".*?\n        }',text,re.S).group()
        text = text.replace(looks,looks+"\n"+looks.replace("Wristband","HairTie"),1)
        at_end = text.rfind("}")
        names = [path.split("/")[-1] for path in joints]
        extra = tie.usd(names)
        if who=="Mara":
            extra += wrapped_bun(names)
            text = text.replace(looks,looks+"\n"+looks.replace("Wristband","Knot"),1)
            at_end = text.rfind("}")
        text = text[:at_end]+extra+"\n"+text[at_end:]
    for name,value in [('joints',json.dumps(joints)),('restTransforms',array(map(matrix,rest))),
                       ('bindTransforms',array(map(matrix,bind)))]:
        r=row(text,name); text=text[:r.start()]+value+text[r.end():]
    return text


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source',type=Path)
    parser.add_argument('output',type=Path,nargs='?',help="Defaults to the source directory")
    args=parser.parse_args()
    output = args.output or args.source
    output.mkdir(parents=True,exist_ok=True)
    # Finish the entire roster before replacing any of the original meshes.
    with TemporaryDirectory(dir=output) as staging:
        ready = Path(staging)
        knot_texture(ready/"MaraKnot.jpg")
        strand_texture(ready/"IconWaves.png")
        for who in MODELS:
            name = f'Court{who}.usdz'
            with TemporaryDirectory() as folder:
                src = Path(folder)/'athlete.usda'
                subprocess.run(['usdcat',args.source/name,'-o',src],check=True)
                src.write_text(finish(src.read_text(),who))
                subprocess.run(['usdcat',src,'-o',Path(folder)/'athlete.usdc'],check=True)
                subprocess.run(['usdzip',name,'athlete.usdc'],cwd=folder,check=True)
                (ready/name).write_bytes((Path(folder)/name).read_bytes())
        for asset in ready.iterdir():
            asset.replace(output/asset.name)


if __name__ == '__main__':
    main()
