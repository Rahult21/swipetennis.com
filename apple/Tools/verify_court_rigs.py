"""Check court USDZ geometry, skin bindings and supporting textures with usd-core and NumPy."""
from pathlib import Path
from zipfile import ZipFile

import numpy as np
from pxr import Usd, UsdGeom, UsdSkel


def verify(path):
    with ZipFile(path) as archive:
        assert archive.testzip() is None, path
        if path.stem in {"CourtRaul", "CourtSara"}:
            name = "FaceAtlas.png" if path.stem == "CourtRaul" else "SaraAtlas.png"
            assert name in archive.namelist(), path
    stage = Usd.Stage.Open(str(path))
    skeleton, = [UsdSkel.Skeleton(p) for p in stage.Traverse() if p.IsA(UsdSkel.Skeleton)]
    joints = list(skeleton.GetJointsAttr().Get())
    assert len(joints) == len(set(joints)), path
    for attr in (skeleton.GetBindTransformsAttr(), skeleton.GetRestTransformsAttr()):
        transforms = np.array(attr.Get())
        assert len(joints) == len(transforms) and np.isfinite(transforms).all(), path
    if path.stem == 'CourtRaul':
        assert len(joints) == 38 and joints[37] == 'root/opposition', path
        assert [str(k) for k in joints[25:37]] == [
            f'root/curl{finger}{part}' for finger in range(4) for part in range(3)
        ], path
    else:
        names = {str(j).split('/')[-1] for j in joints}
        assert all(f'digit{finger}{part}{side}' in names for side in 'LR'
                   for finger in range(1, 6) for part in range(1, 4)), path
    count = 0
    for prim in stage.Traverse():
        if not prim.IsA(UsdGeom.Mesh):
            continue
        mesh = UsdGeom.Mesh(prim)
        points = np.array(mesh.GetPointsAttr().Get())
        normals = np.array(mesh.GetNormalsAttr().Get())
        assert np.isfinite(points).all() and np.isfinite(normals).all(), prim
        assert np.abs(points).max() < 3, prim
        faces = np.array(mesh.GetFaceVertexIndicesAttr().Get())
        assert faces.min() >= 0 and faces.max() < len(points), prim
        assert sum(mesh.GetFaceVertexCountsAttr().Get()) == len(faces), prim
        skin = UsdSkel.BindingAPI(prim)
        indices = np.array(skin.GetJointIndicesPrimvar().Get()).reshape(len(points), -1)
        weights = np.array(skin.GetJointWeightsPrimvar().Get()).reshape(len(points), -1)
        assert indices.shape == weights.shape, prim
        assert indices.min() >= 0 and indices.max() < len(joints), prim
        assert np.allclose(weights.sum(axis=1), 1, atol=1e-4), prim
        count += len(points)
    assert count > 0, path
    print(f'{path.name}: {len(joints)} joints, {count} vertices')


if __name__ == '__main__':
    players = Path(__file__).resolve().parents[1]/'SwipeTennis'/'Players'
    roster = sorted(players.glob('Court*.usdz'))
    assert len(roster) == 23, 'Update the expected roster size when adding a new model'
    for asset in roster:
        verify(asset)
