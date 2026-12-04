"""Bake the build 138 roster into a separate player directory with usd-core and numpy."""
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile
import sys
import numpy as np
from pxr import Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt, UsdShade, Gf
from refine_tour_fit import reshape_mesh, smooth

WOMEN = set("Woman Mara IconPlayer Etta Zuri Lina Bea Sylvie Tessa Faye Sara".split())
POWER = set("Nico Man Faye Zuri Tessa Emil Finn Mara".split())
SKIP = set("Grip Wrap Cap Handle Throat Racket RacketAccent Strings Shoe Shoes Laces ShoePanels".split())


def bell(v, center, width):
    return np.exp(-((v-center)/width)**2)


def polo_piping(stage):
    """Split existing cuff, button, collar and skirt-edge triangles into a trim material."""
    mesh = UsdGeom.Mesh.Get(stage, '/Athlete/SaraFabric')
    indices = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
    assert len(mesh.GetPointsAttr().Get()) == 13323
    selected = np.zeros(len(indices), dtype=bool)
    for start,end in [(3060,3204),(3528,4752),(4752,5712),(8340,8500),(10890,11050)]:
        selected |= ((indices>=start)&(indices<end)).all(axis=1)
    layer = stage.GetRootLayer()
    Sdf.CopySpec(layer,mesh.GetPath(),layer,Sdf.Path('/Athlete/SaraPiping'))
    trim = UsdGeom.Mesh.Get(stage,'/Athlete/SaraPiping')
    for part,faces in [(mesh,indices[~selected]),(trim,indices[selected])]:
        part.GetFaceVertexIndicesAttr().Set(Vt.IntArray.FromNumpy(faces.ravel()))
        part.GetFaceVertexCountsAttr().Set(Vt.IntArray.FromNumpy(np.full(len(faces),3,dtype='i')))
    material = UsdShade.Material.Define(stage,'/Athlete/Looks/Piping')
    shader = UsdShade.Shader.Define(stage,'/Athlete/Looks/Piping/Surface')
    shader.CreateIdAttr('UsdPreviewSurface')
    shader.CreateInput('diffuseColor',Sdf.ValueTypeNames.Color3f).Set(Gf.Vec3f(.012,.125,.145))
    shader.CreateInput('roughness',Sdf.ValueTypeNames.Float).Set(.60)
    material.CreateSurfaceOutput().ConnectToSource(shader.ConnectableAPI(),'surface')
    UsdShade.MaterialBindingAPI.Apply(trim.GetPrim()).Bind(material)


def sculpt(stage, name):
    root = stage.GetDefaultPrim()
    if root.GetCustomDataByKey("sportsCast"):
        raise ValueError("Use the original build 138 models")
    rig = next(UsdSkel.Skeleton(p) for p in stage.Traverse() if p.IsA(UsdSkel.Skeleton))
    joints = dict(zip([j.split('/')[-1] for j in rig.GetJointsAttr().Get()],
                      np.array(rig.GetBindTransformsAttr().Get())[:, 3, :3]))
    woman, raul = name in WOMEN, name == 'Raul'
    front = 1 if raul else -1
    power = 1.25 if name in POWER else 1
    neck = joints['neck'][1]
    eye = 1.711 if raul else joints['eyeR'][1]
    waist = 1.125 if woman else 1.15
    segments = []
    for a, b, peak, width, gain in [
            ('upperArm','forearm',.43,.35,.16), ('forearm','hand',.32,.29,.13),
            ('thigh','shin',.48,.34,.115), ('shin','foot',.32,.24,.17)]:
        start, end = (joints[k+'R'].copy() for k in (a,b))
        start[0], end[0] = abs(start[0]), abs(end[0])
        segments.append((start, end-start, peak, width, gain))

    def shape(points):
        x, y, z = points.T
        lateral = abs(x)
        sign = np.sign(x)
        result = points.copy()
        # One continuous field across skin, bindings, hems and trims.
        core = 1-smooth(.145,.245,lateral)
        rib = bell(y,1.36,.126)
        taper = bell(y,waist,.099)
        shoulder = bell(y,neck-.085,.069)
        result[:, 0] += x * core * ((.055 if woman else .092)*rib - .066*taper)
        result[:, 0] += sign * (.011 if woman else .016)*shoulder*bell(lateral,.177,.071)
        result[:, 2] += core * ((z+.014)*(.07*rib-.048*taper) + front*(.009*rib-.008*taper))
        # Soft compression ridges at the tucked waist and an edged collar.
        fold = .0036*np.sin(97*(y-waist)+x*19+z*11)*bell(y,waist-.005,.082)
        trim = .004*bell(y,neck-.023,.010)*bell(lateral,.06,.045)
        result[:, 2] += core*np.tanh((z+.013)*26)*(fold+trim)
        result[:, 0] += core*sign*fold*smooth(.045,.125,lateral)
        # Radial muscle bellies taper out at elbows, kneecaps, cuffs and wrists.
        mirrored = np.column_stack((lateral,y,z))
        for i,(a,d,peak,width,gain) in enumerate(segments):
            u = ((mirrored-a)*d).sum(axis=1)/np.dot(d,d)
            radius = mirrored - a - u[:,None]*d
            dist = np.linalg.norm(radius,axis=1)
            amount = gain*power*bell(u,peak,width)*smooth(-.04,.15,u)*(1-smooth(.78,1,u))
            amount *= 1-smooth(.069 if i<2 else .083,.107 if i<2 else .126,dist)
            if i < 2:
                amount *= smooth(.125,.185,lateral)
            else:
                amount *= smooth(.014,.077,lateral)
            result[:,0] += sign*radius[:,0]*amount
            result[:,1] += radius[:,1]*amount
            result[:,2] += radius[:,2]*amount
        # Keep the neck base anchored. Shorten the upper neck and carry the
        # entire head, lashes, hair and headwear with it, including Raul's ears.
        cap = smooth(neck-.034,neck+.066,y)
        scale = .105 if woman else .087
        result[:,0] += x*cap*scale
        result[:,1] += cap*((y-eye)*.066 - (.014 if woman else .019))
        result[:,2] += (z-front*.043)*cap*.074
        result[:,0] += x*bell(y,neck+.014,.047)*.08
        facial = smooth(.055,.105,front*z)
        cheek = bell(lateral,.048,.023)*bell(y,eye-.034,.023)
        jaw = bell(y,eye-.076,.029)
        result[:,0] += sign*facial*(.0028*cheek + (-.0021 if woman else .003)*jaw)
        result[:,2] += front*facial*(.0034*cheek+.002*jaw)
        orbit = bell(lateral,.031,.022)*bell(y,eye,.019)*facial
        result[:,1] += (y-eye)*.13*orbit
        result[:,0] += sign*(lateral-.031)*.072*orbit
        # A swept crown with a little asymmetry, fading out below the temples.
        crown = smooth(eye+.018,eye+.118,y)
        result[:,1] += crown*(.012+.0035*np.sin(x*85+z*36))
        result[:,0] += crown*(.005+.045*x)
        return result

    for prim in stage.Traverse():
        if not prim.IsA(UsdGeom.Mesh) or prim.GetName().split('_')[0] in SKIP:
            continue
        mesh = UsdGeom.Mesh(prim)
        points = np.asarray(mesh.GetPointsAttr().Get(),dtype=float)
        bounds = mesh.GetExtentAttr().Get()
        # Some imported pole vertices have no authored normal. Accumulate
        # incident triangle normals there before transforming the shading.
        normals = np.array(mesh.GetNormalsAttr().Get())
        missing = np.linalg.norm(normals,axis=1) < 1e-7
        if missing.any():
            triangles = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
            a,b,c = points[triangles].transpose(1,0,2)
            directions = np.cross(b-a,c-a)
            accum = np.zeros_like(points)
            for column in triangles.T:
                np.add.at(accum,column,directions)
            normals[missing] = accum[missing]
            normals[np.linalg.norm(normals,axis=1)<1e-9] = [0,1,0]
            mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normals))
        reshape_mesh(mesh,points,shape)
        fitted = np.asarray(mesh.GetPointsAttr().Get())
        assert np.isfinite(fitted).all() and np.isfinite(np.asarray(mesh.GetNormalsAttr().Get())).all()
        assert np.linalg.norm(fitted-points,axis=1).max() < .055, prim.GetName()
        if bounds is not None:
            mesh.GetExtentAttr().Set([tuple(np.minimum(bounds[0],fitted.min(0)).tolist()),
                                      tuple(np.maximum(bounds[1],fitted.max(0)).tolist())])
    if name == 'Sara':
        polo_piping(stage)
    root.SetCustomDataByKey("sportsCast", 1)


def bake(path, target):
    with TemporaryDirectory() as tmp, ZipFile(path) as source:
        source.extractall(tmp)
        layer = Path(tmp)/source.namelist()[0]
        stage = Usd.Stage.Open(str(layer))
        sculpt(stage, path.stem[5:])
        # Save-as rewrites the crate, discarding superseded vertex buffers.
        packed = Path(tmp)/"SportsCast.usdc"
        if not stage.GetRootLayer().Export(str(packed)):
            raise RuntimeError(path)
        output = target/path.name
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(packed)),str(output)):
            raise RuntimeError(path)
        with ZipFile(output) as baked:
            for item in source.namelist()[1:]:
                assert source.read(item) == baked.read(item)
        print(path.name, flush=True)


if __name__ == '__main__':
    source, target = (Path(s).resolve() for s in sys.argv[1:3])
    if source == target:
        raise ValueError("Choose a separate output directory")
    target.mkdir(parents=True,exist_ok=True)
    for path in sorted(source.glob('Court*.usdz')):
        if not sys.argv[3:] or path.stem[5:] in sys.argv[3:]:
            bake(path,target)
