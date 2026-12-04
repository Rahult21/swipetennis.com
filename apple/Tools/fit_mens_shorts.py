"""Bake the classic men's cut from the pre-fit player directory into a separate directory.

Requires NumPy and usd-core. Run once on the build 136 assets. The regular
roster is scaled to player height at runtime. Raul is already in metres.
"""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from pxr import Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt

from refine_tour_fit import reshape_mesh, smooth
from tour_finishing import edge_crossings

HEIGHTS = dict(Man=190, Ilan=188, Nico=187, Emil=185, Anton=195, Luca=185,
               Finn=189, Remy=182, Tomas=193, Ellis=186, MidnightBlue=188, Raul=180)


def fit(stage, name):
    raul = name == "Raul"
    scale = HEIGHTS[name] / 180
    drop, ease = .0381 / scale, .0508 / scale
    center = -.012 if raul else 0.
    depth = 0. if raul else -.019
    meshes = {p.GetName().split('_')[0]: UsdGeom.Mesh(p) for p in stage.Traverse()
              if p.IsA(UsdGeom.Mesh)}
    shorts = meshes['Shorts']
    points = np.asarray(shorts.GetPointsAttr().Get(), dtype=float)
    waist = points[:, 1].max() - .065
    # Expand the waist cross section by two inches around its perimeter,
    # carrying the same ease into the shirt tail so it still overlaps.
    ring = points[np.abs(points[:, 1] - waist) < .022]
    a, b = np.ptp(ring[:, [0, 2]], axis=0) / 2
    perimeter = np.pi * (3*(a+b) - np.sqrt((3*a+b)*(a+3*b)))
    gain = ease / perimeter
    tops = {'Jersey','Hem','FlankPiping'} if raul else {'Shirt','SidePanel','Tank','TankBinding'}
    for piece in sorted((tops | {'Shorts','Liner','ShortsTrim'}) & meshes.keys()):
        mesh = meshes[piece]
        original = np.asarray(mesh.GetPointsAttr().Get(), dtype=float)
        if piece in ('Shorts', 'Liner'):
            faces = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)
            # Raul's overlapping panels have their own inner seams.
            seam = .846 if raul else edge_crossings(original[faces], 0, 0)[:, 1].min()
            hem = original[np.abs(original[:, 0]-center) < .080, 1].min()
            assert seam-hem > drop

        def shape(values):
            x, y, z = values.T
            lateral = abs(x-center)
            out = values.copy()
            band = smooth(waist-.155, waist-.044, y)*(1-smooth(waist+.05, waist+.18, y))
            out[:, 0] += (x-center)*gain*band
            out[:, 2] += (z-depth)*gain*band
            if piece in tops:
                return out
            # Ease the leg openings while keeping the hip contour straight.
            low = 1-smooth(waist-.18, waist-.068, y)
            out[:, 0] += .005*low*np.tanh((x-center)/.075)*smooth(.05,.165,lateral)
            out[:, 2] += .035*low*(z-depth)
            out[:, 1] -= .014*low
            if piece != 'ShortsTrim':
                # Move the saddle smoothly into the inseam. Preserve the
                # winding and the weights on the separate moving leg panels.
                inner = 1-smooth(.030, .129, lateral)
                below = np.clip((y-hem)/(seam-hem), 0, 1)
                above = 1-smooth(seam+.008, seam+.118, y)
                out[:, 1] -= (drop-.014*low)*inner*below*above
            return out

        reshape_mesh(mesh, original, shape)
        if raul and piece in ('Shorts', 'ShortsTrim'):
            # Keep the inner panel anchored. Spread the rotation of the outer
            # seams over the whole hip so a wide stance cannot kink the piping.
            api = UsdSkel.BindingAPI(mesh.GetPrim())
            weights = np.array(api.GetJointWeightsPrimvar().Get()).reshape(-1, 4)
            outer = smooth(.070, .148, abs(original[:, 0]-center))
            swing = np.clip((1.008-original[:, 1])/.284, 0, 1)
            weights[:, 1] += outer*(swing-weights[:, 1])
            weights[:, 0] = 1-weights[:, 1]
            api.GetJointWeightsPrimvar().Set(Vt.FloatArray.FromNumpy(weights.flatten()))
        result = np.asarray(mesh.GetPointsAttr().Get())
        assert np.isfinite(result).all()
        if piece == 'Shorts':
            if raul:
                i = np.argmin(abs(original[:,1]-seam)+abs(original[:,0]-center))
                change = original[i,1]-result[i,1]
            else:
                change = seam-edge_crossings(result[faces], 0, 0)[:, 1].min()
            assert abs(change*scale-.0381) < .002, (name, change)
            print(name, 'crotch drop (mm)', round(change*scale*1000, 1))
    stage.GetDefaultPrim().SetCustomDataByKey('classicMensFit', True)


def bake(source, target):
    target.mkdir(parents=True, exist_ok=True)
    for name in HEIGHTS:
        path = source / f'Court{name}.usdz'
        with TemporaryDirectory() as directory, ZipFile(path) as package:
            layer = Path(directory) / package.namelist()[0]
            for member in package.namelist():
                package.extract(member, directory)
            stage = Usd.Stage.Open(str(layer))
            if stage.GetDefaultPrim().GetCustomDataByKey('classicMensFit'):
                raise ValueError(f'{name} already fitted')
            fit(stage, name)
            stage.GetRootLayer().Save()
            output = target / path.name
            if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(layer)), str(output)):
                raise RuntimeError(path)
            with ZipFile(output) as baked:
                for member in package.namelist()[1:]:
                    assert baked.read(member) == package.read(member)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('target', type=Path)
    args = parser.parse_args()
    if args.source.resolve() == args.target.resolve():
        parser.error('Choose a separate output directory')
    bake(args.source, args.target)
