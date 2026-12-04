"""Bind Sara's separate facial patches to the tour rig without changing the body or atlas."""
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile
import sys
import numpy as np
from pxr import Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt


def bind(stage):
    rig = UsdSkel.Skeleton.Get(stage, '/Athlete/Rig')
    joints = [name.split('/')[-1] for name in rig.GetJointsAttr().Get()]
    for prim in stage.Traverse():
        name = prim.GetName()
        if name not in ('SaraSkin', 'SaraEye', 'SaraDetailLidMargin_5', 'SaraDetailLidMargin_6',
                        'SaraDetailBrows_9', 'SaraLips', 'SaraDetailLipSeam_13'):
            continue
        mesh = UsdGeom.Mesh(prim)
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
            # Two sclera patches, followed by the two irises and pupils.
            if name == 'SaraEye':
                assert len(x) == 2712
                iris = np.arange(len(x)) >= 1176
                assign(iris, 'eye', full)
                assign(~iris, 'lidTop', full)
            else:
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
            for item in ('CourtSara.usdc', 'SaraAtlas.png'):
                package.extract(item, folder)
        scene = str(Path(folder) / 'CourtSara.usdc')
        stage = Usd.Stage.Open(scene)
        bind(stage)
        stage.GetRootLayer().Save()
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(scene), str(target.resolve())):
            raise RuntimeError('Could not package Sara')
