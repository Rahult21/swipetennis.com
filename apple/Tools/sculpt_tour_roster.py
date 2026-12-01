"""Sculpt the tour roster from six freshly fitted MakeHuman USDZs.

Usage: python sculpt_tour_roster.py TEMPLATE_DIR PLAYER_DIR
Requires numpy and usd-core. The source and output directories must differ.
The skinned geometry is baked offline so iOS 17 and newer use the same rigs.
"""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from tour_hair import author
from pxr import Gf, Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt

# Template, leg share (metres), shoulder breadth, pelvic breadth, rib depth,
# upper-arm and thigh girth, jaw breadth, cheek prominence, hair length.
# Breadths and girths below are fractional deviations from the fitted mesh.
PROFILES = {
    "Woman":     ("Woman",     -.012,-.045,-.030,-.032,-.025, .018,-.055, .16,-.10),
    "Mara":      ("Mara",      -.016, .100, .052, .095, .145, .130, .060, .18,-.08),
    "IconPlayer":("IconPlayer", .015, .015,-.030, .018, .024, .078,-.025, .10, .06),
    "Etta":      ("IconPlayer", .020,-.060,-.032,-.015,-.040, .004, .055,-.08,-.22),
    "Zuri":      ("Woman",      .030, .055,-.032,-.016, .042, .036,-.045, .19, .23),
    "Lina":      ("Mara",      -.010, .075, .043, .058, .077, .062, .023,-.16, .12),
    "Bea":       ("IconPlayer",-.026, .061, .027, .048, .080, .091, .062, .03,-.27),
    "Sylvie":    ("Woman",     -.006,-.047,-.048,-.046,-.036,-.012,-.027,-.19, .04),
    "Tessa":     ("Mara",       .011, .087,-.013, .067, .108, .094,-.030, .04, .17),
    "Faye":      ("IconPlayer", .020, .051, .010, .038, .065, .060, .028, .20, .16),
    "Man":       ("Man",        .026,-.025,-.043,-.050,-.028, .024, .040, .10,-.10),
    "Ilan":      ("Ilan",       .008, .034,-.020, .013, .034, .039,-.033, .06, .12),
    "Nico":      ("Nico",      -.008, .100,-.010, .076, .148, .134, .056,-.05,-.13),
    "Emil":      ("Ilan",       .019,-.038,-.044,-.026,-.016, .076, .034, .19, .34),
    "Anton":     ("Man",        .025, .054, .018, .069, .052, .073, .062,-.12,-.27),
    "Luca":      ("Man",       -.023, .086, .030, .083, .123, .104,-.012, .08,-.63),
    "Finn":      ("Nico",       .032,-.060,-.047,-.038,-.050,-.017,-.053, .16, .23),
    "Remy":      ("Ilan",      -.024, .028, .025, .050, .058, .100, .072,-.13,-.14),
    "Tomas":     ("Nico",       .018, .066, .003, .052, .069, .055,-.037,-.06,-.07),
    "Ellis":     ("Man",       -.018, .045,-.006, .030, .114, .065, .021, .20, .18),
}
# Deviations in millimetres from each hair rig's neutral adult face. Values
# describe the width of each half-feature, not the total facial width.
# Eye spacing, lid height, brow slope, zygomatic width, nasal wings, tip
# projection, mouth width, chin length, chin projection, and jaw angle.
FEATURES = {
    "Woman":     ( 1, 1, 1,-2,-1, 1, 1,-4, 1,-2),
    "Mara":      ( 4, 1,-2, 4, 3, 0, 3, 2,-1, 4),
    "IconPlayer":(-1, 0, 2, 1,-1, 2, 1, 1, 1, 0),
    "Etta":      ( 3, 1, 1, 4, 2,-2, 2,-3, 0, 1),
    "Zuri":      ( 2, 2, 2, 0, 3,-1, 3, 4, 1,-2),
    "Lina":      (-2,-1,-2, 2, 1, 3,-2, 0, 2, 3),
    "Bea":       ( 0, 1,-1, 2, 2,-2, 3,-5, 2, 5),
    "Sylvie":    (-2, 0, 2,-3,-3, 1,-2,-2,-1,-3),
    "Tessa":     ( 2,-1,-2, 3,-1, 4,-1, 4, 3, 1),
    "Faye":      ( 0,-1, 1, 3, 0, 0, 2, 2, 2, 3),
    "Man":       (-1,-1,-2,-2,-1, 2, 0, 4, 2, 1),
    "Ilan":      ( 1, 0,-1, 1, 2, 4, 2, 1,-1,-2),
    "Nico":      ( 2,-1,-2, 4, 2, 2, 3, 2, 3, 4),
    "Emil":      ( 2, 2, 1, 4,-2, 1,-1, 3, 2,-2),
    "Anton":     (-2,-1,-3, 1,-1, 5,-2, 5, 4, 4),
    "Luca":      ( 3, 1, 1, 4, 3,-2, 4,-4, 0, 3),
    "Finn":      ( 0, 1, 3, 0,-2,-1, 1,-2,-1,-3),
    "Remy":      (-2, 0,-1, 2, 1,-2, 3,-4, 4, 5),
    "Tomas":     ( 1,-2,-2,-3, 3, 5,-1, 3, 2,-1),
    "Ellis":     ( 2, 1, 2, 2, 0,-1, 2,-2, 0, 2),
}
# Length adjustment to shoulder–elbow and elbow–wrist segments. The three
# imported women's builds have proportionally shorter arms in the bind pose.
# The long-reach and compact players retain distinct fingertip spans.
REACH = {
    "Woman":.065, "Mara":.054, "IconPlayer":.095, "Etta":.115, "Zuri":.165,
    "Lina":.052, "Bea":.032, "Sylvie":.080, "Tessa":.085, "Faye":.106,
    "Man":.022, "Ilan":.008, "Nico":-.012, "Emil":.008, "Anton":.020,
    "Luca":-.031, "Finn":.028, "Remy":-.028, "Tomas":.018, "Ellis":-.012,
}
LEFT = {"Mara","Nico","Tessa","Finn","Remy","Ellis"}


def smooth(a, b, v):
    t = np.clip((v-a)/(b-a), 0, 1)
    return t*t*(3-2*t)


class Sculpt:
    def __init__(self, name, anchors, sole, scalp):
        self.name, self.anchors = name, anchors
        self.sole, self.scalp = sole, scalp
        self.profile = PROFILES[name]

    def __call__(self, points, surface=""):
        source = np.asarray(points, dtype=float)
        out = source.copy()
        x, y, z = source.T
        _, leg, shoulder, hips, depth, arm, thigh, jaw, cheek, hair = self.profile
        a = self.anchors
        belt, socket, neck = a["thighR"][1], a["upperArmR"][1], a["neck"][1]
        # Shift the hip landmark without changing standing stature. Move the
        # entire chain and the shorts with it, including the clothing seams.
        out[:,1] += leg*(smooth(self.sole,belt,y)-smooth(belt,neck,y))
        pelvis = np.exp(-((y-belt)/.125)**2)
        ribs = np.exp(-((y-socket+.045)/.125)**2)
        out[:,0] += x*(hips*pelvis+shoulder*ribs)*(1-smooth(.19,.31,abs(x)))
        out[:,0] += np.sign(x)*shoulder*a["upperArmR"][0]*smooth(.15,.28,abs(x))*smooth(belt-.02,belt+.09,y)
        out[:,2] += (z-a["waist"][2])*depth*ribs*(1-smooth(.15,.27,abs(x)))
        # Expand perpendicular to the bone, tapering to zero at both sockets.
        # The racket arm gets a little extra muscle without lengthening it.
        for side in ("L","R"):
            dominant = (side=="L") == (self.name in LEFT)
            shoulder_at, elbow, wrist = (a[key+side] for key in ("upperArm","forearm","hand"))
            humerus, forearm = elbow-shoulder_at, wrist-elbow
            upper_t = np.clip(((source-shoulder_at)@humerus)/(humerus@humerus),0,1)
            fore_t = np.clip(((source-elbow)@forearm)/(forearm@forearm),0,2.05)
            upper_gap = np.linalg.norm(source-shoulder_at-upper_t[:,None]*humerus,axis=1)
            lower_gap = np.linalg.norm(source-elbow-fore_t[:,None]*forearm,axis=1)
            arm_mask = 1-smooth(.112,.165,np.minimum(upper_gap,lower_gap))
            elongation = upper_t[:,None]*humerus+np.minimum(1,fore_t)[:,None]*forearm
            out += (arm_mask*REACH[self.name])[:,None]*elongation
            if self.profile[0] in ("Man","Ilan","Nico"):
                # Keep wrist, knuckles, finger chains and their skin together.
                palm_mask = smooth(.92,1.08,fore_t)*arm_mask
                out -= .086*palm_mask[:,None]*(source-wrist)
            for first,last,radius,girth in [
                    ("upperArm","forearm",.095,arm+(.045 if dominant else 0)),
                    ("forearm","hand",.080,arm*.58+(.052 if dominant else 0)),
                    ("thigh","shin",.141,thigh), ("shin","foot",.095,thigh*.62)]:
                start, end = a[first+side], a[last+side]
                axis = end-start
                fraction = np.clip(((source-start)@axis)/(axis@axis),0,1)
                radial = source-start-fraction[:,None]*axis
                distance = np.linalg.norm(radial,axis=1)
                weight = girth*np.sin(np.pi*fraction)**2*(1-smooth(radius,radius*1.35,distance))
                out += radial*weight[:,None]
        # Apply the same face field to the eye, lid and teeth anchors and all
        # facial cards. Cheekbones, jaw angle and nasal bridge vary separately.
        eye = a["eyeR"][1]
        front = 1-smooth(a["head"][2]-.037,a["head"][2]+.025,z)
        chin = np.exp(-((y-(eye-.080))/.044)**2)*front
        cheeks = np.exp(-((y-(eye-.035))/.026)**2)*smooth(.018,.047,abs(x))*front
        nose = np.exp(-(x/.021)**2-((y-eye+.030)/.043)**2)*front
        out[:,0] += x*(jaw*chin+.10*cheek*cheeks)
        out[:,2] -= .012*cheek*cheeks+.012*jaw*chin+.008*cheek*nose
        spacing, lid, brow, cheek_width, wings, tip, mouth, length, chin_tip, angle = np.array(FEATURES[self.name])*.001
        side = np.tanh(x/.012)
        def region(ax, ay, width, height):
            return np.exp(-((abs(x)-ax)/width)**2-((y-ay)/height)**2)*front
        orbit = region(a["eyeR"][0],eye,.027,.020)
        brow_zone = region(a["browR"][0],a["browR"][1],.034,.020)
        midface = region(a["cheekR"][0],a["cheekR"][1],.030,.031)
        ala = region(.014,eye-.039,.011,.016)
        lips = region(.017,a["upperLip"][1],.026,.019)
        mandible = region(.047,eye-.087,.036,.036)
        lower_chin = region(0,eye-.106,.037,.030)
        out[:,0] += side*(spacing*orbit+.57*cheek_width*midface+.68*wings*ala+.70*mouth*lips+angle*mandible)
        out[:,1] += lid*orbit+.68*brow*(abs(x)-a["browR"][0])/.026*brow_zone-length*lower_chin
        out[:,2] -= .62*tip*nose+chin_tip*lower_chin+.26*cheek_width*midface
        # Sculpt in metres around the orbital and lip landmarks. Use the same
        # continuous displacement for the skin, eyelids, teeth and facial rig.
        # The hairline, ears and back of the skull retain their fitted shape.
        face_surfaces = {"Skin","CrewSkin","TankSkin","Eyes","Teeth","Brows","Lashes","SportsFrames"}
        face_joint = surface.startswith(("eye","lid","brow","cheek","lipCorner")) or surface in {"jaw","upperLip"}
        if surface in face_surfaces or face_joint:
            female = self.profile[0] in ("Woman","Mara","IconPlayer")
            cheekbone = region(.061, eye-.023, .040, .045)
            jawline = region(.056, eye-.073, .034, .036)
            # The upperLip joint pivots at the philtrum. Locate the visible
            # vermilion seam on the fitted skin rather than at that pivot.
            seam = eye - (.062 if female else .072)
            lip_center = region(0, seam, .032, .022)
            commissure = region(.023, seam, .010, .014)
            bridge = region(0, eye-.015, .013, .032)
            out[:,0] -= side*((.0058 if female else .0024)*cheekbone
                              + (.0063 if female else .0018)*jawline)
            # Ease the cheekbone into the lower cheek. The original narrow
            # jaw and separately raised zygoma otherwise leave a sharp hollow
            # when the face turns into profile.
            buccal = region(.052,eye-.054,.029,.030)
            out[:,0] += side*.0025*buccal
            out[:,2] -= .0028*buccal
            out[:,1] += .0010*cheekbone
            out[:,2] -= .0018*bridge + (.0020 if female else .0032)*lower_chin
            # Flatten lip roll and keep a continuous transition into the
            # chin and philtrum. A broad field keeps both corners relaxed.
            out[:,1] -= (y-seam)*(.44 if female else .53)*lip_center
            out[:,2] += (.0048 if female else .0054)*lip_center
            out[:,0] += side*.0018*commissure
            out[:,1] += .0008*commissure
            orbit_lid = region(abs(a["eyeR"][0]), eye, .025, .021)
            out[:,1] += (y-eye)*.11*orbit_lid
            if surface == "Eyes":
                out[:,2] += .00065
            # A gentle taper from bridge to tip, respecting the player's
            # individual alar width and the fold at the base of each nostril.
            sidewall = region(.009,eye-(.031 if female else .037),.008,.013)
            out[:,0] -= side*.0012*sidewall
            out[:,2] += .0009*region(0,eye-(.036 if female else .041),.010,.009)
        if surface in ("Hair","HairTie","Knot","Waves") or surface.startswith("lock") or surface.startswith("tail"):
            back = smooth(a["head"][2]+.012,a["head"][2]+.080,z)
            below = np.maximum(0,eye+.045-y)
            out[:,1] -= below*hair*back
            crest = smooth(eye+.012,self.scalp,y)
            out[:,1] += hair*.043*crest
            out[:,0] += hair*.032*crest
            # Shoulder-length layers and the tails of the tied styles carry
            # their own weight. Keep the roots fixed while changing the outline.
            sweep = {"Emil":.030,"Sylvie":.022,"Faye":-.025,"Zuri":-.037,"Finn":.012}.get(self.name,0)
            out[:,0] += sweep*back*smooth(.015,.125,below)
            if self.name in ("Emil","Finn"):
                fringe = smooth(.019,.063,abs(x))*smooth(eye-.07,eye+.035,y)
                out[:,1] -= (.044 if self.name=="Emil" else .019)*fringe
                out[:,2] += (.030 if self.name=="Emil" else .012)*back
        # Runtime sets physical stature. All rig assets have the same neutral
        # scalp-to-outsole reference length, without including hair or a visor.
        out[:,1] -= self.sole
        return out*(1.80/(self.scalp-self.sole))


def join_neck_normals(stage, eye):
    """Match normals where the fitted head meets both selectable necklines."""
    entries = {}
    fields = {}
    for name in ("Skin","TankSkin","CrewSkin"):
        mesh = UsdGeom.Mesh.Get(stage,"/Athlete/"+name)
        points = np.asarray(mesh.GetPointsAttr().Get())
        normals = np.array(mesh.GetNormalsAttr().Get())
        fields[name] = mesh,normals
        neck = (points[:,1]>eye-.156)&(points[:,1]<eye-.063)&(abs(points[:,0])<.112)
        for i in np.flatnonzero(neck):
            entries.setdefault(tuple(np.round(points[i],5)),{}).setdefault(name,[]).append(i)
    for parts in entries.values():
        if "Skin" not in parts or len(parts)<2: continue
        # Crew and tank duplicate the same skin on the torso side of the
        # cut. Give that side the same contribution as the head.
        head = fields["Skin"][1][parts["Skin"]].mean(0)
        torso = np.mean([fields[name][1][ids].mean(0) for name,ids in parts.items() if name!="Skin"],axis=0)
        common = head+torso
        common /= max(1e-10,np.linalg.norm(common))
        for name,ids in parts.items(): fields[name][1][ids] = common
    for mesh,normals in fields.values():
        mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normals.astype('f')))


def refine_eyes(stage):
    """Round the polygonal eye surface while retaining each iris UV island."""
    mesh = UsdGeom.Mesh.Get(stage,"/Athlete/Eyes")
    pts = np.asarray(mesh.GetPointsAttr().Get())
    norm = np.asarray(mesh.GetNormalsAttr().Get())
    st = UsdGeom.PrimvarsAPI(mesh).GetPrimvar("st")
    uv = np.asarray(st.Get())
    faces = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
    # Each globe is rigidly bound to its own gaze joint. Fit its centre
    # separately so the new vertices follow the original optical surface.
    binding = UsdSkel.BindingAPI(mesh)
    indices = np.asarray(binding.GetJointIndicesPrimvar().Get()).reshape(-1,4)
    centers = {}
    for joint in np.unique(indices[:,0]):
        points = pts[indices[:,0]==joint]
        system = np.column_stack([2*points,np.ones(len(points))])
        centers[joint] = np.linalg.lstsq(system,(points*points).sum(1),rcond=None)[0][:3]
    positions,normals,coords,bones = list(pts),list(norm),list(uv),list(indices)
    edges,refined = {},[]
    def midpoint(i,j):
        key = tuple(sorted((i,j)))
        if key not in edges:
            center = centers[indices[i,0]]
            a,b = pts[i]-center,pts[j]-center
            direction = (a+b)/np.linalg.norm(a+b)
            radius = .5*(np.linalg.norm(a)+np.linalg.norm(b))
            edges[key] = len(positions)
            positions.append(center+direction*radius)
            normals.append(direction)
            coords.append((uv[i]+uv[j])*.5)
            bones.append(indices[i])
        return edges[key]
    for a,b,c in faces:
        ab,bc,ca = midpoint(a,b),midpoint(b,c),midpoint(c,a)
        refined.extend(((a,ab,ca),(ab,b,bc),(ca,bc,c),(ab,bc,ca)))
    mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(np.asarray(positions,dtype='f')))
    mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(np.asarray(normals,dtype='f')))
    st.Set(Vt.Vec2fArray.FromNumpy(np.asarray(coords,dtype='f')))
    mesh.GetFaceVertexCountsAttr().Set(Vt.IntArray.FromNumpy(np.full(len(refined),3,dtype='i')))
    mesh.GetFaceVertexIndicesAttr().Set(Vt.IntArray.FromNumpy(np.asarray(refined,dtype='i').ravel()))
    binding.GetJointIndicesPrimvar().Set(Vt.IntArray.FromNumpy(np.asarray(bones,dtype='i').ravel()))
    weights = np.zeros((len(bones),4),dtype='f');weights[:,0] = 1
    binding.GetJointWeightsPrimvar().Set(Vt.FloatArray.FromNumpy(weights.ravel()))


def bake(name, src, dst):
    stage = Usd.Stage.Open(str(src))
    rig = UsdSkel.Skeleton.Get(stage,"/Athlete/Rig")
    base = np.array(rig.GetBindTransformsAttr().Get())
    paths = list(rig.GetJointsAttr().Get())
    lookup = {str(path):i for i,path in enumerate(paths)}
    tags = [str(path).split("/")[-1] for path in paths]
    anchors = dict(zip(tags,base[:,3,:3]))
    def vertices(part):
        return np.array(UsdGeom.Mesh.Get(stage,"/Athlete/"+part).GetPointsAttr().Get())
    scalp = vertices("Skin")[:,1].max()
    if stage.GetPrimAtPath("/Athlete/HairRoots"):
        scalp = max(scalp,vertices("HairRoots")[:,1].max())
    sculpt = Sculpt(name,anchors,vertices("Shoe")[:,1].min(),scalp)
    # Flatten the source archive so the new stage has its own writable layer.
    with TemporaryDirectory() as folder:
        path = Path(folder)/"athlete.usdc"
        stage.Flatten().Export(str(path))
        stage = Usd.Stage.Open(str(path))
        rig = UsdSkel.Skeleton.Get(stage,"/Athlete/Rig")
        refine_eyes(stage)
        author(stage,name,anchors,scalp,{tag:i for i,tag in enumerate(tags)})
        bind = base.copy()
        for i,tag in enumerate(tags):
            if tag != "root":
                bind[i,3,:3] = sculpt(base[i:i+1,3,:3],tag)[0]
        rest = bind.copy()
        for i,key in enumerate(paths):
            parent = str(key).rpartition("/")[0]
            if parent:
                rest[i] = bind[i] @ np.linalg.inv(bind[lookup[parent]])
        rig.GetBindTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(bind))
        rig.GetRestTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(rest))
        for prim in stage.Traverse():
            if not prim.IsA(UsdGeom.Mesh): continue
            mesh = UsdGeom.Mesh(prim)
            points = np.array(mesh.GetPointsAttr().Get(),dtype=float)
            surface = prim.GetName()
            moved = sculpt(points,surface)
            mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(moved.astype('f')))
            mesh.GetExtentAttr().Set([Gf.Vec3f(*moved.min(axis=0)),Gf.Vec3f(*moved.max(axis=0))])
            normals = np.array(mesh.GetNormalsAttr().Get())
            # Preserve material-boundary smoothing by transporting the normal
            # with the inverse transpose of the local deformation gradient.
            cols=[(sculpt(points+axis*.00005,surface)-moved)/.00005 for axis in np.eye(3)]
            n=sum(np.cross(cols[(i+1)%3],cols[(i+2)%3])*normals[:,i,None] for i in range(3))
            n /= np.maximum(1e-12,np.linalg.norm(n,axis=1)[:,None])
            mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(n.astype('f')))
        join_neck_normals(stage,bind[tags.index("eyeR"),3,1])
        stage.GetRootLayer().Save()
        package = Path(folder)/dst.name
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(path)), str(package)): raise RuntimeError(name)
        with ZipFile(package) as archive:
            assert archive.testzip() is None
        dst.write_bytes(package.read_bytes())


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("templates",type=Path)
    parser.add_argument("players",type=Path)
    args=parser.parse_args()
    if args.templates.resolve()==args.players.resolve(): parser.error("Use a separate directory for the fitted templates.")
    args.players.mkdir(parents=True,exist_ok=True)
    for name,profile in PROFILES.items():
        bake(name,args.templates/f"Court{profile[0]}.usdz",args.players/f"Court{name}.usdz")

if __name__=="__main__":
    main()
