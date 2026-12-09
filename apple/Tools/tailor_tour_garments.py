"""Build loose tour shorts and straighten the jersey hems in the bind pose."""
import numpy as np
from pxr import Sdf, UsdGeom, UsdSkel, Vt

from fit_court_outfits import split, triangulate, vertices, write_mesh
from refine_tour_fit import joint_positions, smooth
from tour_finishing import horizontal_section, set_surface


WOMEN = {"Woman", "Mara", "IconPlayer", "Etta", "Zuri", "Lina", "Bea",
         "Sylvie", "Tessa", "Faye"}
STEPS = 40


def build_shorts(mesh, body, rig, top, hip, waist, women, split_hem):
    original = horizontal_section(mesh, hip - .083)
    waist_x = max(abs(top[:, 0])) - .008
    waist_lo, waist_hi = top[:, 2].min() + .007, top[:, 2].max() - .007
    hip_x = max(abs(original[:, 0])) + (.025 if women else .018)
    hip_lo, hip_hi = original[:, 2].min() - .032, original[:, 2].max() + .024
    labels = [str(j).rsplit("/", 1)[-1] for j in rig.GetJointsAttr().Get()]
    joint = {name: labels.index(name) for name in ("pelvis", "thighL", "thighR")}
    calf = hip - (.239 if women else .268)
    skin_rings = np.concatenate([horizontal_section(body, calf + offset)
                                 for offset in (.004,.024,.049,.071)])
    points, uv, indices, weights, bones = [], [], [], [], []
    angle = np.linspace(0, 2*np.pi, STEPS+1)
    outer = np.sin(angle).clip(0)
    c = np.cos(angle)

    def shell(width, front, back):
        return width*outer, (front+back)/2 - (back-front)/2*c

    for side, name in ((-1, "thighL"), (1, "thighR")):
        leg = skin_rings[skin_rings[:, 0]*side > 0]
        inner, outer_x = abs(leg[:, 0]).min(), abs(leg[:, 0]).max()
        front, back = leg[:, 2].min(), leg[:, 2].max()
        side_radius = (outer_x-inner)/2 + (.029 if women else .023)
        depth_radius = (back-front)/2 + (.034 if women else .025)
        leg_x = (outer_x+inner)/2 + .004
        leg_z = (back+front)/2 - .006
        lower_x = leg_x + min(leg_x-.017,side_radius)*np.sin(angle)
        lower_z = leg_z - depth_radius*c
        outside = outer**14
        bottom = calf + (.017 if split_hem else .004)*outside + .009*np.maximum(0, -np.sin(angle))**4
        half_count = STEPS//2
        waist_rows = [(waist, .002), (waist-.005, .005), (waist-.035, .007), (waist-.042, .003)]
        start = len(points)
        for height, rim in waist_rows:
            blend = (waist-height)/.20
            x, z = shell(waist_x+(hip_x-waist_x)*blend+rim,
                         waist_lo+(hip_lo-waist_lo)*blend-rim,
                         waist_hi+(hip_hi-waist_hi)*blend+rim)
            add_ring(x, np.full_like(angle,height), z, .0, joint, name, side,
                     calf, waist, points, uv, bones, weights)
        x, z = shell(hip_x, hip_lo, hip_hi)
        # Both legs share a full bridge through the center. The front and
        # back meet the outer hip ring, and the saddle drops below mid-hip.
        saddle = (hip-.051) - .088*np.maximum(0,-np.sin(angle))**1.4
        add_ring(x,saddle,z,.14,joint,name,side,calf,waist,points,uv,bones,weights)
        for fraction, lip in ((.29,0),(.56,0),(.78,0),(.94,0),(1,0),(1,.005)):
            fit_x = (1-fraction)*x+fraction*lower_x
            fit_z = (1-fraction)*z+fraction*lower_z
            drape = np.sin(np.pi*fraction)
            fit_z -= .009*drape*np.maximum(0,c)
            fit_x += .004*drape*outer*np.sin(6*angle+.5)
            y = (1-fraction)*saddle+fraction*bottom
            if lip:
                fit_x -= lip*np.sin(angle)
                fit_z += lip*c
                y += lip
            add_ring(fit_x,y,fit_z,min(1,.14+1.19*fraction),joint,name,side,
                     calf,waist,points,uv,bones,weights,shared=False)
        stride = STEPS+1
        rows = (len(points)-start)//stride
        for row in range(rows-1):
            for i in range(STEPS):
                # Only the outside of each half belongs above the saddle.
                if row < len(waist_rows) and i >= half_count:
                    continue
                a = start+row*stride+i
                b, c0, d = a+1, a+stride, a+stride+1
                quad = [a,c0,b,b,c0,d] if side < 0 else [a,b,c0,b,d,c0]
                indices.extend(quad)

    points = np.array(points)
    indices = np.array(indices, dtype=np.int32)
    # Compact the unused inside points of the upper split pattern.
    keep, indices = np.unique(indices, return_inverse=True)
    points = points[keep]
    skin = UsdSkel.BindingAPI(mesh.GetPrim())
    mesh.GetFaceVertexCountsAttr().Set(Vt.IntArray([3]*(len(indices)//3)))
    mesh.GetFaceVertexIndicesAttr().Set(Vt.IntArray.FromNumpy(indices.astype(np.int32)))
    set_surface(mesh, points)
    # Both pattern halves and the UV seam meet at identical bind points.
    # Share their normals so the front rise has one continuous cloth surface.
    _, welded = np.unique(np.round(points,6),axis=0,return_inverse=True)
    normals = np.asarray(mesh.GetNormalsAttr().Get())
    combined = np.zeros((welded.max()+1,3))
    np.add.at(combined,welded,normals)
    combined /= np.maximum(np.linalg.norm(combined,axis=1,keepdims=True),1e-8)
    mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(combined[welded].astype("f")))
    uv = np.asarray(uv,dtype="f")[keep]
    api = UsdGeom.PrimvarsAPI(mesh)
    api.GetPrimvar("st").Set(Vt.Vec2fArray.FromNumpy(uv))
    atlas = api.CreatePrimvar("st1",Sdf.ValueTypeNames.TexCoord2fArray,UsdGeom.Tokens.vertex)
    atlas.Set(Vt.Vec2fArray.FromNumpy(uv))
    skin.GetJointIndicesPrimvar().Set(Vt.IntArray.FromNumpy(np.asarray(bones,dtype="i")[keep].flatten()))
    skin.GetJointWeightsPrimvar().Set(Vt.FloatArray.FromNumpy(np.asarray(weights,dtype="f")[keep].flatten()))
    assert np.isfinite(points).all()
    assert np.allclose(np.asarray(weights)[keep].sum(axis=1),1)
    return mesh


def add_ring(x, y, z, follow, joint, name, side, calf, waist, points, uv, bones, weights,
             shared=True):
    for i, position in enumerate(zip(side*x, y, z)):
        points.append(position)
        uv.append((.25-side*i/STEPS, (position[1]-calf)/(waist-calf)))
        other = "thighR" if name == "thighL" else "thighL"
        # A split through the center must use identical influences on both
        # panels. Fade to single-leg motion as the cuffs separate.
        theta = i*2*np.pi/STEPS
        together = (1-abs(np.sin(theta))) if shared and i <= STEPS//2 else 1
        other_weight = .5*follow*together if shared else 0
        bones.append([joint["pelvis"],joint[name],joint[other],0])
        weights.append([1-follow,follow-other_weight,other_weight,0])


def cut_top(mesh, end, pelvis):
    source = vertices(mesh)
    faces = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
    output = []
    for face in faces:
        keep, _ = split([source[i] for i in face], lambda p: end-p[1])
        output.extend(triangulate(keep))
    edited = []
    for triangle in output:
        panel = []
        for point, normal, uv, weights in triangle:
            x, y, z = point
            rise = smooth(end-.005,end+.15,y)
            abdomen = smooth(end,end+.108,y)*(1-smooth(end+.17,end+.25,y))
            folds = .0035 * abdomen * np.sin(36*x+25*z+21*(y-end))
            depth = z+.027
            # Seat the last rows beneath the raised band. They follow the
            # same pelvis as the band and cannot poke through on a lunge.
            underlap = 1-smooth(end+.012,end+.042,y)
            width = 1+.092*abdomen-.12*underlap
            depth *= 1+.06*abdomen-.16*underlap
            point = np.array([x*width,y,depth+folds-.027])
            gathered = {bone: value*rise for bone,value in weights.items()}
            gathered[pelvis] = gathered.get(pelvis,0) + 1-rise
            panel.append((point,normal,uv,gathered))
        edited.append(panel)
    write_mesh(mesh, edited)


def tailor(stage, name):
    women = name in WOMEN
    root = "/Athlete/"
    rig = UsdSkel.Skeleton.Get(stage,root+"Rig")
    hip = joint_positions(rig)["thighR"][1]
    waist = hip+(.119 if women else .112)
    hem = waist-.026 if name == "Tessa" else waist-.038
    shorts = UsdGeom.Mesh.Get(stage,root+"Shorts")
    top_parts = ("Tank",) if name == "Tessa" else ("Tank","Shirt","SidePanel")
    top = np.concatenate([horizontal_section(UsdGeom.Mesh.Get(stage,root+p),hem)
                          for p in top_parts])
    skin = UsdGeom.Mesh.Get(stage,root+"Skin")
    build_shorts(shorts,skin,rig,top,hip,waist,women,name == "Tessa")
    tags = [str(path).split("/")[-1] for path in rig.GetJointsAttr().Get()]
    for part in ("Tank","Shirt","SidePanel"):
        cut_top(UsdGeom.Mesh.Get(stage,root+part),hem,tags.index("pelvis"))
