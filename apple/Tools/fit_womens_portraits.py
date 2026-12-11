"""Sculpt five finished tour faces and their tied hair.

Run with NumPy and usd-core: python fit_womens_portraits.py PLAYER_DIR OUTPUT_DIR
Use separate source and destination directories.
"""

import argparse
from dataclasses import dataclass
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from pxr import Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt

from refine_tour_fit import joint_positions, reshape_mesh, smooth
from tour_hair import GROOM_MESHES


@dataclass(frozen=True)
class Portrait:
    # Cheek locations and offsets in millimetres.
    cheek_width: float
    cheek_drop: float
    cheek_depth: float
    cheek_spread: float
    jaw_spread: float
    # Lip heights are fractional gains about the seam. Lip roll is in mm.
    upper: float
    lower: float
    lip_roll: float
    mouth_spread: float
    upper_recess: float


PORTRAITS = {
    "Sylvie": Portrait(47, 38, 6.8, 5.6, 2.8, -.04, .38, 2.5, 2.4, 0.6),
    "IconPlayer": Portrait(49, 32, 6.3, 5.1, 2.0, -.12, .32, 2.3, 3.7, 0.8),  # Ria
    "Etta": Portrait(52, 45, 5.8, 7.2, 4.4, .04, .33, 2.0, 3.3, 0.3),
    "Woman": Portrait(44, 39, 8.0, 6.3, 3.8, -.07, .48, 2.8, 3.4, 0.6),  # Asha
    "Faye": Portrait(48, 43, 6.4, 5.3, 3.4, -.09, .52, 2.8, 4.0, 0.4),
}
FACE_SKIN = ("TankSkin", "CrewSkin")


@dataclass(frozen=True)
class HairStyle:
    # Lateral bend at mid-length and tip, tip lift and backsweep (mm).
    mid_bend: float
    tip_bend: float
    lift: float
    sweep: float
    fullness: float
    # Upper crown: side sweep (mm), extra head width, lift and side tilt (mm).
    crown_bend: float
    crown_width: float
    crown_lift: float
    crown_tilt: float


HAIR = {
    "Sylvie": HairStyle(20, 65, -8, -16, .08, 12, .10, 2, 6),
    "IconPlayer": HairStyle(-23, -48, 36, 14, -.16, -19, .07, 3, -10),
    "Etta": HairStyle(-9, -13, 54, -8, 1.12, 0, .28, 6, 0),
    "Woman": HairStyle(8, 30, -28, -30, -.14, 4, .09, -3, 2),
    "Faye": HairStyle(-44, 21, 10, 4, .36, 20, .15, 3, 13),
}


def mouth_landmarks(mesh):
    # Corresponding vertices in the shared skin atlas. The skeleton's lip
    # controls are offset from the surface and cannot locate the mouth seam.
    uv = np.asarray(UsdGeom.PrimvarsAPI(mesh).GetPrimvar("st").Get())
    points = np.asarray(mesh.GetPointsAttr().Get(), dtype=np.float64)
    targets = ((.90306, .48316), (.90784, .50268), (.90778, .46364))
    return np.array([points[np.argmin(np.linalg.norm(uv - target, axis=1))] for target in targets])


def fit_face(points, joints, mouth, profile):
    x, y, z = points.T
    eye = (joints["eyeR"][1] + joints["eyeL"][1]) / 2
    middle, left, right = mouth
    half_width = (right[0] - left[0]) / 2
    corner_fraction = smooth(0, half_width, abs(x - middle[0]))
    seam = middle[1] + corner_fraction * ((left[1] + right[1]) / 2 - middle[1])
    across = abs(x)
    direction = np.tanh(x / .017)

    # Place volume on the front cheek and jaw. Fade below the lash line
    # and toward the ears and neck so adjacent meshes keep their fit.
    front = 1 - smooth(-.102, -.054, z)
    cheek = np.exp(-((across - .001 * profile.cheek_width) / .024)**2
                   - ((y - eye + .001 * profile.cheek_drop) / .026)**2)
    cheek *= front * smooth(.017, .037, across) * (1 - smooth(eye - .041, eye - .022, y))
    cheek *= smooth(eye - .112, eye - .094, y) * (1 - smooth(.065, .089, across))
    jaw = np.exp(-((across - .051) / .030)**2 - ((y - middle[1] - .007) / .033)**2)
    jaw *= front * smooth(.022, .038, across) * smooth(middle[1] - .044, middle[1] - .024, y)
    jaw *= 1 - smooth(eye - .044, eye - .031, y)

    # Add upper and lower vermilion independently. Anchor the center of
    # the seam so both lips still close, and taper into the mouth corners.
    from_seam = y - seam
    surface_depth = middle[2] + corner_fraction * ((left[2] + right[2]) / 2 - middle[2])
    lip_front = (1 - smooth(.003, .013, z - surface_depth)) * (1 - smooth(.012, .020, abs(from_seam)))
    lip = np.exp(-(across / half_width)**4 - (from_seam / .014)**2) * lip_front
    upper_share = smooth(-.002, .002, from_seam)
    height = profile.lower + (profile.upper - profile.lower) * upper_share
    # The original vermilion already traces the philtral peaks. Keep that
    # border continuous and reserve the forward roll for the lower lip.
    roll = profile.lip_roll * (.48 + .52 * smooth(.0008, .0045, abs(from_seam)))
    roll += (-profile.upper_recess - roll) * smooth(0, .006, from_seam)
    corner = np.exp(-((across - half_width) / .010)**2 - (from_seam / .008)**2) * lip_front

    result = points.copy()
    result[:, 0] += .001 * direction * (profile.cheek_spread * cheek + profile.jaw_spread * jaw
                                         + profile.mouth_spread * corner)
    result[:, 1] += height * from_seam * lip
    result[:, 2] -= .001 * (profile.cheek_depth * cheek + .34 * profile.jaw_spread * jaw
                            + roll * lip)
    return result


def bind_upper_lip(mesh, skeleton, points, mouth):
    binding = UsdSkel.BindingAPI(mesh)
    slots = binding.GetJointIndicesPrimvar()
    weights = binding.GetJointWeightsPrimvar()
    indices = np.array(slots.Get()).reshape(len(points), -1)
    values = np.array(weights.Get()).reshape(indices.shape)
    names = [path.rsplit("/", 1)[-1] for path in skeleton.GetJointsAttr().Get()]
    upper, jaw, left, right = [names.index(j) for j in ("upperLip", "jaw", "lipCornerL", "lipCornerR")]
    center, corner_l, corner_r = mouth
    x, y, z = (points - center).T
    width = (corner_r[0] - corner_l[0]) / 2
    lateral = abs(x) / width
    # Upper and lower mucosal margins double back at the same position.
    # Their original jaw weighting distinguishes the lower, mobile margin.
    jaw_share = (values * (indices == jaw)).sum(axis=1)
    blend = (1 - smooth(.23, .42, jaw_share)) * (1 - smooth(.95, 1.55, lateral))
    blend *= (1 - smooth(.014, .027, abs(y))) * (1 - smooth(.011, .024, z))
    # The original rig assigns the corner control most of the upper lip
    # only a few mm from center. Distribute its pull across the full width.
    side_share = .88 * smooth(.05, 1.10, lateral)
    for i in np.flatnonzero(blend > 0):
        original = {int(j): float(w) for j, w in zip(indices[i], values[i]) if w > 0}
        influenced = sum(original.get(j, 0) for j in (upper, jaw, left, right))
        if influenced == 0:
            continue
        moved = blend[i] * influenced
        for j in (upper, jaw, left, right):
            original[j] = original.get(j, 0) * (1 - blend[i])
        side = right if x[i] > 0 else left
        original[side] += moved * side_share[i]
        original[upper] += moved * (1 - side_share[i])
        strongest = sorted(original.items(), key=lambda item: -item[1])[:indices.shape[1]]
        total = sum(w for _, w in strongest)
        indices[i] = 0
        values[i] = 0
        for k, (j, w) in enumerate(strongest):
            indices[i, k] = j
            values[i, k] = w / total
    slots.Set(Vt.IntArray.FromNumpy(indices.ravel()))
    weights.Set(Vt.FloatArray.FromNumpy(values.ravel()))


def fit_hair(stage, skeleton, joints, style):
    core = UsdGeom.Mesh.Get(stage, "/Athlete/PonyCore")
    points = np.asarray(core.GetPointsAttr().Get())
    length_uv = np.asarray(UsdGeom.PrimvarsAPI(core).GetPrimvar("st").Get())[:, 1]
    guide = np.array([points[length_uv == level].mean(axis=0) for level in np.unique(length_uv)])
    tie = joints["tailBase"]

    def distance(p):
        return tie[1] - p[:, 1] + .4 * (p[:, 2] - tie[2])

    stations = distance(guide)
    if np.any(np.diff(stations) <= 0):
        raise ValueError("Expected a continuous root-to-tip ponytail guide")

    def tail(p):
        along = distance(p)
        t = smooth(.12 * stations[-1], stations[-1], along)
        arc = np.sin(np.pi * t)
        result = p.copy()
        for axis in (0, 2):
            center = np.interp(along, stations, guide[:, axis])
            result[:, axis] += (p[:, axis] - center) * style.fullness * arc
        result[:, 0] += .001 * (style.mid_bend * arc + style.tip_bend * t)
        result[:, 1] += .001 * style.lift * t
        result[:, 2] += .001 * style.sweep * t
        return result

    band = UsdGeom.Mesh.Get(stage, "/Athlete/Headband")
    band_top = float(np.max(np.asarray(band.GetPointsAttr().Get())[:, 1]))

    def crown(p):
        weight = smooth(band_top + .004, band_top + .072, p[:, 1])
        result = p.copy()
        result[:, 0] += weight * (.001 * style.crown_bend + style.crown_width * p[:, 0])
        result[:, 1] += .001 * weight * (style.crown_lift + style.crown_tilt * np.tanh(p[:, 0] / .042))
        return result

    names = [path.rsplit("/", 1)[-1] for path in skeleton.GetJointsAttr().Get()]
    tail_joints = [names.index("tailBase"), names.index("tailTip")]
    for child in stage.GetDefaultPrim().GetChildren():
        if not child.IsA(UsdGeom.Mesh):
            continue
        mesh = UsdGeom.Mesh(child)
        binding = UsdSkel.BindingAPI(mesh)
        indices = np.asarray(binding.GetJointIndicesPrimvar().Get()).reshape(-1, 4)
        weights = np.asarray(binding.GetJointWeightsPrimvar().Get()).reshape(-1, 4)
        follows_tail = (np.isin(indices, tail_joints) & (weights > 0)).any(axis=1)
        is_groom = child.GetName() in GROOM_MESHES
        if follows_tail.any() or is_groom:
            def fit(p):
                result = crown(p) if is_groom else p.copy()
                result[follows_tail] = tail(p[follows_tail])
                return result
            reshape_mesh(mesh, np.asarray(mesh.GetPointsAttr().Get(), dtype=np.float64), fit)
    offsets = {name: crown(p[None, :])[0] - p for name, p in joints.items()
               if name.startswith("groomCrown")}
    offsets["tailTip"] = tail(joints["tailTip"][None, :])[0] - joints["tailTip"]
    return offsets


def fit_asset(source, output, profile, hair):
    with TemporaryDirectory() as folder:
        with ZipFile(source) as package:
            root = Path(folder) / package.namelist()[0]
            package.extractall(folder)
        stage = Usd.Stage.Open(str(root))
        athlete = stage.GetDefaultPrim()
        if athlete.GetCustomDataByKey("portraitFitRevision") is not None:
            raise ValueError(f"{source.name} already has a portrait fit. Start from the original rig.")
        skeleton = UsdSkel.Skeleton.Get(stage, "/Athlete/Rig")
        joints = joint_positions(skeleton)
        mouth = mouth_landmarks(UsdGeom.Mesh.Get(stage, "/Athlete/TankSkin"))

        def fit(points):
            return fit_face(points, joints, mouth, profile)

        for name in FACE_SKIN:
            mesh = UsdGeom.Mesh.Get(stage, "/Athlete/" + name)
            points = np.asarray(mesh.GetPointsAttr().Get(), dtype=np.float64)
            reshape_mesh(mesh, points, fit)
            bind_upper_lip(mesh, skeleton, points, mouth)

        # Translate the existing expression controls by the surface offsets
        # at the landmarks they drive, preserving their authored lever arms.
        landmarks = {"upperLip": mouth[0] + [0, .005, -.003],
                     "lipCornerL": mouth[1], "lipCornerR": mouth[2],
                     "cheekL": joints["cheekL"], "cheekR": joints["cheekR"]}
        offsets = {name: fit(p[None, :])[0] - p for name, p in landmarks.items()}
        offsets.update(fit_hair(stage, skeleton, joints, hair))
        paths = list(skeleton.GetJointsAttr().Get())
        indices = {path: i for i, path in enumerate(paths)}
        bind = np.asarray(skeleton.GetBindTransformsAttr().Get()).copy()
        rest = np.asarray(skeleton.GetRestTransformsAttr().Get()).copy()
        for i, path in enumerate(paths):
            name = path.rsplit("/", 1)[-1]
            if name in offsets:
                bind[i, 3, :3] += offsets[name]
                rest[i] = bind[i] @ np.linalg.inv(bind[indices[path.rsplit("/", 1)[0]]])
        skeleton.GetBindTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(bind))
        skeleton.GetRestTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(rest))
        athlete.SetCustomDataByKey("portraitFitRevision", 2)
        stage.GetRootLayer().Save()
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(root)), str(output)):
            raise RuntimeError(f"Could not package {output}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    if args.source.resolve() == args.destination.resolve():
        parser.error("Choose separate source and destination directories.")
    args.destination.mkdir(parents=True, exist_ok=True)
    for name, profile in PORTRAITS.items():
        filename = f"Court{name}.usdz"
        fit_asset(args.source / filename, args.destination / filename, profile, HAIR[name])
