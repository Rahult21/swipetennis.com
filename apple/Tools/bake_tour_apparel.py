"""Fit tour apparel and add cloth-space coordinates without changing its skinning.

Run with usd-core and NumPy. The output must be a separate directory.
"""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from pxr import Sdf, Usd, UsdGeom, Vt

from refine_tour_fit import reshape_mesh, smooth
from tailor_tour_garments import tailor


TOP = {"Shirt", "SidePanel", "Sleeves", "Tank", "TankBinding",
       "Collar", "CollarEdge", "Placket", "SleeveEdge"}
BOTTOM = {"Shorts", "Skort", "Liner"}
SARA = {"Fabric", "Piping", "SaraFabric", "SaraPiping"}
RAUL = {"Jersey", "Crew", "Sleeves", "ShoulderPiping", "FlankPiping",
        "Hem", "Cuffs", "Shorts", "ShortsTrim"}


def coordinates(points, part, bounds):
    x, y, z = points.T
    low, high = bounds
    # Put the UV seam at the avatar's right side. Front centre is .25,
    # rear centre is .75 and the anatomical left side runs through .50.
    center = (low[2] + high[2]) * .5
    angle = np.arctan2(-x, center - z)
    u = (angle / (2 * np.pi) + .25) % 1
    v = (y - low[1]) / (high[1] - low[1])
    if part == "Sleeves":
        # Each sleeve has its own local front projection. Only the right
        # sleeve lies inside the sponsor band around U=.13.
        u = np.where(x > 0, .125 + (center - z) * .9, .625 + (z - center) * .9)
    return np.column_stack((u, v))


def fit_tessa(stage):
    # Raise the front neckline on both sides of the sewn boundary. The
    # neighboring skin, binding and jersey keep their matched skin weights.
    def neckline(points):
        x, y, z = points.T
        across = 1 - smooth(.028, .126, abs(x))
        vertical = smooth(1.32, 1.427, y) * (1 - smooth(1.43, 1.56, y))
        front = 1 - smooth(-.098, -.030, z)
        out = points.copy()
        out[:, 1] += .047 * across * vertical * front
        return out

    for name in ("Tank", "TankBinding", "TankSkin"):
        mesh = UsdGeom.Mesh.Get(stage, "/Athlete/" + name)
        reshape_mesh(mesh, np.asarray(mesh.GetPointsAttr().Get(), dtype=float), neckline)


def bake(source, destination):
    with TemporaryDirectory() as folder, ZipFile(source) as archive:
        archive.extractall(folder)
        layer = Path(folder) / archive.namelist()[0]
        stage = Usd.Stage.Open(str(layer))
        if source.stem == "CourtTessa":
            fit_tessa(stage)
        name = source.stem.removeprefix("Court")
        if name not in {"Raul", "Sara"}:
            tailor(stage, name)
        parts = {prim.GetName().split("_")[0]: UsdGeom.Mesh(prim)
                 for prim in stage.Traverse() if prim.IsA(UsdGeom.Mesh)}
        if source.stem == "CourtSara":
            parts = {label: mesh for label, mesh in parts.items() if label in SARA}
        elif source.stem == "CourtRaul":
            parts = {label: mesh for label, mesh in parts.items() if label in RAUL}
        else:
            parts = {label: mesh for label, mesh in parts.items() if label in TOP | BOTTOM}
        assert parts, source
        positions = {part: np.asarray(mesh.GetPointsAttr().Get()) for part, mesh in parts.items()}
        for part, mesh in parts.items():
            if part == "Shorts" and name != "Raul":
                continue
            points = positions[part]
            if part == "Sleeves":
                reference = points
            elif part in {"ShortsTrim", "Liner"}:
                reference = positions["Shorts"]
            elif part in TOP and part not in {"Shirt", "Tank"}:
                reference = points if part in {"Collar", "CollarEdge", "SleeveEdge", "Placket", "TankBinding"} else positions["Shirt"]
            else:
                reference = points
            low, high = reference.min(0), reference.max(0)
            if part in SARA:
                # The dress shares an atlas with the shoes and socks. Preserve
                # that atlas and give only the bodice a usable sponsor height.
                low[1] = 1.01
            old = UsdGeom.PrimvarsAPI(mesh).GetPrimvar("st")
            if part in RAUL | SARA and not old.HasValue():
                # Preserve a UV0 channel on Raúl's solid-color trim meshes.
                UsdGeom.PrimvarsAPI(mesh).CreatePrimvar(
                    "st", Sdf.ValueTypeNames.TexCoord2fArray, UsdGeom.Tokens.vertex
                ).Set(Vt.Vec2fArray(len(points), (0, 0)))
            result = coordinates(points, part, (low, high))
            indices = np.asarray(mesh.GetFaceVertexIndicesAttr().Get())
            counts = np.asarray(mesh.GetFaceVertexCountsAttr().Get())
            corners = result[indices].astype("f")
            if part != "Sleeves":
                starts = np.cumsum(counts) - counts
                wraps = (np.maximum.reduceat(corners[:, 0], starts)
                         - np.minimum.reduceat(corners[:, 0], starts)) > .5
                corners[:, 0] += (corners[:, 0] < .5) & np.repeat(wraps, counts)
            value = UsdGeom.PrimvarsAPI(mesh).CreatePrimvar(
                "st1", Sdf.ValueTypeNames.TexCoord2fArray, UsdGeom.Tokens.faceVarying)
            value.Set(Vt.Vec2fArray.FromNumpy(corners))
            assert len(corners) == len(indices) and np.isfinite(corners).all(), part
        stage.GetRootLayer().Save()
        # Keep the original member names and USDZ alignment, including
        # embedded textures not referenced by the root layer.
        writer_type = getattr(Usd, "ZipFileWriter", None) or Sdf.ZipFileWriter
        with writer_type.CreateNew(str(destination)) as package:
            for member in archive.namelist():
                assert package.AddFile(str(Path(folder, member)), member) == member
        with ZipFile(destination) as package:
            assert package.namelist() == archive.namelist()
            for member in archive.namelist()[1:]:
                assert package.read(member) == archive.read(member)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.source.resolve() == args.output.resolve():
        parser.error("Choose a separate output directory.")
    args.output.mkdir(parents=True, exist_ok=True)
    for source in sorted(args.source.glob("Court*.usdz")):
        bake(source, args.output / source.name)
        print(source.name, flush=True)
