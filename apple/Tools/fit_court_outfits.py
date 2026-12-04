"""Fit the approved crew-neck jerseys and skort waistbands.

Pass the build 155 Players directory and a separate output directory.
Requires NumPy and usd-core. Only the eight named avatars are copied.
"""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from pxr import Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt

from refine_tour_fit import joint_positions, smooth
from tour_finishing import set_skirt_and_guides

MEN = ("Finn", "Remy", "Ellis")
WOMEN = ("Mara", "Sylvie", "Faye", "Lina", "Bea")


def vertices(mesh):
    count = len(mesh.GetPointsAttr().Get())
    skin = UsdSkel.BindingAPI(mesh.GetPrim())
    ids = np.asarray(skin.GetJointIndicesPrimvar().Get()).reshape(count, -1)
    weights = np.asarray(skin.GetJointWeightsPrimvar().Get()).reshape(count, -1)
    uv = UsdGeom.PrimvarsAPI(mesh).GetPrimvar("st").Get()
    return [(np.array(pos), np.array(normal), np.array(st),
             {int(joint): float(w) for joint, w in zip(keys, amounts) if w > 0})
            for pos, normal, st, keys, amounts in zip(
                mesh.GetPointsAttr().Get(), mesh.GetNormalsAttr().Get(), uv, ids, weights)]


def interpolate(a, b, amount):
    p, n, uv = (u + (v-u)*amount for u, v in zip(a[:3], b[:3]))
    weights = {}
    for vertex, factor in ((a, 1-amount), (b, amount)):
        for joint, weight in vertex[3].items():
            weights[joint] = weights.get(joint, 0) + factor*weight
    return p, n, uv, weights


def split(face, signed_distance):
    inside, outside = [], []
    previous = face[-1]
    a = signed_distance(previous[0])
    for current in face:
        b = signed_distance(current[0])
        if (a > 0) != (b > 0):
            edge = interpolate(previous, current, a/(a-b))
            inside.append(edge)
            outside.append(edge)
        (outside if b > 0 else inside).append(current)
        previous, a = current, b
    return inside, outside


def triangulate(vertices):
    for i in range(1, len(vertices)-1):
        yield vertices[0], vertices[i], vertices[i+1]


def write_mesh(mesh, triangles):
    points, normals, uv, joints, weights, indices = [], [], [], [], [], []
    cache = {}
    for triangle in triangles:
        if np.linalg.norm(np.cross(triangle[1][0]-triangle[0][0],
                                   triangle[2][0]-triangle[0][0])) < 1e-9:
            continue
        for point, normal, st, skin in triangle:
            normal = normal/max(np.linalg.norm(normal), 1e-8)
            binding = sorted(skin.items(), key=lambda pair: (-pair[1], pair[0]))[:4]
            key = (*point, *normal, *st, *binding)
            if key not in cache:
                cache[key] = len(points)
                points.append(point)
                normals.append(normal)
                uv.append(st)
                total = sum(w for _, w in binding)
                joints.extend([i for i, _ in binding] + [0]*(4-len(binding)))
                weights.extend([w/total for _, w in binding] + [0]*(4-len(binding)))
            indices.append(cache[key])

    points = np.asarray(points, dtype="f")
    mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(points))
    mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(np.asarray(normals, dtype="f")))
    mesh.GetFaceVertexCountsAttr().Set(Vt.IntArray([3]*(len(indices)//3)))
    mesh.GetFaceVertexIndicesAttr().Set(Vt.IntArray(indices))
    mesh.GetExtentAttr().Set(Vt.Vec3fArray.FromNumpy(np.array([points.min(0), points.max(0)])))
    UsdGeom.PrimvarsAPI(mesh).GetPrimvar("st").Set(Vt.Vec2fArray.FromNumpy(np.asarray(uv, dtype="f")))
    skin = UsdSkel.BindingAPI(mesh.GetPrim())
    skin.GetJointIndicesPrimvar().Set(Vt.IntArray(joints))
    skin.GetJointWeightsPrimvar().Set(Vt.FloatArray(weights))


def fit_jersey(stage, rig):
    meshes = {name: UsdGeom.Mesh.Get(stage, "/Athlete/"+name)
              for name in ("Tank", "TankSkin", "TankBinding")}
    joints = joint_positions(rig)
    shoulder, neck = joints["upperArmR"], joints["neck"]

    def opening(point):
        x, y, z = point
        height = y-shoulder[1]
        # End the shoulder panel at the socket and keep the edge nearly
        # vertical down the upper armhole, filling in the low scoop.
        shoulder_edge = shoulder[0]+np.interp(height,
            [-.190, -.151, -.104, -.059, -.024, .015, .066, .115],
            [-.023, .018, .041, .029, .015, -.002, -.004, -.010])
        front = 1-smooth(-.026, .025, z-neck[2])
        collar = neck[1]+.017-(.022+.048*front)*np.exp(-(x/.073)**4)
        return max(abs(x)-shoulder_edge, y-collar, shoulder[1]-.185-y)

    hip = joints["pelvis"][1]
    hem = hip + .027

    def shape(vertex):
        point, normal, st, skin = vertex
        x, y, z = point
        level = (y-hip)/(shoulder[1]-hip)
        amount = 1-smooth(.77,.98,level)
        # Feather the new chest outline back to the shared armhole
        # vertices so the fabric cannot pull away from the exposed skin.
        armhole = smooth(.54,.68,level)*(1-smooth(.002,.031,-opening(point)))
        amount *= 1-armhole
        scale = shoulder[0]/.18
        if amount > 0:
            levels = [0,.17,.40,.58,.76,.90]
            width = scale*np.interp(level, levels, [.205,.193,.159,.165,.185,.190])
            front = np.interp(level, levels, [.140,.143,.131,.140,.157,.154])
            back = np.interp(level, levels, [.108,.103,.092,.098,.099,.094])
            angle = np.arctan2(x/.173, (.01-z)/(.135 if z < .01 else .090))
            radial = width*np.sin(angle)
            depth = .01-(front if z < .01 else back)*np.cos(angle)
            point = point+amount*(np.array([radial,y,depth])-point)
            n = np.array([np.sin(angle), -.13, -np.cos(angle)])
            normal = normal*(1-amount)+n*amount
        return point, normal, st, skin

    def tex(vertex):
        point, normal, _, skin = vertex
        x, y, z = point
        return point, normal, np.array([np.arctan2(x, -.014-z)/(2*np.pi)+.5,
                                       (y-joints["pelvis"][1])*2]), skin

    fabric, trim, bare = [], [], []
    for name, mesh in meshes.items():
        source = vertices(mesh)
        indices = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)
        for corners in indices:
            face = [source[i] for i in corners]
            if name != "TankSkin":
                # The original trim is now in the middle of the continuous jersey.
                field, _ = split(face, lambda point: hem-point[1])
                fabric.extend(triangulate([shape(v) for v in field]))
                continue
            covered, exposed = split(face, opening)
            bare.extend(triangulate(exposed))
            if covered:
                field, edge = split(covered, lambda p: opening(p)+.004)
                fabric.extend(triangulate([shape(tex(v)) for v in field]))
                trim.extend(triangulate([shape(tex(v)) for v in edge]))
    write_mesh(meshes["Tank"], fabric)
    write_mesh(meshes["TankBinding"], trim)
    write_mesh(meshes["TankSkin"], bare)


def fit_waist(stage, rig, name):
    skirt = UsdGeom.Mesh.Get(stage, "/Athlete/Skort")
    points = np.asarray(skirt.GetPointsAttr().Get(), dtype=float)
    uv = np.asarray(UsdGeom.PrimvarsAPI(skirt).GetPrimvar("st").Get())
    rim = points[uv[:, 1] == 0]
    waist = np.median(rim[:, 1])
    centre_z = (rim[:, 2].min()+rim[:, 2].max())/2
    depth = np.maximum(0, waist-points[:, 1])
    join = 1-smooth(.030, .116, depth)
    fitted = points.copy()
    # Hide the top edge under the jersey, easing back into the free pleats.
    # The drape pivots must track the fitted vertices through live animation.
    full_tuck = name in ("Mara", "Sylvie")
    fitted[:, 0] *= 1-(.19 if full_tuck else .12)*join
    fitted[:, 2] -= (points[:, 2]-centre_z)*(.23 if full_tuck else .16)*join
    fitted[:, 1] -= (.036 if full_tuck else .026)*join
    set_skirt_and_guides(skirt, rig, fitted)


def bake(source, destination, name):
    with TemporaryDirectory() as folder:
        with ZipFile(source) as archive:
            archive.extractall(folder)
        layer = next(Path(folder).glob("*.usdc"))
        stage = Usd.Stage.Open(str(layer))
        root = stage.GetDefaultPrim()
        if root.GetCustomDataByKey("courtOutfitFit"):
            raise ValueError(f"{source.name} already has the Court outfit fit")
        rig = UsdSkel.Skeleton.Get(stage, "/Athlete/Rig")
        if name in MEN:
            fit_jersey(stage, rig)
        else:
            fit_waist(stage, rig, name)
        root.SetCustomDataByKey("courtOutfitFit", 1)
        stage.GetRootLayer().Save()
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(layer)), str(destination)):
            raise RuntimeError(f"Unable to package {destination.name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.source.resolve() == args.output.resolve():
        raise ValueError("Use a separate output directory")
    args.output.mkdir(parents=True, exist_ok=True)
    for name in MEN + WOMEN:
        filename = "Court"+name+".usdz"
        bake(args.source / filename, args.output / filename, name)
