"""Rasterize the rig's 3D head coordinates into its skin UVs for on-device portraits.

Usage: python bake_custom_face_maps.py apple/SwipeTennis/Players
The RGB channels encode x, y and depth in interocular units. Alpha feathers the
portrait into the existing scalp, ears, and jaw without touching the body UVs.
"""
import argparse
from pathlib import Path

import numpy as np
from PIL import Image
from pxr import Usd, UsdSkel

from bake_tour_complexions import raster_head
from sculpt_tour_roster import PROFILES, smooth


def bake(players, name):
    stage = Usd.Stage.Open(str(players / f"Court{name}.usdz"))
    skeleton = UsdSkel.Skeleton.Get(stage, "/Athlete/Rig")
    anchors = {j.rsplit("/", 1)[-1]: np.array(m.ExtractTranslation()) for j, m in zip(
        skeleton.GetJointsAttr().Get(), skeleton.GetBindTransformsAttr().Get())}
    eye = (anchors["eyeL"] + anchors["eyeR"]) / 2
    spacing = np.linalg.norm(anchors["eyeR"] - anchors["eyeL"])
    with Image.open(players / f"Court{name}Skin.jpg") as skin:
        size = skin.width
    field = raster_head(stage, size, eye[1])
    valid = np.isfinite(field[:, :, 0])
    x, y, z = ((field[valid] - eye) / spacing * [1, -1, -1]).T

    lateral = 1 - smooth(0.78, 1.10, abs(x))
    up = smooth(-1.02, -0.63, y)
    jaw = 1 - smooth(1.32, 1.72, y)
    facing = smooth(-0.75, -0.12, z)
    # Rigged eyes, lashes and brows keep their own shading. Fade the portrait
    # just inside their seams so a photograph cannot paint a second iris.
    eye_opening = (1 - smooth(0.13, 0.26, abs(abs(x) - .5))) * (1 - smooth(0.07, 0.16, abs(y)))
    weight = lateral * up * jaw * facing * (1 - 0.88 * eye_opening)

    data = np.zeros((size, size, 4), dtype=np.uint8)
    channels = np.column_stack(((x + 1.5) / 3, (y + 1.2) / 3.4, (z + 1.2) / 2.4, weight))
    data[valid] = np.rint(255 * np.clip(channels, 0, 1)).astype(np.uint8)
    data[data[:, :, 3] == 0] = 0
    Image.fromarray(data).save(players / f"Court{name}FaceMap.png", optimize=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("players", type=Path)
    args = parser.parse_args()
    for name in PROFILES:
        bake(args.players, name)
