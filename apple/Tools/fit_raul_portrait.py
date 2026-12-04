"""Refit Raul's chest, biceps, and left hand in the existing rigged USDZ."""

import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from pxr import Sdf, Usd, UsdGeom, UsdSkel, UsdUtils

from refine_tour_fit import joint_positions, reshape_mesh, smooth


def fit_chest(points):
    x, y, z = points.T
    chest = smooth(1.233, 1.322, y) * (1 - smooth(1.376, 1.468, y))
    chest *= 1 - smooth(.181, .232, abs(x))
    fitted = points.copy()
    fitted[:, 0] -= .055 * chest * smooth(-.045, .058, z) * x
    fitted[:, 2] -= .20 * chest * np.maximum(z - .012, 0)
    return fitted


def fit_biceps(points, joints):
    fitted = points.copy()
    for side, direction in (("R", -1), ("L", 1)):
        shoulder = joints["upperArm" + side]
        axis = joints["forearm" + side] - shoulder
        progress = np.sum((points - shoulder) * axis, axis=1) / np.sum(axis**2)
        center = shoulder + progress[:, None] * axis
        belly = smooth(.15, .40, progress) * (1 - smooth(.69, 1.01, progress))
        correction = .20 * belly * (points[:, 0] * direction > .12)
        fitted -= correction[:, None] * (points - center)
    return fitted


def fit_left_palm(points):
    fitted = points.copy()
    left = fitted[len(fitted)//2:]
    x, y, _ = left.T
    center = .274 + .16 * np.clip(y - .955, 0, .08)
    palm = smooth(.941, .968, y) * (1 - smooth(1.006, 1.035, y))
    dorsal = smooth(.004, .025, x - center)
    left[:, 0] -= (.14 + .25 * dorsal) * palm * (x - center)
    return fitted


def left_finger_fit(points):
    left = points[len(points)//2:].reshape(4, 17, 10, 3)
    centers = left.mean(axis=2, keepdims=True)
    # Leave the knuckles seated in the palm and retain their joint centers.
    taper = smooth(0, 6, np.arange(17))[None, :, None]

    def fit(value):
        fitted = value.copy()
        fingers = fitted[len(fitted)//2:].reshape(left.shape)
        fingers[..., 0] -= .06 * taper * (fingers[..., 0] - centers[..., 0])
        fingers[..., 2] -= .16 * taper * (fingers[..., 2] - centers[..., 2])
        return fitted

    return fit


def left_thumb_fit(points):
    left = points[len(points)//2:].reshape(21, 12, 3)
    centers = left.mean(axis=1, keepdims=True)
    along = smooth(0, 11, np.arange(21))[:, None, None]

    def fit(value):
        fitted = value.copy()
        thumb = fitted[len(fitted)//2:].reshape(left.shape)
        # Keep the socket embedded in the palm. Taper the pad and tip.
        thumb -= .21 * along * (thumb - centers)
        thumb -= .09 * along * (centers - centers[0])
        return fitted

    return fit


def fit_portrait(source, output):
    with TemporaryDirectory() as folder:
        with ZipFile(source) as package:
            root = Path(folder) / package.namelist()[0]
            package.extractall(folder)

        stage = Usd.Stage.Open(str(root))
        skeleton = next(UsdSkel.Skeleton(prim) for prim in stage.Traverse()
                        if prim.IsA(UsdSkel.Skeleton))
        joints = joint_positions(skeleton)
        for prim in stage.Traverse():
            if not prim.IsA(UsdGeom.Mesh):
                continue
            name = prim.GetName().split("_", 1)[0]
            mesh = UsdGeom.Mesh(prim)
            points = np.array(mesh.GetPointsAttr().Get(), dtype=np.float64)
            if name in {"Jersey", "Crew", "ShoulderPiping", "FlankPiping"}:
                fit = fit_chest
            elif name in {"Arms", "Sleeves", "Cuffs"}:
                fit = lambda points: fit_chest(fit_biceps(points, joints))
            elif name == "Palms":
                fit = fit_left_palm
            elif name == "Fingers":
                fit = left_finger_fit(points)
            elif name == "Thumbs":
                fit = left_thumb_fit(points)
            else:
                continue
            reshape_mesh(mesh, points, fit)

        stage.GetRootLayer().Save()
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(root)), str(output)):
            raise RuntimeError(f"Could not package {output}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    fit_portrait(args.source, args.output)
