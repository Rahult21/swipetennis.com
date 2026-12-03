"""Bake Midnight Blue from the finished Ilan rig and the tour fabric maps."""

import argparse
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np
from PIL import Image
from pxr import Gf, Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt

from bake_custom_face_maps import bake as bake_face_map
from bake_tour_complexions import pad_islands, raster_head, raster_skin
from sculpt_tour_roster import smooth


NAME = "MidnightBlue"


def sculpt(points, eye, brow, head, surface=""):
    """Local offsets in metres, shared by the skin, hair and bind joints."""
    x, y, z = points.T
    width = abs(x)
    height = y - eye[1]
    forward = 1 - smooth(head[2] - .058, head[2] - .018, z)
    jaw = np.exp(-((height + .088) / .030)**2) * forward
    chin = np.exp(-(x / .031)**2 - ((height + .105) / .028)**2) * forward
    bridge = np.exp(-(x / .016)**2 - ((height + .013) / .029)**2) * forward
    brow_band = np.exp(-((y - brow[1]) / .013)**2 - ((width - abs(brow[0])) / .031)**2) * forward
    cheek = np.exp(-((width - .052) / .021)**2 - ((height + .036) / .024)**2) * forward
    crown = smooth(.048, .150, height)

    moved = points.copy()
    moved[:, 0] += x * (.078 * cheek - .075 * jaw) - np.tanh(x / .009) * .0014 * bridge
    moved[:, 0] += .024 * crown
    moved[:, 1] += .005 * chin + .16 * (width - abs(brow[0])) * brow_band
    moved[:, 1] -= .014 * crown
    moved[:, 2] += .0038 * bridge - .0028 * chin - .0032 * cheek
    if surface in {"Shorts", "Liner"}:
        # Extend the hem over the thigh, easing back to the original seat.
        hem = 1 - smooth(.768, .886, y)
        moved[:, 1] -= .033 * hem
        moved[:, 0] += np.tanh(x / .026) * .006 * hem
        moved[:, 2] += .035 * (z + .024) * hem
    return moved


def bake_mesh(players):
    source = Usd.Stage.Open(str(players / "CourtIlan.usdz"))
    with TemporaryDirectory() as directory:
        layer = Path(directory) / "athlete.usdc"
        source.Flatten(addSourceFileComment=False).Export(str(layer))
        stage = Usd.Stage.Open(str(layer))
        rig = UsdSkel.Skeleton.Get(stage, "/Athlete/Rig")
        bind = np.array(rig.GetBindTransformsAttr().Get())
        names = list(rig.GetJointsAttr().Get())
        indices = {name: i for i, name in enumerate(names)}
        joints = {name.split("/")[-1]: bind[i, 3, :3].copy() for i, name in enumerate(names)}
        landmarks = joints["eyeR"], joints["browR"], joints["head"]

        bind[:, 3, :3] = sculpt(bind[:, 3, :3], *landmarks)
        rest = bind.copy()
        for i, name in enumerate(names):
            parent = name.rpartition("/")[0]
            if parent:
                rest[i] = bind[i] @ np.linalg.inv(bind[indices[parent]])
        rig.GetBindTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(bind))
        rig.GetRestTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(rest))

        for prim in stage.Traverse():
            if not prim.IsA(UsdGeom.Mesh):
                continue
            mesh = UsdGeom.Mesh(prim)
            points = np.array(mesh.GetPointsAttr().Get(), dtype=float)
            surface = prim.GetName()
            moved = sculpt(points, *landmarks, surface)
            if np.array_equal(points, moved):
                continue
            mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(moved.astype("f")))
            mesh.GetExtentAttr().Set([Gf.Vec3f(*moved.min(axis=0)), Gf.Vec3f(*moved.max(axis=0))])
            if mesh.GetNormalsInterpolation() == UsdGeom.Tokens.faceVarying:
                corners = np.array(mesh.GetFaceVertexIndicesAttr().Get())
                points, moved = points[corners], moved[corners]
            normals = np.array(mesh.GetNormalsAttr().Get())
            # Transport the source normals with the local deformation.
            columns = [(sculpt(points + axis * .00005, *landmarks, surface) - moved) / .00005 for axis in np.eye(3)]
            corrected = sum(np.cross(columns[(i + 1) % 3], columns[(i + 2) % 3]) * normals[:, i, None]
                            for i in range(3))
            corrected /= np.linalg.norm(corrected, axis=1)[:, None]
            mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(corrected.astype("f")))
        stage.GetRootLayer().Save()
        package = Path(directory) / f"Court{NAME}.usdz"
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(layer)), str(package)):
            raise RuntimeError(f"Could not package {package.name}")
        destination = players / package.name
        destination.write_bytes(package.read_bytes())
    return Usd.Stage.Open(str(destination))


def bake_skin(stage, players):
    rig = UsdSkel.Skeleton.Get(stage, "/Athlete/Rig")
    eye = next(m.ExtractTranslation() for name, m in zip(rig.GetJointsAttr().Get(),
               rig.GetBindTransformsAttr().Get()) if name.endswith("/eyeR"))
    with Image.open(players / "CourtIlanSkin.jpg") as base:
        pixels = np.array(base.convert("RGB"), dtype=float)
    field = raster_head(stage, pixels.shape[0], eye[1])
    valid = np.isfinite(field[:, :, 0])
    x, y, z = field[valid].T
    # A little more warmth across the cheeks and less shadow at the mouth.
    color = np.zeros_like(pixels)
    cheek = np.exp(-((abs(x) - .052) / .026)**2 - ((y - eye[1] + .039) / .025)**2)
    mouth = np.exp(-(x / .047)**2 - ((y - eye[1] + .070) / .029)**2)
    color[valid] = (1 - smooth(-.115, -.070, z))[:, None] * (
        cheek[:, None] * [4, 0, -2] + mouth[:, None] * [2, 3, 3])
    pad_islands(color, valid, 12)
    Image.fromarray(np.rint(np.clip(pixels + color, 0, 255)).astype("uint8")).save(
        players / f"Court{NAME}Skin.jpg", quality=94, subsampling=0)
    bake_face_map(players, NAME)


def bake_kit(stage, players):
    size = 1024
    with Image.open(players / "TourWeave.jpg") as weave:
        knit = np.asarray(weave.convert("L").resize((size, size)), dtype=float)
    knit = 1 + np.clip((knit / np.median(knit) - 1) * .42, -.15, .12)

    colors = np.zeros((size, size, 3), dtype=float)
    covered = np.zeros((size, size), dtype=bool)
    surfaces = ("Shirt", "SidePanel", "Sleeves", "Shorts", "Sock")
    coppertone = np.array([180, 115, 70])
    navy = np.array([52, 59, 88])
    for surface in surfaces:
        field = raster_skin(stage, size, lambda _: True, surfaces=(surface,))
        valid = np.isfinite(field[:, :, 0])
        x, y, z = field[valid].T
        if surface == "Shorts":
            base = [64, 62, 67]
            side = .163 + .11 * (y - .80)
            accent = (1 - smooth(.0016, .0040, abs(abs(x) - side))) * (1 - smooth(-.038, -.003, z))
        elif surface == "Sock":
            base = navy
            accent = 1 - smooth(.002, .004, abs(y - .228))
        else:
            base = navy
            shoulder = 1.529 - .23 * (abs(x) - .066)
            shoulder_trim = (1 - smooth(.004, .007, abs(y - shoulder))) * smooth(.053, .069, abs(x))
            side = .134 + .060 * (y - 1.12)**2
            side_trim = (1 - smooth(.002, .004, abs(abs(x) - side))) * (1 - smooth(1.31, 1.42, y))
            front = 1 - smooth(-.052, -.010, z)
            cuff = 1.292 + .45 * (.32 - abs(x))
            cuff_trim = (1 - smooth(.003, .006, abs(y - cuff))) * smooth(.239, .261, abs(x))
            accent = np.maximum(front * np.maximum(shoulder_trim, side_trim), cuff_trim)
        colors[valid] = np.asarray(base) * (1 - accent[:, None]) + coppertone * accent[:, None]
        covered |= valid

    pad_islands(colors, covered, 12)
    colors[colors.sum(axis=-1) == 0] = navy
    Image.fromarray(np.rint(colors * knit[:, :, None]).astype("uint8")).save(
        players / f"{NAME}Kit.jpg", quality=95, subsampling=0)


def bake_shoes(players):
    with Image.open(players / "CourtShoes.jpg") as base:
        rgb = np.asarray(base.convert("RGB"), dtype=float) / 255
    red, green, blue = np.moveaxis(rgb, -1, 0)
    brightness = rgb @ [.299, .587, .114]
    accents = smooth(.025, .105, green - np.maximum(red, blue))
    # Preserve the leather weave and lace highlights from the stock atlas.
    leather = rgb * [1, .96, .89]
    accent = (.45 + brightness[:, :, None]) * np.array([.19, .23, .34])
    color = leather * (1 - accents[:, :, None]) + accent * accents[:, :, None]
    Image.fromarray(np.rint(np.clip(color, 0, 1) * 255).astype("uint8")).save(
        players / f"{NAME}Shoes.jpg", quality=93, subsampling=0)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("players", type=Path)
    args = parser.parse_args()
    asset = bake_mesh(args.players)
    bake_skin(asset, args.players)
    bake_kit(asset, args.players)
    bake_shoes(args.players)
