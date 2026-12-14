"""Fit the upper-lip and complexion corrections to the build 266 Players assets."""
import argparse
from pathlib import Path

import numpy as np
from PIL import Image
from pxr import Usd, UsdGeom, UsdSkel, Vt

from bake_tour_complexions import raster_head
from finish_womens_lobby import points, write_model
from fit_womens_lips import CLOSED_SMILES
from refine_tour_fit import joint_positions, reshape_mesh, smooth


def fit_lip(mesh):
    st = np.asarray(UsdGeom.PrimvarsAPI(mesh).GetPrimvar('st').Get())
    p = points(mesh)
    side = (st[:, 1] - .48316) / .0204
    seam_u = .90306 + .0047 * np.minimum(1, side**2)
    height = (seam_u - st[:, 0]) / .0094
    # Sample the actual curved closure in the shared atlas. Its world height
    # differs on both sides and between athletes.
    vs = np.linspace(-1, 1, 41)
    targets = np.column_stack((.90306 + .0047 * vs**2, .48316 + .0204 * vs))
    seam = np.array([p[np.argmin(np.linalg.norm(st - uv, axis=1))] for uv in targets])
    seam_y = np.interp(side, vs, seam[:, 1])
    seam_z = np.interp(side, vs, seam[:, 2])
    width = 1 - smooth(.78, 1.12, abs(side))
    pad = width * smooth(0, .22, height) * (1 - smooth(1.04, 2.45, height))

    def reduce_pad(vertices):
        result = vertices.copy()
        result[:, 1] -= .175 * pad * np.maximum(0, vertices[:, 1] - seam_y)
        result[:, 2] += .175 * pad * np.maximum(0, seam_z - vertices[:, 2])
        return result

    reshape_mesh(mesh, p, reduce_pad)
    soften_upper_border(mesh, p, side, height)


def soften_upper_border(mesh, p, side, height):
    # Continue the curved muzzle normal over the upper border, as on Sara.
    # The steep upward-facing strip otherwise picks up a second bright rim.
    normals = np.array(mesh.GetNormalsAttr().Get(), dtype=float)
    outward = np.column_stack((18*p[:, 0], np.full(len(p), -.10), -np.ones(len(p))))
    outward /= np.linalg.norm(outward, axis=1)[:, None]
    radius = np.hypot(side, height)
    weight = .91 * smooth(.40, .90, radius) * (1 - smooth(1.60, 2.55, radius))
    weight *= smooth(.12, .70, height) * (1 - smooth(.89, 1.32, abs(side)))
    normals += weight[:, None] * (outward - normals)
    normals /= np.linalg.norm(normals, axis=1)[:, None]
    mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normals.astype('f')))


def color_lip(path, output):
    with Image.open(path) as image:
        w, h = image.size
        box = (int(.876*w), int(.482*h), int(.911*w), int(.552*h))
        patch = np.asarray(image.crop(box).convert('RGB'), dtype=float)
        y, x = np.mgrid[box[1]:box[3], box[0]:box[2]]
        u, v = (x+.5)/w, (y+.5)/h
        side = (v-.51684)/.0204
        height = (.90306+.0047*np.minimum(1, side**2)-u)/.0094
        radius = np.hypot(side, height)
        # Use the player's muzzle skin under the nose and to each side,
        # bypassing the photographed highlight just above the upper lip.
        beneath = (u > .8815) & (u < .8845) & (abs(side) < .39)
        near = np.median(patch[beneath], axis=0)
        cheeks = []
        for sign in (-1, 1):
            region = (u > .884) & (u < .895) & (sign*side > 1.01) & (sign*side < 1.42)
            cheeks.append(np.median(patch[region], axis=0))
        t = np.clip((side+1)/2, 0, 1)[:, :, None]
        skin = .60*near + .40*(cheeks[0]*(1-t)+cheeks[1]*t)
        pigment = np.median(patch[(height > .22) & (height < .49) & (abs(side) < .36)], axis=0)
        # Sara's feather begins within the vermilion, exposing matching skin
        # by its outer edge. The geometry already supplies the reduced height.
        # Register that falloff to the tour atlas: its skin-side margin
        # lies 1.25 pad radii from the crease. Retain coverage at mid-lip.
        edge = smooth(.45, 1.02, radius/1.25)
        target = pigment + edge[:, :, None]*(skin-pigment)
        weight = smooth(.06, .35, height) * (1-smooth(1.62, 2.53, radius))
        weight *= 1-smooth(.90, 1.29, abs(side))
        patch += weight[:, :, None]*(target-patch)
        image.paste(Image.fromarray(np.uint8(np.rint(patch).clip(0, 255))), box[:2])
        image.save(output, quality='keep', subsampling='keep')


def neutralize_complexion(model, atlas, output, strength):
    stage = Usd.Stage.Open(str(model))
    joints = joint_positions(UsdSkel.Skeleton.Get(stage, '/Athlete/Rig'))
    eye = joints['eyeR'][1]
    xyz = raster_head(stage, 512, eye, depth=.23)
    x, y, z = np.moveaxis(xyz, 2, 0)
    below = eye-y
    angle = np.arctan2(abs(x), joints['head'][2]-z)
    mask = smooth(-.065, -.038, below)*(1-smooth(.10, .215, below))*(1-smooth(.98, 1.68, angle))
    # Keep the vermilion, eye sockets and hairline out of the correction.
    mask *= 1-np.exp(-((abs(x)-.032)/.020)**4-(below/.014)**4)
    mask *= 1-np.exp(-(x/.030)**4-((below-.069)/.018)**4)
    with Image.open(atlas) as im:
        mask_image = Image.fromarray(np.uint8(np.nan_to_num(mask)*255)).resize(im.size, Image.Resampling.BILINEAR)
        weight = np.asarray(mask_image, dtype=float)[:, :, None]/255
        rgb = np.asarray(im, dtype=float)
        # Remove yellow-green reflected colour at fixed luminance. The skin
        # atlas remains tintable by every wardrobe complexion.
        rgb += strength*weight*np.array([8.0, -(8*.299+7*.114)/.587, 7.0])
        im.paste(Image.fromarray(np.uint8(np.rint(rgb).clip(0, 255))))
        im.save(output, quality='keep', subsampling='keep')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('destination', type=Path)
    args = parser.parse_args()
    if args.source.resolve() == args.destination.resolve():
        parser.error('Use separate source and destination directories')
    args.destination.mkdir(exist_ok=True, parents=True)
    for player in sorted(CLOSED_SMILES):
        model = 'Court'+player+'.usdz'
        atlas = 'Court'+player+'Skin.jpg'
        stage = Usd.Stage.Open(Usd.Stage.Open(str(args.source/model)).Flatten())
        if stage.GetDefaultPrim().GetCustomDataByKey('womensPortraitRevision') != 266:
            raise ValueError('Expected a build 266 model')
        for cut in ('CrewSkin', 'TankSkin'):
            fit_lip(UsdGeom.Mesh.Get(stage, '/Athlete/'+cut))
        stage.GetDefaultPrim().SetCustomDataByKey('womensPortraitRevision', 267)
        write_model(stage, args.destination/model)
        color_lip(args.source/atlas, args.destination/atlas)
    # In matched court lighting Bea has a milder version of Lina's chin cast.
    for player, strength in [('Lina', 1.0), ('Bea', .45)]:
        model = 'Court'+player+'.usdz'
        atlas = 'Court'+player+'Skin.jpg'
        neutralize_complexion(args.source/model, args.source/atlas, args.destination/atlas, strength)
