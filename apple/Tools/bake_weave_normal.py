"""Build the tileable tangent-space normal used by the woven match kits."""
from pathlib import Path

import numpy as np
from PIL import Image

size = 512
v, u = np.meshgrid(np.arange(size), np.arange(size), indexing="ij")
phase = 2 * np.pi / 8
warp, weft = u * phase, v * phase
surface = 0.061 * (np.cos(warp) + np.cos(weft)) + 0.036 * np.cos(warp) * np.cos(weft)
dx = (np.roll(surface, -1, axis=1) - np.roll(surface, 1, axis=1)) / 2
dy = (np.roll(surface, -1, axis=0) - np.roll(surface, 1, axis=0)) / 2
normal = np.stack((-dx, dy, np.ones(dx.shape)), axis=-1)
normal /= np.linalg.norm(normal, axis=-1, keepdims=True)
pixels = np.rint((normal + 1) * 127.5).astype(np.uint8)
output = Path(__file__).resolve().parents[1] / "SwipeTennis/Players/TourWeaveNormal.png"
Image.fromarray(pixels).save(output, optimize=True)
