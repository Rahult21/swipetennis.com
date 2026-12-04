"""Re-fit the build 144 Raul mesh. Pass original and output USDZ paths.
Requires numpy and usd-core. Preserve the UVs and portrait. Add support-hand articulation.
"""
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile
import sys
import numpy as np
from pxr import Gf, Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt


def smooth(a, b, v):
    t = np.clip((v-a)/(b-a), 0, 1)
    return t*t*(3-2*t)


def finish(mesh, name):
    points = np.array(mesh.GetPointsAttr().Get(), dtype=float)
    skin = UsdSkel.BindingAPI(mesh.GetPrim())
    if name == "Legs":
        # Ease each calf into the knee and Achilles. Move the belly to
        # the back of the tibia so the front contour stays almost straight.
        for ring in points.reshape(-1, 36, 3):
            x, y, z = ring.mean(0)
            if y < .25 or y > .81:
                continue
            belly = smooth(.25, .37, y)*(1-smooth(.37, .49, y))
            ring[:, 0] -= (ring[:, 0]-x)*.265*belly
            ring[:, 2] -= (ring[:, 2]-z)*.11*belly
            ring[:, 0] += ((.204-.052*(y-.09)/.43 if x>0 else -.194+.055*(y-.09)/.43)-x)*.68*belly
            # Leave clearance under the moving hem, including the inner thigh.
            ease = smooth(.63, .72, y)*(1-smooth(.76, .81, y))
            ring[:, 0] -= (ring[:, 0]-x)*.095*ease
            ring[:, 2] -= (ring[:, 2]-z)*.065*ease
    elif name == "Neck":
        for ring in points.reshape(-1, 72, 3):
            x, y, z = ring.mean(0)
            # A rounded sternomastoid taper with the upper end tucked into the jaw.
            radius = .054 + .016*(1-smooth(1.508, 1.566, y)) + .007*smooth(1.579, 1.624, y)
            mix = smooth(1.49, 1.535, y)
            ring[:, 0] *= 1+mix*(radius/np.max(abs(ring[:, 0]))-1)
            ring[:, 2] += .008*smooth(1.564, 1.61, y)
    else:
        x, y, z = points.T
        indices = np.array(skin.GetJointIndicesPrimvar().Get()).reshape(-1, 4)
        weights = np.array(skin.GetJointWeightsPrimvar().Get()).reshape(-1, 4)
        side = np.where(indices[:, 1] == 22, -1, 1)
        # Match the fabric's leg blend to the skinned thigh under it.
        # The old saddle jumped from 100% hip to 100% thigh at the inseam.
        swing = 1-smooth(.735, .965, y)
        mix = 1-smooth(.79, .946, y)
        weights[:, 1] += mix*(swing-weights[:, 1])
        weights[:, 0] = 1-weights[:, 1]
        skin.GetJointWeightsPrimvar().Set(Vt.FloatArray.FromNumpy(weights.flatten()))
        if name == "ShortsTrim":
            x -= side*.013*smooth(.135, .214, abs(x+.012))*mix
        if name == "Shorts":
            inner = 1-smooth(.018, .105, abs(x+.012))
            x -= side*.010*inner*(1-smooth(.80, .88, y))
            # Recess the outer flare and soften the pinched fold at the crotch.
            x -= side*.013*smooth(.135, .214, abs(x+.012))*mix
            z += .006*inner*np.tanh(z/.036)*(1-smooth(.82, .91, y))
            z *= 1+.035*inner*mix
        # Taper both the piping and the cloth around the moving thigh.
        # A shallow turn-under gives the leg opening a visible finished edge.
        center = np.where(side < 0,-.119,.096)
        ease = 1-smooth(.716,.835,y)
        x -= .14*(x-center)*ease*smooth(.035,.130,abs(x+.012))
        z -= .153*(z-.004)*ease
        if name == "Shorts":
            assert len(points) == 2*36*64
            for tube in points.reshape(2,36,64,3):
                # The first six courses used to collapse onto one plane.
                # Keep their spacing ordered even at the inside seam.
                # Carry the inside facing under the thigh. This closes the
                # crescent of visible background at full knee lift.
                for r,(height,turn) in enumerate([(.728,.36),(.722,.21),(.713,.073),
                                                   (.709,.030),(.708,.006),(.710,0),(.713,0)]):
                    band = tube[r]
                    band[:,1] = height + .10*(band[:,1]-band[:,1].mean())
                    band[:,0] -= (band[:,0]-band[:,0].mean())*turn
                    band[:,2] -= (band[:,2]-band[:,2].mean())*turn
        else:
            y[:] = np.maximum(.711,y)
    faces = np.array(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)
    a, b, c = points[faces].transpose(1, 0, 2)
    normals = np.zeros_like(points)
    face = np.cross(b-a, c-a)
    for col in faces.T:
        np.add.at(normals, col, face)
    old = np.array(mesh.GetNormalsAttr().Get())
    lengths = np.linalg.norm(normals, axis=1)
    valid = lengths > 1e-10
    normals[valid] /= lengths[valid, None]
    normals[~valid] = old[~valid]
    normals[(normals*old).sum(axis=1) < 0] *= -1
    assert np.isfinite(points).all() and np.isfinite(normals).all()
    mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(points.astype('f')))
    mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normals.astype('f')))
    mesh.GetExtentAttr().Set([Gf.Vec3f(*points.min(0)), Gf.Vec3f(*points.max(0))])


def support_hand(stage):
    """Bind three knuckles per finger and a separate opposing thumb.
    All joints are in the rig root frame, like the existing wrist bones.
    """
    rig = next(UsdSkel.Skeleton(p) for p in stage.Traverse() if p.IsA(UsdSkel.Skeleton))
    joints = list(rig.GetJointsAttr().Get())
    assert len(joints) == 25 and joints[17] == 'root/handL'
    extra = []
    for prim in stage.Traverse():
        part = prim.GetName().split('_')[0]
        if not prim.IsA(UsdGeom.Mesh) or part not in ('Fingers', 'Thumbs'):
            continue
        mesh = UsdGeom.Mesh(prim)
        skin = UsdSkel.BindingAPI(prim)
        points = np.array(mesh.GetPointsAttr().Get())
        idx = np.array(skin.GetJointIndicesPrimvar().Get()).reshape(-1, 4)
        weights = np.array(skin.GetJointWeightsPrimvar().Get()).reshape(-1, 4)
        assert (idx[len(points)//2:, 0] == 17).all()
        if part == 'Fingers':
            for digit, rings in enumerate(points[680:].reshape(4,17,10,3)):
                # Seat the proximal knuckles under the palm surface. The original
                # outer two finger roots ended outside the palm on a relaxed hand.
                base = rings[0].mean(0)
                ease = 1-smooth(0,8,np.arange(len(rings)))
                rings[:, :, 0] += ease[:,None]*(.276-base[0])*.40
                rings[:, :, 2] += ease[:,None]*(.052-base[2])*.26
                previous = 17
                for joint, (start,end) in enumerate([(0,5), (5,10), (10,17)]):
                    current = len(joints)
                    joints.append(f'root/curl{digit}{joint}')
                    extra.append(rings[start].mean(0))
                    for ring in range(start,end):
                        offset = 680 + digit*170 + ring*10
                        span = slice(offset,offset+10)
                        amount = min(1., .5+.35*(ring-start))
                        idx[span] = [current,previous,0,0]
                        weights[span] = [amount,1-amount,0,0]
                    previous = current
        else:
            joints.append('root/opposition')
            extra.append(points[252:264].mean(0))
            idx[252:] = [len(joints)-1,17,0,0]
            t = smooth(0,6,np.arange(252)//12)
            weights[252:,0], weights[252:,1] = t,1-t
        if part == 'Fingers':
            mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(points))
        skin.GetJointIndicesPrimvar().Set(Vt.IntArray.FromNumpy(idx.flatten()))
        skin.GetJointWeightsPrimvar().Set(Vt.FloatArray.FromNumpy(weights.flatten()))
    assert len(extra) == 13
    rig.GetJointsAttr().Set(Vt.TokenArray(joints))
    transforms = np.tile(np.eye(4),(len(extra),1,1))
    transforms[:,3,:3] = extra
    for attr in (rig.GetBindTransformsAttr(),rig.GetRestTransformsAttr()):
        attr.Set(Vt.Matrix4dArray.FromNumpy(np.concatenate([np.array(attr.Get()),transforms])))


def bake(source, target):
    with TemporaryDirectory() as folder:
        with ZipFile(source) as package:
            package.extractall(folder)
        layer = Path(folder)/'SportsCast.usdc'
        stage = Usd.Stage.Open(str(layer))
        changed = set()
        for prim in stage.Traverse():
            name = prim.GetName().split('_')[0]
            if prim.IsA(UsdGeom.Mesh) and name in {'Legs','Shorts','ShortsTrim','Neck'}:
                finish(UsdGeom.Mesh(prim), name)
                changed.add(name)
        assert len(changed) == 4
        support_hand(stage)
        stage.GetRootLayer().Save()
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(layer)), str(target)):
            raise RuntimeError('Could not package Raul')
        with ZipFile(target) as package:
            assert 'FaceAtlas.png' in package.namelist() and package.testzip() is None


if __name__ == '__main__':
    bake(*sys.argv[1:])
