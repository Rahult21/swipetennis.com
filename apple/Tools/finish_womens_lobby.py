"""Fit the build 264 portrait refinements to the ten tour-rig women.

Pass the build 264 Players directory and a separate output directory.
Uses NumPy, Pillow, usd-core and Apple's USD command-line tools.
"""
import argparse
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np
from PIL import Image
from pxr import Usd, UsdGeom, UsdSkel, Vt

from fit_womens_portraits import mouth_landmarks
from refine_tour_fit import joint_positions, reshape_mesh, smooth


PLAYERS = ("Woman", "Mara", "IconPlayer", "Etta", "Zuri", "Lina", "Bea", "Sylvie", "Tessa", "Faye")


def points(mesh):
    return np.array(mesh.GetPointsAttr().Get(), dtype=np.float64)


def face_fit(joints, mouth, ears, upper_gain=.27, lower_gain=.21, projection=.0019, cheek_gain=1):
    middle, left, right = mouth
    half = (right[0]-left[0])/2
    eye = joints["eyeR"]

    def fit(p):
        out = p.copy()
        x, y, z = p.T
        side = abs(x-middle[0])
        lateral = np.clip(side/half, 0, 1)
        corner = np.where((x < middle[0])[:, None], left, right)
        seam = middle[1] + lateral**2*(corner[:, 1]-middle[1])
        depth = middle[2] + lateral**2*(corner[:, 2]-middle[2])
        dy = y-seam
        lip = (1-smooth(.72, 1.12, lateral))*(1-smooth(.006, .017, abs(dy)))
        lip *= 1-smooth(.002, .014, z-depth)
        roll = smooth(.0001, .003, abs(dy))
        out[:, 1] += dy*lip*np.where(dy > 0, upper_gain, lower_gain)
        out[:, 2] -= projection*lip*roll
        # Carry the upper lip into the philtrum and retain both peaks of the bow.
        philtrum = np.exp(-((dy-.010)/.005)**2-(side/(half*.48))**2)
        out[:, 2] -= .00075*philtrum*(1-smooth(.002, .012, z-depth))
        cheek = np.exp(-((side-1.46*eye[0])/.022)**2-((y-eye[1]+.044)/.022)**2)
        cheek *= cheek_gain * (1-smooth(eye[2]+.005, eye[2]+.041, z))
        out[:, 2] -= .0028*cheek
        out[:, 0] += .0011*np.sign(x)*cheek
        for sign, (ex, ey, ez) in ears.items():
            # Work on the athlete's existing pinna, preserving the ear silhouette and atlas.
            u, v = (z-ez)/.0155, (y-ey)/.025
            edge = smooth(ex-.013, ex-.003, sign*x)
            concha = np.exp(-((u+.12)/.37)**2-((v+.06)/.39)**2)
            rim = np.exp(-((np.hypot(u*.93, v)-.74)/.17)**2)
            ridge = np.exp(-((u-.12-.17*v)/.20)**2-((v-.13)/.52)**2)
            out[:, 0] += sign*edge*(.0025*rim+.0018*ridge-.0027*concha)
        return out
    return fit


def fit_brows(mesh):
    p = points(mesh)
    # Follow the arch of each fitted brow independently. The outer third narrows.
    for sign in (-1, 1):
        side = np.flatnonzero(sign*p[:, 0] > 0)
        x, y = sign*p[side, 0], p[side, 1]
        u = (x-x.min())/np.ptp(x)
        line = np.polyval(np.polyfit(u, y, 3), u)
        p[side, 1] += (y-line)*(.36-.51*smooth(.54, 1, u))
        p[side, 1] += .0009*np.sin(np.pi*u)-.0012*smooth(.75, 1, u)
    mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(p.astype('f')))


def fit_lashes(mesh, rig):
    p = points(mesh)
    binding = UsdSkel.BindingAPI(mesh)
    slot = np.array(binding.GetJointIndicesPrimvar().Get()).reshape(len(p), -1)
    weights = np.array(binding.GetJointWeightsPrimvar().Get()).reshape(slot.shape)
    names = np.array([n.rsplit('/', 1)[-1] for n in rig.GetJointsAttr().Get()])
    upper = (weights*np.isin(names[slot], ['lidTopL', 'lidTopR'])).sum(1)
    lower = (weights*np.isin(names[slot], ['lidBottomL', 'lidBottomR'])).sum(1)
    x = abs(p[:, 0])
    outer = smooth(x.min(), x.max(), x)
    # Forward-most vertices on each fitted lash card carry its free ends.
    reach = np.zeros(len(p))
    for i in range(len(p)):
        nearby = (abs(x-x[i]) < .0055) & (abs(p[:, 1]-p[i, 1]) < .006)
        z = p[nearby, 2]
        reach[i] = np.clip((z.max()-p[i, 2])/max(.0025, np.ptp(z)), 0, 1)
    p[:, 1] += reach**2*((.0018+.0024*outer)*upper-.0007*lower)
    p[:, 2] -= reach*(.0016*upper+.0007*lower)
    p[:, 0] += np.sign(p[:, 0])*.0018*outer*upper*reach
    mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(p.astype('f')))


def calibrate_eyes(mesh, rig):
    p = points(mesh)
    uv_attr = UsdGeom.PrimvarsAPI(mesh).GetPrimvar('st')
    uv = np.array(uv_attr.Get())
    paths = list(rig.GetJointsAttr().Get())
    bind = np.array(rig.GetBindTransformsAttr().Get())
    rest = np.array(rig.GetRestTransformsAttr().Get())
    for sign, name, tile in [(-1, 'eyeL', [.705, .704]), (1, 'eyeR', [.295, .296])]:
        ids = np.flatnonzero(sign*p[:, 0] > 0)
        local = p[ids]
        pivot = (local.max(0)+local.min(0))*.5
        # Each half of the eye atlas contains one iris. Project its circular
        # pigment in millimetres on the front of the athlete's own curved globe.
        center = local[np.linalg.norm(uv[ids]-tile, axis=1).argmin()]
        delta = local[:, :2]-center[:2]
        width = np.ptp(local[:, 0])
        target = tile + delta * np.array([sign, 1]) * (0.216/(width*.32))
        blend = (1-smooth(.009, .016, np.linalg.norm(delta, axis=1)))*(1-smooth(.001, .010, local[:, 2]-center[2]))
        uv[ids] += (target-uv[ids])*blend[:, None]
        i = next(i for i, path in enumerate(paths) if path.endswith('/'+name))
        bind[i, 3, :3] = pivot
        rest[i] = bind[i] @ np.linalg.inv(bind[paths.index(paths[i].rsplit('/', 1)[0])])
    uv_attr.Set(Vt.Vec2fArray.FromNumpy(uv.astype('f')))
    rig.GetBindTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(bind))
    rig.GetRestTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(rest))


def feather_roots(mesh):
    p = points(mesh)
    st = np.asarray(UsdGeom.PrimvarsAPI(mesh).GetPrimvar('st').Get())
    if len(p) % 24 or not np.allclose(st[:, 0].reshape(-1, 3), [0, .5, 1]):
        raise ValueError('Unexpected hairline ribbon topology')
    # The existing ribbons already follow the parting/curls. Narrow each about
    # its centreline towards the temples, leaving its distinct growth direction.
    rows = p.reshape(-1, 8, 3, 3)
    center = rows[:, :, 1:2].copy()
    x = abs(center[:, 0, 0, 0])
    temple = smooth(.42, .96, x/x.max())
    scale = (.94-.54*temple)[:, None, None, None]
    rows[:] = center+(rows-center)*scale
    mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(p.astype('f')))


def join_shoulders(meshes):
    # The tour shirts are split at material boundaries. Agree on skinning
    # and surface normals for coincident seam vertices while retaining all UVs.
    seams = {}
    data = {}
    for name in ('Shirt', 'Sleeves', 'SidePanel'):
        mesh = meshes[name]
        p = points(mesh)
        binding = UsdSkel.BindingAPI(mesh)
        slots = np.array(binding.GetJointIndicesPrimvar().Get()).reshape(len(p), -1)
        weights = np.array(binding.GetJointWeightsPrimvar().Get()).reshape(slots.shape)
        data[name] = mesh, np.array(mesh.GetNormalsAttr().Get()), slots, weights
        for i in np.flatnonzero((p[:, 1] > 1.26) & (abs(p[:, 0]) > .085)):
            seams.setdefault(tuple(p[i].round(5)), []).append((name, i))
    joins = 0
    for row in seams.values():
        if len({name for name, _ in row}) < 2 or not any(name == 'Sleeves' for name, _ in row):
            continue
        joins += 1
        normal = np.mean([data[n][1][i] for n, i in row], axis=0)
        normal /= max(1e-9, np.linalg.norm(normal))
        influence = {}
        for n, i in row:
            for j, w in zip(data[n][2][i], data[n][3][i]):
                influence[j] = influence.get(j, 0)+w
        top = sorted(influence, key=influence.get, reverse=True)[:4]
        common = np.array([influence[j] for j in top])
        for n, i in row:
            data[n][1][i] = normal
            data[n][2][i] = 0
            data[n][3][i] = 0
            data[n][2][i, :len(top)] = top
            data[n][3][i, :len(top)] = common/common.sum()
    if not joins:
        raise ValueError('No matching sleeve seams')
    for mesh, normals, slots, weights in data.values():
        mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normals))
        binding = UsdSkel.BindingAPI(mesh)
        binding.GetJointIndicesPrimvar().Set(Vt.IntArray.FromNumpy(slots.ravel()))
        binding.GetJointWeightsPrimvar().Set(Vt.FloatArray.FromNumpy(weights.ravel()))


def ear_centers(skin, joints):
    ears = {}
    for sign in (-1, 1):
        side = skin[(sign*skin[:, 0] > .058) & (abs(skin[:, 1]-joints['eyeR'][1]+.015) < .029)
                    & (abs(skin[:, 2]-joints['head'][2]) < .045)]
        ear = side[sign*side[:, 0] > np.quantile(sign*side[:, 0], .75)]
        ears[sign] = [sign*ear[:, 0].mean(), *np.median(ear[:, 1:], axis=0)]
    return ears


def finish_details(meshes, rig):
    fit_brows(meshes['Brows'])
    fit_lashes(meshes['Lashes'], rig)
    calibrate_eyes(meshes['Eyes'], rig)
    feather_roots(meshes['HairlineFibres'])
    join_shoulders(meshes)
    for name in ('Brows','Lashes','HairlineFibres'):
        p = points(meshes[name])
        meshes[name].GetExtentAttr().Set(Vt.Vec3fArray.FromNumpy(np.array([p.min(0),p.max(0)], dtype='f')))


def finish(source, destination):
    original = Usd.Stage.Open(str(source))
    stage = Usd.Stage.Open(original.Flatten())
    root = stage.GetDefaultPrim()
    if root.GetCustomDataByKey('womensPortraitRevision'):
        raise ValueError('Supply a build 264 input')
    rig = UsdSkel.Skeleton.Get(stage, '/Athlete/Rig')
    meshes = {prim.GetName(): UsdGeom.Mesh(prim) for prim in root.GetChildren() if prim.IsA(UsdGeom.Mesh)}
    joints = joint_positions(rig)
    skin = points(meshes['CrewSkin'])
    ears = ear_centers(skin, joints)
    fit = face_fit(joints, mouth_landmarks(meshes['CrewSkin']), ears)
    for name in ('CrewSkin', 'TankSkin'):
        reshape_mesh(meshes[name], points(meshes[name]), fit)
    finish_details(meshes, rig)
    root.SetCustomDataByKey('womensPortraitRevision', 265)
    write_model(stage, destination)


def write_model(stage, destination):
    with TemporaryDirectory() as temp:
        folder = Path(temp)
        stage.GetRootLayer().Export(str(folder/'athlete.usda'))
        subprocess.run(['usdcat', 'athlete.usda', '-o', 'athlete.usdc'], cwd=folder, check=True)
        subprocess.run(['usdzip', 'model.usdz', 'athlete.usdc'], cwd=folder, check=True)
        destination.write_bytes((folder/'model.usdz').read_bytes())


def textures(source, dest):
    # Add interleaved hairs to the existing four lash bands. Keep transparent
    # gutters, and keep the original variation in the lower and upper margins.
    lash = np.array(Image.open(source/'CourtLashes.png').convert('RGBA'))
    alpha = lash[:, :, 3].copy()
    lash[:, 2:, 3] = np.maximum(alpha[:, 2:], (.70*alpha[:, :-2]).astype('uint8'))
    shifted = (alpha[:, 2:] < 10) & (alpha[:, :-2] > 10)
    lash[:, 2:, :3][shifted] = lash[:, :-2, :3][shifted]
    Image.fromarray(lash).save(dest/'WomenLashes.png')
    brow = np.array(Image.open(source/'WomanBrows.png').convert('RGBA'))
    detail = np.max(brow[:, :, :3], axis=2).astype(float)
    value = np.clip(150+2.6*detail, 0, 255).astype('uint8')
    brow[:, :, :3] = value[:, :, None]
    Image.fromarray(brow).save(dest/'WomenBrowFibres.png')
    base = np.array(Image.open(source/'GroomUndercoat.png').convert('RGBA'))
    h, w = base.shape[:2]
    y, x = np.mgrid[0:h, 0:w]
    az = 2*np.pi*(x+.5)/w
    temple = smooth(.35, 1.4, np.minimum(az, 2*np.pi-az))
    front = 1-smooth(1.45, 1.85, np.minimum(az, 2*np.pi-az))
    stagger = .5+.27*np.sin(161*az)+.23*np.sin(293*az+.4)
    depth = (y+.5)/h
    coverage = smooth(.003, .041, depth-stagger*(.008+.02*temple))
    base[:, :, 3] = np.round(base[:, :, 3]*(1-front+front*coverage)).astype('uint8')
    Image.fromarray(base).save(dest/'WomenHairRoots.png')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('destination', type=Path)
    args = parser.parse_args()
    if args.source.resolve() == args.destination.resolve():
        parser.error('Use separate source and destination directories')
    args.destination.mkdir(exist_ok=True, parents=True)
    textures(args.source, args.destination)
    for player in PLAYERS:
        filename = 'Court'+player+'.usdz'
        finish(args.source/filename, args.destination/filename)
        print('Fitted', player, flush=True)
