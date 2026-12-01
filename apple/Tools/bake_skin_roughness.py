"""Bake shared, linear skin roughness and tangent-space pore relief."""
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter


def bake(players, size=1024):
    rng = np.random.default_rng(8985)
    v,u = np.mgrid[:size,:size]/size
    def patch(x,y,w,h):
        return np.exp(-((u-x)/w)**2-((v-y)/h)**2)
    # The MakeHuman unwrap runs forehead to chin from left to right.
    forehead = patch(.804,.517,.038,.096)
    bridge = patch(.865,.517,.029,.035)
    temples = patch(.815,.425,.040,.037)+patch(.815,.610,.040,.037)
    cheeks = patch(.862,.436,.052,.063)+patch(.862,.600,.052,.063)
    moisture = np.minimum(1,forehead+.86*bridge+.70*temples+.26*cheeks)
    def blurred(field, radius):
        return np.asarray(Image.fromarray(field.astype("uint8")).filter(ImageFilter.GaussianBlur(radius)),dtype=float)/255
    bead = blurred((rng.random((size,size))<.006)*255,.8)
    grain = rng.random((size,size))*255
    patches = blurred(grain,3)
    roughness = .67+.017*(grain/255-.5)-moisture*(.105+.7*(patches-.50)+1.45*bead)
    Image.fromarray(np.uint8(np.clip(roughness,.29,.74)*255)).save(players/"SkinRoughness.png",optimize=True)
    pores = blurred((rng.random((size,size))<.105)*255,.62)
    strength=np.minimum(1,cheeks+.90*bridge+.70*forehead+.50*temples)
    relief=strength*(-.21*pores+.018*(grain/255-patches))+.11*moisture*bead
    dy,dx=np.gradient(relief)
    normals=np.stack((-dx,dy,np.ones_like(dx)),axis=-1)
    normals/=np.linalg.norm(normals,axis=-1,keepdims=True)
    Image.fromarray(np.rint((normals*.5+.5)*255).astype("uint8")).save(players/"SkinPoreNormal.png",optimize=True)


if __name__ == "__main__":
    bake(Path(__file__).resolve().parents[1]/"SwipeTennis/Players")
