"""Fit the eleven shared men's rigs from build 267. Raul uses his own runtime shader."""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np
from PIL import Image
from pxr import Usd, UsdGeom, UsdSkel, Vt

from bake_tour_complexions import bake_skin_zones
from finish_womens_lobby import ear_centers, face_fit, finish_details, points, write_model
from fit_mens_roster import SOURCES
from fit_womens_lips import lip_color, soften_lip_normals
from fit_womens_portraits import mouth_landmarks
from refine_tour_fit import joint_positions, reshape_mesh
from refine_upper_lip import color_lip, soften_upper_border


def join_chin(meshes):
    """Carry the shared face below the jaw, past the split under the lower lip."""
    def triangles(mesh):
        return np.array(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)

    def attributes(mesh):
        return {name: np.array(mesh.GetPrim().GetAttribute(name).Get()).reshape(len(points(mesh)), -1)
                for name in ('points', 'normals', 'primvars:st', 'primvars:skel:jointIndices',
                             'primvars:skel:jointWeights')}

    def update(mesh, data, faces):
        used, mapping = np.unique(faces.ravel(), return_inverse=True)
        for name, rows in data.items():
            attr = mesh.GetPrim().GetAttribute(name)
            values = rows[used]
            if name.startswith('primvars:skel:'):
                values = values.ravel()
            attr.Set(type(attr.Get()).FromNumpy(np.ascontiguousarray(values)))
        mesh.GetFaceVertexCountsAttr().Set(Vt.IntArray([3] * len(faces)))
        mesh.GetFaceVertexIndicesAttr().Set(Vt.IntArray.FromNumpy(mapping.astype('i')))
        mesh.GetExtentAttr().Set(UsdGeom.PointBased.ComputeExtent(mesh.GetPointsAttr().Get()))

    # The cuts share UV triangles but their jaw shapes differ. Use the crew
    # chin for both and match the remaining neck boundary by atlas position.
    face, crew, tank = (meshes[name] for name in ('Skin', 'CrewSkin', 'TankSkin'))
    main, jaw, alternate = map(attributes, (face, crew, tank))
    faces = triangles(crew)
    xyz = jaw['points'][faces]
    select = (xyz[:, :, 1].min(1) > 1.54) & (xyz[:, :, 2].max(1) < -.075)
    select &= abs(xyz[:, :, 0]).max(1) < .073
    chin = faces[select]
    common = {tuple(uv): i for i, uv in enumerate(main['primvars:st'])}
    jaw_uv = jaw['primvars:st']
    ids = np.unique(chin)
    if len(set(map(tuple, jaw_uv[ids]))) != len(ids):
        raise ValueError('Ambiguous chin UVs')
    vertices = {tuple(jaw_uv[i]): i for i in ids}
    remap = np.arange(len(jaw_uv)) + len(main['points'])
    for uv, i in vertices.items():
        if uv in common:
            remap[i] = common[uv]
    combined = {name: np.concatenate((rows, jaw[name])) for name, rows in main.items()}
    update(face, combined, np.vstack((triangles(face), remap[chin])))
    update(crew, jaw, faces[~select])

    other = triangles(tank)
    lookup = np.array([vertices.get(tuple(uv), -1) for uv in alternate['primvars:st']])
    keys = {tuple(sorted(row)) for row in chin}
    remove = np.array([tuple(sorted(row)) in keys for row in lookup[other]])
    if remove.sum() != len(chin):
        raise ValueError('Missing matching sleeveless chin triangles')
    for name, values in alternate.items():
        values[lookup >= 0] = jaw[name][lookup[lookup >= 0]]
    update(tank, alternate, other[~remove])


def fit_player(source, destination):
    stage = Usd.Stage.Open(Usd.Stage.Open(str(source)).Flatten())
    root = stage.GetDefaultPrim()
    if root.GetCustomDataByKey('mensPortraitRevision'):
        raise ValueError('Supply an unmodified build 267 player')
    rig = UsdSkel.Skeleton.Get(stage, '/Athlete/Rig')
    joints = joint_positions(rig)
    meshes = {p.GetName(): UsdGeom.Mesh(p) for p in root.GetChildren() if p.IsA(UsdGeom.Mesh)}
    join_chin(meshes)
    face = meshes['Skin']
    mouth = mouth_landmarks(face)
    ears = ear_centers(points(face), joints)
    fit = face_fit(joints, mouth, ears, upper_gain=.12, lower_gain=.17,
                   projection=.0014, cheek_gain=.65)
    reshape_mesh(face, points(face), fit)
    soften_lip_normals(face)
    st = np.asarray(UsdGeom.PrimvarsAPI(face).GetPrimvar('st').Get())
    side = (st[:, 1] - .48316) / .0204
    height = (.90306 + .0047 * np.minimum(1, side**2) - st[:, 0]) / .0094
    soften_upper_border(face, points(face), side, height)
    finish_details(meshes, rig)
    bake_skin_zones(stage, joints['eyeR'][1], joints['head'][2],
                    destination / (source.stem + 'SkinZones.png'))
    root.SetCustomDataByKey('mensPortraitRevision', 268)
    write_model(stage, destination / source.name)


def finish(source, destination):
    destination.mkdir(parents=True, exist_ok=True)
    # Retain the wider men's brow silhouette and individual hair opacity.
    brow = np.array(Image.open(source / 'ManBrows.png').convert('RGBA'))
    detail = brow[:, :, :3].max(axis=2).astype(float)
    brow[:, :, :3] = np.clip(150 + 2.6 * detail, 0, 255).astype('uint8')[:, :, None]
    Image.fromarray(brow).save(destination / 'MenBrowFibres.png')
    with TemporaryDirectory() as temp:
        for name in SOURCES:
            model = 'Court' + name
            fit_player(source / (model + '.usdz'), destination)
            atlas = model + 'Skin.jpg'
            lip_color(source / atlas, Path(temp) / atlas)
            color_lip(Path(temp) / atlas, destination / atlas)
            print('Fitted', name, flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('destination', type=Path)
    args = parser.parse_args()
    if args.source.resolve() == args.destination.resolve():
        parser.error('Use separate source and destination directories')
    finish(args.source, args.destination)
