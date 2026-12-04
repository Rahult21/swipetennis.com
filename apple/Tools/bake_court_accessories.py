"""Fit optional locker-room accessories to the finished roster's skinned meshes."""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from PIL import Image
from pxr import Gf, Sdf, Usd, UsdGeom, UsdShade, UsdSkel, UsdUtils, Vt

from tour_finishing import horizontal_section, smooth
from tour_hair import GROOM, Scalp, Surface, unit


def satin_bow(stage, anchors, ids):
    scalp = Scalp(stage, anchors)
    temple, _ = scalp.sample(anchors["head"]+[.105,.087,-.034])
    hair = UsdGeom.Mesh.Get(stage, "/Athlete/GroomBase")
    hairline = np.asarray(hair.GetPointsAttr().Get())
    nearby = hairline[np.linalg.norm(hairline[:,1:]-temple[1:],axis=1)<.035]
    if len(nearby):
        temple[0] = max(temple[0],nearby[:,0].max())
    satin = bow_surface(temple+[.007,.009,-.009])
    satin.write(stage,"SatinBow",ids)


def bow_surface(center, front=-1):
    satin = Surface()
    # The pin sits at the temple. Taper the two folded loops into the knot
    # and put both ribbons in front of the hair as they hang.
    outward = unit([.39,.13,.91*front])
    across = unit(np.cross(outward,[0,1,0]))
    up = unit(np.cross(across,outward))
    for side in (-1,1):
        t = np.linspace(0,1,17)
        loop_points = [center + side*.054*np.sin(np.pi*u)*across
                       + (.009+.011*side)*np.sin(np.pi*u)*up
                       + .010*np.sin(2*np.pi*u)*outward for u in t]
        widths = [.007+.033*np.sin(np.pi*u)**.77 for u in t]
        satin.lock(loop_points,[up]*len(t),widths,[{"head":1}]*len(t),.011)
        ribbon = [center+side*(.006+.033*u)*across-(.006+(.052+.016*side)*u)*up
                  + (.006+.005*np.sin(4*np.pi*u))*outward for u in t]
        satin.lock(ribbon,[across]*len(t),[.014+.010*u for u in t],[{"head":1}]*len(t),.002)
    satin.tube([center-.012*up,center,center+.012*up],
               [.004,.009,.004],[{"head":1}]*3,10)
    return satin


def tennis_jewelry(stage, anchors, ids):
    neck = anchors["neck"]
    meshes = [UsdGeom.Mesh.Get(stage,"/Athlete/"+part) for part in ("Shirt","Tank","Skin","TankSkin","CrewSkin")]
    chain_surface(neck,meshes).write(stage,"TennisJewelry",ids)


def chain_surface(neck, meshes, front=-1):
    height = neck[1]-.065
    chain = Surface()
    angle = np.linspace(0,2*np.pi,89)
    path = []
    for t in angle:
        x = .079*np.sin(t)
        y = height+.113*(1-np.cos(t))/2
        z = neck[2]+front*.052*np.cos(t)
        if np.cos(t)>0:
            # Fit the front drape outside the skin and the available tops.
            candidates = []
            for mesh in meshes:
                section = horizontal_section(mesh,y)
                near = section[np.abs(section[:,0]-x)<.014]
                if len(near):
                    candidates.append((front*near[:,2]).max())
            if candidates:
                z = front*max(front*z,max(candidates)+.0035)
        path.append(np.array([x,y,z]))
    joints = [{"chest": .82+.18*np.cos(t)**2, "neck": .18-.18*np.cos(t)**2} for t in angle]
    chain.tube(path,[.00135]*len(path),joints,6)
    charm = path[0]+[0,-.017,.004*front]
    outline = [charm+[.009*np.sin(t),.014*np.cos(t),0] for t in angle[::2]]
    chain.tube(outline,[.0017]*len(outline),[{"chest":1}]*len(outline),6)
    chain.tube([charm+[0,-.015,0],charm+[0,-.028,0]],[.0019,.0022],[{"chest":1}]*2)
    for y in (-.006,0,.006):
        chain.tube([charm+[-.007,y,0],charm+[.007,y,0]],[.00065]*2,[{"chest":1}]*2,4)
    for x in (-.003,0,.003):
        chain.tube([charm+[x,-.010,0],charm+[x,.010,0]],[.00065]*2,[{"chest":1}]*2,4)
    return chain


def striped_socks(stage, anchors, ids, length, material):
    skin = UsdGeom.Mesh.Get(stage,"/Athlete/Skin")
    socks = UsdGeom.Mesh.Get(stage,"/Athlete/Sock")
    sock_surface(anchors,(skin,socks),length).write(stage,material,ids)


def sock_surface(anchors, meshes, length, left=-1):
    surface = Surface()
    angles = np.arange(32)*2*np.pi/32
    rays = np.stack([np.cos(angles),-np.sin(angles)],axis=1)
    projected = rays @ rays.T
    for side, sign in (("L",left),("R",-left)):
        ankle = anchors["foot"+side][1]
        knee = anchors["shin"+side][1]
        bottom = ankle+.063
        top = bottom+(knee-bottom)*length
        rings = []
        for t in np.r_[np.linspace(0,.9,22),.94,.98,1.0]:
            height = bottom+(top-bottom)*t
            section = np.concatenate([horizontal_section(mesh,height) for mesh in meshes])
            xy = section[section[:,0]*sign>0][:,[0,2]]
            if len(xy) < 3:
                raise ValueError(f"Missing {side} leg section at {height:.3f} m.")
            center = (xy.min(axis=0)+xy.max(axis=0))/2
            # Circumscribe the actual leg section instead of scaling a generic sock.
            support = ((xy-center) @ rays.T).max(axis=0)+.0035+.0015*smooth(.94,1,t)
            radius = np.min(np.where(projected>.001,support/np.maximum(.001,projected),np.inf),axis=1)
            foot = 1-smooth(ankle+.049,ankle+.127,height)
            weights = {"shin"+side:1-foot,"foot"+side:foot}
            rings.append([([x,height,z],[ray[0],0,ray[1]],(j/32,t),weights)
                          for j,(ray,(x,z)) in enumerate(zip(rays,center+rays*radius[:,None]))])
        surface.rings(rings)
    return surface



def attach(stage, rig, name, surface, ids):
    root = rig.GetPath().GetParentPath()
    mesh = UsdGeom.Mesh.Define(stage,root.AppendChild(name))
    points = np.asarray(surface.p,dtype="f")
    mesh.CreatePointsAttr(Vt.Vec3fArray.FromNumpy(points))
    mesh.CreateNormalsAttr(Vt.Vec3fArray.FromNumpy(np.asarray(surface.n,dtype="f")))
    mesh.SetNormalsInterpolation(UsdGeom.Tokens.vertex)
    mesh.CreateExtentAttr([Gf.Vec3f(*points.min(axis=0).tolist()),Gf.Vec3f(*points.max(axis=0).tolist())])
    mesh.CreateSubdivisionSchemeAttr(UsdGeom.Tokens.none)
    mesh.CreateFaceVertexCountsAttr(Vt.IntArray.FromNumpy(np.full(len(surface.faces),3,dtype="i")))
    mesh.CreateFaceVertexIndicesAttr(Vt.IntArray.FromNumpy(np.asarray(surface.faces,dtype="i").ravel()))
    UsdGeom.PrimvarsAPI(mesh).CreatePrimvar("st",Sdf.ValueTypeNames.TexCoord2fArray,
        UsdGeom.Tokens.vertex).Set(Vt.Vec2fArray.FromNumpy(np.asarray(surface.uv,dtype="f")))
    bind = UsdSkel.BindingAPI.Apply(mesh.GetPrim())
    bind.CreateGeomBindTransformAttr(Gf.Matrix4d(1))
    joints = np.zeros((len(points),4),dtype="i")
    weights = np.zeros(joints.shape,dtype="f")
    for i, influences in enumerate(surface.bones):
        for k,(key, amount) in enumerate(influences.items()):
            joints[i,k], weights[i,k] = ids[key], amount
    bind.CreateJointIndicesPrimvar(False,4).Set(Vt.IntArray.FromNumpy(joints.ravel()))
    bind.CreateJointWeightsPrimvar(False,4).Set(Vt.FloatArray.FromNumpy(weights.ravel()))
    material = UsdShade.Material.Define(stage,root.AppendPath("Looks/"+name))
    shader = UsdShade.Shader.Define(stage,material.GetPath().AppendChild("Preview"))
    shader.CreateIdAttr("UsdPreviewSurface")
    shader.CreateInput("diffuseColor",Sdf.ValueTypeNames.Color3f).Set(Gf.Vec3f(.8,.8,.8))
    material.CreateSurfaceOutput().ConnectToSource(shader.ConnectableAPI(),"surface")
    UsdShade.MaterialBindingAPI.Apply(mesh.GetPrim()).Bind(material)


def native_headwear(stage, rig, ids, crown, height, front):
    # Sample the silhouette at the actual hairline so the wrap clears the groom.
    section = horizontal_section(crown,height)
    mid = (section.max(axis=0)+section.min(axis=0))/2
    rx,_,rz = (section.max(axis=0)-section.min(axis=0))/2+[.009,0,.010]
    band = Surface()
    angles = np.linspace(-np.pi,np.pi,65)
    rows = [[(mid+[rx*np.sin(t),offset+.008*np.cos(t),rz*front*np.cos(t)],
              unit([np.sin(t),0,front*np.cos(t)]),((t+np.pi)/(2*np.pi),v/4),{"head":1})
             for t in angles] for v,offset in enumerate(np.linspace(-.014,.014,5))]
    band.rings(rows,False)
    attach(stage,rig,"Headband",band,ids)
    brim = Surface()
    rows = []
    for t in np.linspace(-1.34,1.34,49):
        span = (np.cos(t)-np.cos(1.38))/(1-np.cos(1.38))
        rows.append([(mid+[rx*np.sin(t)*(1+.14*v),.008*np.cos(t)-.012-.019*v*v-under,
                           front*(rz*np.cos(t)+.069*span*v)],
                      unit([.12*np.sin(t),1 if under < .002 else -1,front*.13*v]),
                      ((t+1.34)/2.68,v),{"head":1})
                     for v,under in ((0,0),(.42,0),(.85,0),(1,.0006),(1,.0027),(.82,.0031),(0,.0031))])
    brim.rings(rows,False)
    attach(stage,rig,"Visor",brim,ids)
    attach(stage,rig,"SatinBow",bow_surface(mid+[rx+.006,.017,front*.048],front),ids)


def native_wristbands(anchors, skin):
    surface = Surface()
    points = np.asarray(skin.GetPointsAttr().Get())
    for side in ("L","R"):
        wrist, elbow = anchors["hand"+side], anchors["forearm"+side]
        axis = unit(elbow-wrist)
        cross = unit(np.cross(axis,[0,0,1]))
        depth = np.cross(axis,cross)
        distance = (points-wrist)@axis
        local = points[(distance>.025)&(distance<.085)&(np.linalg.norm(points-wrist,axis=1)<.15)]-wrist
        x,z = local@cross,local@depth
        center = (x.min()+x.max())/2*cross+(z.min()+z.max())/2*depth
        rx,rz = (x.max()-x.min())/2+.003,(z.max()-z.min())/2+.003
        rows = []
        for v,t in enumerate(np.linspace(.044,.085,5)):
            rows.append([(wrist+axis*t+center+rx*np.cos(a)*cross+rz*np.sin(a)*depth,
                          np.cos(a)*cross+np.sin(a)*depth,(a/(2*np.pi),v/4),{"forearm"+side:1})
                         for a in np.linspace(0,2*np.pi,33)])
        surface.rings(rows,False)
    return surface


def fit_native(stage, rig, ids, anchors, name):
    sara = name == "Sara"
    root = rig.GetPath().GetParentPath()
    def mesh(part):
        return UsdGeom.Mesh.Get(stage,root.AppendChild(part))
    crown = mesh("SaraHair" if sara else "HairBase_5")
    skin = mesh("SaraSkin" if sara else "Legs_27")
    native_headwear(stage,rig,ids,crown,1.749 if sara else 1.771,-1 if sara else 1)
    clothing = [mesh("SaraFabric")] if sara else [mesh("Jersey_15"),mesh("Neck_1")]
    attach(stage,rig,"TennisJewelry",chain_surface(anchors["neck"],clothing,-1 if sara else 1),ids)
    legs = [skin] if sara else [skin,mesh("Socks_29"),mesh("SockStripe_30")]
    for length, option in ((.51,"VarsityCrew"),(.88,"VarsityKnee")):
        attach(stage,rig,option,sock_surface(anchors,legs,length,-1 if sara else 1),ids)
    if sara:
        attach(stage,rig,"Wristband",native_wristbands(anchors,skin),ids)
    else:
        layer = stage.GetRootLayer()
        prefixes = {"Head","Neck","Ears","EarInset","Helix","Arms","Palms","Fingers","Thumbs","Legs",
                    "Jersey","Crew","Hem","Sleeves","ShoulderPiping","FlankPiping","Cuffs","Wristbands"}
        for prim in stage.GetPrimAtPath(root).GetChildren():
            if prim.GetName().split("_")[0] not in prefixes:
                continue
            binding = UsdShade.MaterialBindingAPI(prim)
            source = binding.ComputeBoundMaterial()[0].GetPath()
            target = source.GetParentPath().AppendChild(prim.GetName())
            Sdf.CopySpec(layer,source,layer,target)
            material = UsdShade.Material.Get(stage,target)
            # A copied connection must address the shader under the new material.
            for output in material.GetOutputs():
                attr = output.GetAttr()
                attr.SetConnections([path.ReplacePrefix(source,target) for path in attr.GetConnections()])
            binding.Bind(material)


def bake_textures(folder):
    # Stitched navy and brick cuff stripes on a natural cotton knit.
    height, width = 256,64
    sock = np.full((height,width,3),[236,230,215],dtype=float)
    for start, end, rgb in [(11,23,[38,57,81]),(28,38,[153,65,47]),(42,54,[38,57,81])]:
        sock[start:end] = rgb
    sock *= (1-.030*(np.cos(np.arange(width)/2)**2))[None,:,None]
    Image.fromarray(np.uint8(sock)).save(folder/"VarsitySock.jpg",quality=95,subsampling=0)
    # Fine uneven loops are shading relief, so the band retains soft edges.
    rng = np.random.default_rng(155)
    y,x = np.mgrid[:128,:128]
    pile = .32*np.cos(1.30*x+np.sin(y*.6))+.20*np.sin(1.7*y+x*.58)+rng.normal(0,.09,x.shape)
    dy,dx = np.gradient(pile)
    normal = np.stack((-dx,dy,np.ones_like(dx)),axis=-1)
    normal /= np.linalg.norm(normal,axis=-1,keepdims=True)
    Image.fromarray(np.uint8(np.rint((.5+.5*normal)*255))).save(folder/"TerryNormal.png",optimize=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source",type=Path)
    parser.add_argument("output",type=Path)
    parser.add_argument("--native-only",action="store_true")
    args = parser.parse_args()
    if args.source.resolve()==args.output.resolve():
        parser.error("Use a separate accessory output directory.")
    args.output.mkdir(parents=True,exist_ok=True)
    bake_textures(args.output)
    roster = ("Sara","Raul") if args.native_only else (*GROOM,"MidnightBlue","Sara","Raul")
    for name in roster:
        asset = f"Court{name}.usdz"
        with TemporaryDirectory() as folder:
            directory = Path(folder)
            # Repackage the original atlas beside the new mesh in the same archive.
            # Opening the USDZ directly would cause USD to nest an entire copy.
            with ZipFile(args.source/asset) as original:
                original.extractall(directory)
                root = directory/original.namelist()[0]
            source = Usd.Stage.Open(str(root))
            stage = Usd.Stage.Open(source.Flatten())
            rig = UsdSkel.Skeleton.Get(stage,"/MidnightBlue/Skeleton" if name == "Raul" else "/Athlete/Rig")
            joints = [joint.split("/")[-1] for joint in rig.GetJointsAttr().Get()]
            ids = {key:i for i,key in enumerate(joints)}
            anchors = dict(zip(joints,np.asarray(rig.GetBindTransformsAttr().Get())[:,3,:3]))
            if name in ("Sara","Raul"):
                fit_native(stage,rig,ids,anchors,name)
            else:
                satin_bow(stage,anchors,ids)
                tennis_jewelry(stage,anchors,ids)
                striped_socks(stage,anchors,ids,.51,"VarsityCrew")
                striped_socks(stage,anchors,ids,.88,"VarsityKnee")
            scene = directory/"athlete.usdc"
            stage.GetRootLayer().Export(str(scene))
            archive = directory/asset
            if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(scene)),str(archive)):
                raise RuntimeError(f"Unable to package {asset}")
            with ZipFile(archive) as package:
                if package.testzip() is not None:
                    raise RuntimeError(f"Corrupt package {asset}")
            (args.output/asset).write_bytes(archive.read_bytes())
        print(asset,flush=True)



if __name__ == "__main__":
    main()
