"""Fit a short swept hairline over Sara's rear scalp using her existing strand atlas."""

import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from pxr import Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt


def smooth(low, high, value):
    t = np.clip((value - low) / (high - low), 0, 1)
    return t * t * (3 - 2 * t)


def contour(points):
    x, y, z = points.T
    angle = np.arctan2(x, z + 0.045)
    side = np.abs(angle)
    edge = 1.614 + 0.034 * smooth(0.12, 1.08, side) + 0.050 * smooth(1.03, 1.58, side)
    edge += 0.0011 * np.cos(angle * 21) + 0.0006 * np.sin(angle * 55)
    return np.minimum(np.minimum(y - edge, (1.54 - side) * 0.06), z + 0.025)


def append(attribute, rows, array_type):
    source = np.array(attribute.Get())
    values = np.asarray(rows, dtype=source.dtype).reshape((-1,) + source.shape[1:])
    attribute.Set(array_type.FromNumpy(np.concatenate((source, values))))


def bake(skin, hair):
    points = np.array(skin.GetPointsAttr().Get())
    normals = np.array(skin.GetNormalsAttr().Get())
    faces = np.array(skin.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)
    skin_binding = UsdSkel.BindingAPI(skin.GetPrim())
    hair_binding = UsdSkel.BindingAPI(hair.GetPrim())
    skin_indices = np.array(skin_binding.GetJointIndicesPrimvar().Get()).reshape(-1, 4)
    skin_weights = np.array(skin_binding.GetJointWeightsPrimvar().Get()).reshape(-1, 4)
    distance = contour(points)
    offset = len(hair.GetPointsAttr().Get())
    new_points, new_normals, new_uv, indexes, weights, triangles = [], [], [], [], [], []

    def clipped(face):
        polygon = []
        for i, start in enumerate(face):
            end = face[(i + 1) % 3]
            a, b = distance[start], distance[end]
            if a >= 0:
                polygon.append((start, start, 0))
            if (a >= 0) != (b >= 0):
                polygon.append((start, end, a / (a - b)))
        return polygon

    vertices = {}
    for face in faces[(distance[faces] > 0).any(axis=1)]:
        polygon = clipped(face)
        outline = []
        for a, b, t in polygon:
            edge = (min(a, b), max(a, b))
            if edge in vertices:
                outline.append(vertices[edge])
                continue
            index = offset + len(new_points)
            vertices[edge] = index
            outline.append(index)
            point = points[a] * (1 - t) + points[b] * t
            normal = normals[a] * (1 - t) + normals[b] * t
            normal /= max(1e-6, np.linalg.norm(normal))
            x, height, z = point
            angle = np.arctan2(x, z + 0.045)
            flow = angle * (1 - 2.8 * (height - 1.64)) + 0.075 * np.sin((height - 1.64) * 36)
            new_uv.append((0.766 + 0.090 * flow, 0.14 + 4.07 * (height - 1.60)))
            new_points.append(point + normal * 0.0011)
            new_normals.append(normal)
            influence = {}
            for index, weight, fraction in [(skin_indices[a], skin_weights[a], 1 - t), (skin_indices[b], skin_weights[b], t)]:
                for joint, value in zip(index, weight * fraction):
                    influence[int(joint)] = influence.get(int(joint), 0) + float(value)
            strongest = sorted(influence, key=influence.get, reverse=True)[:4]
            total = sum(influence[j] for j in strongest)
            indexes.append(strongest + [0] * (4 - len(strongest)))
            weights.append([influence[j] / total for j in strongest] + [0] * (4 - len(strongest)))
        for i in range(1, len(polygon) - 1):
            triangles.extend([outline[0], outline[i], outline[i + 1]])

    if not new_points or not np.isfinite(new_points).all():
        raise ValueError("Invalid nape geometry")
    print(f"Added {len(triangles) // 3} scalp triangles behind Sara’s ears.")
    append(hair.GetPointsAttr(), new_points, Vt.Vec3fArray)
    append(hair.GetNormalsAttr(), new_normals, Vt.Vec3fArray)
    append(hair.GetFaceVertexCountsAttr(), [3] * (len(triangles) // 3), Vt.IntArray)
    append(hair.GetFaceVertexIndicesAttr(), triangles, Vt.IntArray)
    append(UsdGeom.PrimvarsAPI(hair.GetPrim()).GetPrimvar('st'), new_uv, Vt.Vec2fArray)
    append(hair_binding.GetJointIndicesPrimvar(), np.ravel(indexes), Vt.IntArray)
    append(hair_binding.GetJointWeightsPrimvar(), np.ravel(weights), Vt.FloatArray)
    all_points = np.array(hair.GetPointsAttr().Get())
    hair.GetExtentAttr().Set(Vt.Vec3fArray.FromNumpy(np.stack([all_points.min(0), all_points.max(0)])))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.source.resolve() == args.output.resolve():
        parser.error("Use separate source and output files")
    with TemporaryDirectory() as directory:
        folder = Path(directory)
        with ZipFile(args.source) as archive:
            archive.extractall(folder)
        layer = next(folder.glob('*.usdc'))
        stage = Usd.Stage.Open(str(layer))
        meshes = {prim.GetName(): UsdGeom.Mesh(prim) for prim in stage.Traverse() if prim.IsA(UsdGeom.Mesh)}
        bake(meshes['SaraSkin'], meshes['SaraHair'])
        updated = folder / 'SaraCourt.usdc'
        stage.GetRootLayer().Export(str(updated))
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(updated)), str(args.output.resolve())):
            raise RuntimeError("Unable to package Sara’s updated mesh")


if __name__ == "__main__":
    main()
