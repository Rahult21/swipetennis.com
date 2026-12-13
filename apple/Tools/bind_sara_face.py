"""Bind Sara's separate facial patches to the tour rig without changing the body or atlas."""
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile
import sys
import numpy as np
from pxr import Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt


def eye_surface(mesh):
    # The sclera spans the entire eye tile, including its photographed
    # iris and pupil. Remove the two smaller copies drawn over each eye.
    count = 2 * 588
    points = mesh.GetPointsAttr().Get()
    api = UsdSkel.BindingAPI(mesh.GetPrim())
    if len(points) == 2712:
        triangles = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)
        keep = (triangles < count).all(axis=1)
        assert (keep | (triangles >= count).all(axis=1)).all()
        triangles = np.ascontiguousarray(triangles[keep], dtype=np.int32)
        mesh.GetFaceVertexIndicesAttr().Set(Vt.IntArray.FromNumpy(triangles.ravel()))
        mesh.GetFaceVertexCountsAttr().Set(Vt.IntArray.FromNumpy(np.full(len(triangles), 3, dtype=np.int32)))
        mesh.GetPointsAttr().Set(points[:count])
        mesh.GetNormalsAttr().Set(mesh.GetNormalsAttr().Get()[:count])
        for attr in (api.GetJointIndicesAttr(), api.GetJointWeightsAttr()):
            attr.Set(attr.Get()[:count * 4])
    assert len(mesh.GetPointsAttr().Get()) == count
    x, y, _ = np.asarray(mesh.GetPointsAttr().Get()).T
    uv = np.column_stack((.125 - 4.9 * (x - np.sign(x) * .0335), .375 + 4.9 * (y - 1.6713)))
    UsdGeom.PrimvarsAPI(mesh.GetPrim()).GetPrimvar('st').Set(Vt.Vec2fArray.FromNumpy(uv.astype(np.float32)))


def bind(stage):
    rig = UsdSkel.Skeleton.Get(stage, '/Athlete/Rig')
    joints = [name.split('/')[-1] for name in rig.GetJointsAttr().Get()]
    for prim in stage.Traverse():
        name = prim.GetName()
        if name not in ('SaraSkin', 'SaraEye', 'SaraDetailLidMargin_5', 'SaraDetailLidMargin_6',
                        'SaraDetailBrows_9', 'SaraLips', 'SaraDetailLipSeam_13'):
            continue
        mesh = UsdGeom.Mesh(prim)
        if name == 'SaraEye':
            eye_surface(mesh)
        xyz = np.array(mesh.GetPointsAttr().Get())
        x, y, z = xyz.T
        api = UsdSkel.BindingAPI(prim)
        ids = np.array(api.GetJointIndicesAttr().Get()).reshape(-1, 4)
        weights = np.array(api.GetJointWeightsAttr().Get()).reshape(-1, 4)

        def assign(mask, joint, influence):
            for side, selected in [('L', mask & (x < 0)), ('R', mask & (x >= 0))]:
                ids[selected, :2] = [joints.index('head'), joints.index(joint + side)]
                weights[selected, 0] = 1 - influence[selected]
                weights[selected, 1] = influence[selected]
                weights[selected, 2:] = 0

        all_points = np.ones(len(x), dtype=bool)
        full = np.ones_like(x)
        if name == 'SaraEye' or 'LidMargin' in name:
            assign(all_points, 'lidTop', full)
        elif 'Brows' in name:
            assign(all_points, 'brow', full)
        else:
            smile = np.clip((np.abs(x) - .003) / .017, 0, 1)
            if name == 'SaraSkin':
                face = (y > 1.596) & (y < 1.681) & (z < -.085)
                cheek = np.exp(-((np.abs(x) - .039) / .022)**2 - ((y - 1.647) / .019)**2)
                assign(face, 'cheek', .52 * cheek)
                blend = np.clip((.019 - np.abs(y - 1.624)) / .012, 0, 1)
                blend *= np.clip((.039 - np.abs(x)) / .017, 0, 1)
                assign(face & (blend > 0), 'lipCorner', smile * blend)
            else:
                assign(all_points, 'lipCorner', smile)
        assert np.allclose(weights.sum(axis=1), 1)
        api.GetJointIndicesAttr().Set(Vt.IntArray.FromNumpy(ids.ravel()))
        api.GetJointWeightsAttr().Set(Vt.FloatArray.FromNumpy(weights.ravel()))


if __name__ == '__main__':
    source, target = map(Path, sys.argv[1:])
    with TemporaryDirectory() as folder:
        with ZipFile(source) as package:
            scene_name = next(path for path in package.namelist() if path.endswith('.usdc'))
            atlas = next(path for path in package.namelist() if Path(path).name == 'SaraAtlas.png')
            for item in (scene_name, atlas):
                package.extract(item, folder)
        scene = str(Path(folder) / scene_name)
        stage = Usd.Stage.Open(scene)
        bind(stage)
        stage.GetRootLayer().Save()
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(scene), str(target.resolve())):
            raise RuntimeError('Could not package Sara')
