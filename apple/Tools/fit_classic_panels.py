"""Re-cut the eleven standard men's shorts from build 140. Requires usd-core and NumPy."""
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from pxr import Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt

from fit_mens_shorts import HEIGHTS
from refine_tour_fit import reshape_mesh, smooth
from tour_finishing import edge_crossings


def reweight(mesh, joints, depth, lateral):
    """Fade from the belt to the moving leg without losing seam and wind controls."""
    binding = UsdSkel.BindingAPI(mesh.GetPrim())
    indices = np.array(binding.GetJointIndicesAttr().Get()).reshape(-1, 4)
    weights = np.array(binding.GetJointWeightsAttr().Get()).reshape(-1, 4)
    pelvis = joints.index('root/pelvis')
    # The lateral panel follows the belt for longer. At the inseam keep
    # the original left/right blend and reduce the pull from a raised knee.
    outer = smooth(.055, .15, lateral)
    hold = (1 - smooth(.10, .74, depth)) * (.64 + .34 * outer)
    hold += .28 * (1 - outer) * smooth(.46, .72, depth) * (1 - smooth(.74, .97, depth))
    for i in np.where(hold > 0)[0]:
        slots = np.where(indices[i] == pelvis)[0]
        k = slots[0] if len(slots) else np.argmin(weights[i])
        weights[i] *= 1 - hold[i]
        indices[i,k] = pelvis
        weights[i,k] += hold[i]
        order = np.argsort(-weights[i])
        indices[i], weights[i] = indices[i,order], weights[i,order]
    assert np.all(weights >= 0) and np.allclose(weights.sum(1),1)
    binding.GetJointIndicesAttr().Set(Vt.IntArray.FromNumpy(indices.ravel()))
    binding.GetJointWeightsAttr().Set(Vt.FloatArray.FromNumpy(weights.ravel()))


def fit(stage):
    root = stage.GetDefaultPrim()
    if root.GetCustomDataByKey('classicPanels') or not root.GetCustomDataByKey('classicMensFit'):
        raise ValueError('Expected the original classic fit')
    meshes = {p.GetName(): UsdGeom.Mesh(p) for p in stage.Traverse() if p.IsA(UsdGeom.Mesh)}
    rig = UsdSkel.Skeleton.Get(stage,'/Athlete/Rig')
    shorts = meshes['Shorts']
    original = np.array(shorts.GetPointsAttr().Get(),dtype=float)
    faces = np.array(shorts.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
    top, bottom = original[:,1].max(), original[:,1].min()
    length = top-bottom
    saddle = edge_crossings(original[faces],0,0)[:,1].min()
    # Use the player's own hem width. Raul's projected half-width progresses
    # from about 73% at the waistband to 90% at the hip and 100% at the hem.
    width = np.max(abs(original[:,0]))
    levels = np.linspace(.04,.96,24)
    measured = np.array([np.max(abs(edge_crossings(original[faces],1,top-d*length)[:,0]))
                         for d in levels])
    reference = np.interp(levels,[.04,.19,.36,.53,.75,.96],[.73,.82,.89,.92,.96,1])
    gain = np.clip(reference*width/measured, .975, 1.37)-1
    gain = np.convolve(np.pad(gain,1,mode='edge'),[.25,.5,.25],mode='valid')

    def shape(v, garment):
        x,y,z = v.T
        d = (top-y)/length
        a = abs(x)
        result = v.copy()
        expand = np.interp(d,levels,gain)
        if garment == 'Shorts':
            # A narrow V, with no centre-line crossings. The middle of the
            # saddle descends further than either side of the leg opening.
            inner = 1-smooth(.025,.112,a)
            drop = .42*(saddle-bottom)*inner*smooth(bottom+.005,saddle,y)
            result[:,1] -= drop*(1-smooth(saddle+.005,saddle+.095,y))
            taper = 1-smooth(saddle-.025,saddle+.065,y)
            result[:,0] -= x*inner*taper*.58
            # Allow the front panel to clear the loaded quadriceps.
            result[:,2] += (z+.035)*.088*smooth(.48,.85,d)
            result[:,1] += .008*inner*(1-smooth(bottom,bottom+.065,y))
        else:
            # Blend into both shirt cuts, without widening the rib cage.
            expand *= .59*(1-smooth(top-.025,top+.105,y))
        result[:,0] += x*expand*smooth(.025,.127,a)
        result[:,2] += (z+.018)*expand*.24
        return result

    for name in ('Shorts','Shirt','Tank','SidePanel'):
        mesh = meshes[name]
        vertices = np.array(mesh.GetPointsAttr().Get(),dtype=float)
        reshape_mesh(mesh,vertices,lambda p:shape(p,name))
        assert np.isfinite(np.asarray(mesh.GetNormalsAttr().Get())).all()
    joints = list(rig.GetJointsAttr().Get())
    reweight(shorts,joints,(top-original[:,1])/length,abs(original[:,0]))
    # The hidden upper thigh used to turn beyond the cuff during a lunge.
    # Tuck its covered end into the leg tube and share the hem's rotation.
    # Blend out just below the cuff so the knee and exposed leg stay free.
    skin = meshes['Skin']
    points = np.array(skin.GetPointsAttr().Get(),dtype=float)
    def covered(p):
        x,y,z = p.T
        return smooth(bottom-.043,bottom+.045,y)*(1-smooth(bottom+.15,bottom+.19,y))*(1-smooth(.235,.295,abs(x)))
    def tuck(p):
        out = p.copy()
        amount = covered(p)
        out[:,0] -= (p[:,0]-np.sign(p[:,0])*.125)*.22*amount
        out[:,2] -= (p[:,2]+.035)*.26*amount
        return out
    reshape_mesh(skin,points,tuck)
    binding = UsdSkel.BindingAPI(skin.GetPrim())
    indices = np.array(binding.GetJointIndicesAttr().Get()).reshape(-1,4)
    weights = np.array(binding.GetJointWeightsAttr().Get()).reshape(-1,4)
    blend = covered(points)
    for i in np.where(blend > 0)[0]:
        side = 'R' if points[i,0]>0 else 'L'
        k = np.argmin(weights[i])
        weights[i] *= 1-blend[i]
        indices[i,k] = joints.index('root/hem'+side)
        weights[i,k] += blend[i]
        order = np.argsort(-weights[i])
        indices[i], weights[i] = indices[i,order], weights[i,order]
    assert np.allclose(weights.sum(1),1)
    binding.GetJointIndicesAttr().Set(Vt.IntArray.FromNumpy(indices.ravel()))
    binding.GetJointWeightsAttr().Set(Vt.FloatArray.FromNumpy(weights.ravel()))
    result = np.asarray(shorts.GetPointsAttr().Get())
    split = edge_crossings(result[faces],0,0)[:,1].min()
    assert bottom+.025 < split < saddle-.020
    assert np.all(original[:,0]*result[:,0] >= 0)
    assert np.allclose(np.ptp(result[:,0]),np.ptp(original[:,0]),atol=.012)
    root.SetCustomDataByKey('classicPanels',1)


def bake(source,target):
    if source == target:
        raise ValueError('Use a separate output directory')
    target.mkdir(exist_ok=True,parents=True)
    for name in HEIGHTS:
        if name == 'Raul':
            continue
        path = source/f'Court{name}.usdz'
        with TemporaryDirectory() as tmp, ZipFile(path) as package:
            package.extractall(tmp)
            stage = Usd.Stage.Open(str(Path(tmp)/package.namelist()[0]))
            fit(stage)
            layer = Path(tmp)/'ClassicPanels.usdc'
            if not stage.GetRootLayer().Export(str(layer)):
                raise RuntimeError(path)
            if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(layer)),str(target/path.name)):
                raise RuntimeError(path)
            print(name)


if __name__ == '__main__':
    bake(*(Path(arg).resolve() for arg in sys.argv[1:3]))
