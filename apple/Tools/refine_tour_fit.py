"""Refine the clothed silhouettes of the sculpted tour roster in bind space.

Run with NumPy and usd-core: python refine_tour_fit.py SCULPTED_DIR PLAYER_DIR
Use separate source and destination directories.
"""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np
from pxr import Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt

from sculpt_tour_roster import PROFILES, WAIST_GAIN

TOP = {"Tank", "TankBinding", "Shirt", "SidePanel", "Sleeves", "SleeveEdge",
       "Collar", "CollarEdge", "Placket", "PoloButtons"}
BOTTOM = {"Shorts", "Skort", "Liner"}
SKIN = {"Skin", "TankSkin", "CrewSkin"}
FIT_REVISION = 5
WIDE_EYES = {"Woman", "IconPlayer", "Etta", "Tessa", "Faye",
             "Man", "Ilan", "Emil", "Anton", "Finn"}
DIMPLES = {"Woman", "IconPlayer", "Faye", "Man", "Ilan", "Finn"}


def smooth(start, end, value):
    t = np.clip((value - start) / (end - start), 0, 1)
    return t**3 * (t * (6 * t - 15) + 10)


def joint_positions(skeleton):
    bind = skeleton.GetBindTransformsAttr().Get()
    return {joint.rsplit("/", 1)[-1]: np.array(bind[i].ExtractTranslation())
            for i, joint in enumerate(skeleton.GetJointsAttr().Get())}


def landmarks(skeleton, woman):
    joints = joint_positions(skeleton)
    waist = joints["waist"]
    leg = np.array([joints[name] for name in ("footR", "shinR", "thighR")]) if woman else None
    # The visible narrowest part of the shirt is just above its waist joint.
    waist[1] += 0.055 if woman else 0.035
    # Center the depth expansion between the abdominal wall and the lumbar curve.
    waist[2] -= 0.040 if woman else 0.045
    return waist, leg


def hem_basis(angle):
    return np.stack((np.sin(angle), np.cos(angle), np.sin(2 * angle), np.cos(2 * angle)), axis=-1)


def hem_profile(pieces, center):
    """Fit the long waves in the sewn lower edge, ignoring individual folds."""
    points = np.concatenate([np.array(mesh.GetPointsAttr().Get()) for mesh in pieces])
    x, y, z = (points - center).T
    hem = float(points[:, 1].min())
    angle = np.arctan2(z, x)
    stations = np.linspace(-np.pi, np.pi, 32, endpoint=False)
    samples = []
    for station in stations:
        radial = np.abs(np.arctan2(np.sin(angle - station), np.cos(angle - station)))
        edge = y[(radial < .23) & (points[:, 1] < hem + .09)]
        samples.append(np.min(edge) if len(edge) else np.nan)
    samples = np.array(samples)
    available = np.isfinite(samples)
    target = np.median(samples[available])
    offsets, *_ = np.linalg.lstsq(hem_basis(stations[available]), samples[available] - target, rcond=None)
    return hem, offsets


def deform(points, center, woman, piece, hem, hem_wave, leg, waistband):
    x, y, z = (points - center).T
    waist = smooth(-0.202, -0.020, y) * (1 - smooth(0.024, 0.155, y))
    torso = (1 - smooth(0.18, 0.24, np.abs(x))) * smooth(-0.23, -0.16, z)
    waist *= torso
    fit = (0.20 if woman else 0.047) * waist
    result = points.copy()
    result[:, 0] += x * fit
    result[:, 2] += z * fit * 0.70

    # Use the same high-hip envelope on skin and every garment. Keep the
    # mid-waist and the leg openings at their fitted widths while flattening
    # the shelf between them in the front, side and back views.
    hips = (1 - smooth(0.23, 0.30, np.abs(x))) * smooth(-0.26, -0.19, z)
    hips *= smooth(-0.282, -0.194, y) * (1 - smooth(-0.133, -0.038, y))
    result[:, 0] -= x * hips * (0.082 if woman else 0.064)
    result[:, 2] -= z * hips * (0.125 if woman else 0.096)

    if woman:
        # Carry the rib cage into a level athletic midriff. The same curved
        # section shapes the skin and each kit through the low belly and back.
        lower_torso = torso * smooth(-0.235, -0.132, y) * (1 - smooth(-0.025, 0.084, y))
        flank = lower_torso * smooth(0.072, 0.164, np.abs(x))
        result[:, 0] -= x * 0.054 * flank
        result[:, 2] -= z * 0.12 * lower_torso
        ribs = torso * smooth(0.074, 0.161, y) * (1 - smooth(0.199, 0.290, y))
        result[:, 0] -= x * 0.045 * ribs * smooth(0.066, 0.177, np.abs(x))
        if piece in SKIN | {"Shorts", "Liner"}:
            # Bring the upper thigh and seat into the hip without shifting
            # knee joints or shrinking the shoe contact.
            _, knee, hip = leg
            axis_x = np.interp(points[:, 1], leg[:, 1], leg[:, 0])
            axis_z = np.interp(points[:, 1], leg[:, 1], leg[:, 2])
            upper = smooth(knee[1] - .015, knee[1] + .14, points[:, 1])
            upper *= 1 - smooth(hip[1] - .065, hip[1] + .075, points[:, 1])
            inward = np.sign(x) * axis_x * smooth(0.009, 0.068, np.abs(x))
            result[:, 0] -= (result[:, 0] - inward) * 0.071 * upper
            result[:, 2] -= (result[:, 2] - axis_z) * 0.089 * upper
        if piece == "Skort":
            upper_panel = smooth(-0.348, -0.250, y) * (1 - smooth(-0.126, -0.048, y))
            result[:, 0] -= x * 0.054 * upper_panel
            result[:, 2] -= z * 0.064 * upper_panel

    # Fabric follows the body near seams. Give the loose panels and hems slight
    # three-dimensional ease so they hang and break like woven sportswear.
    if woman and piece in TOP | SKIN:
        # Compression fabric supports the high chest as a single panel.
        # Lift the lower contour and reduce the roll toward the rib cage.
        front = 1 - smooth(-0.132, -0.071, z)
        chest = smooth(0.105, 0.197, y) * (1 - smooth(0.245, 0.340, y))
        support = front * chest * (1 - smooth(0.110, 0.161, np.abs(x)))
        result[:, 1] += 0.019 * support
        panel = front * np.exp(-((y-0.174)/0.054)**2) * (1-smooth(0.10,0.154,np.abs(x)))
        result[:, 2] += 0.011 * panel

    if piece in TOP:
        below_ribs = (1 - smooth(-0.037, 0.100, y)) * torso
        fabric = below_ribs * (0.0030 * np.sin(32 * y + 15 * x)
                              + 0.0014 * np.sin(56 * y - 12 * x + 0.7))
        # Keep the requested waist width exact where the uniform fit peaks.
        side_fold = below_ribs * (1 - waist) * (0.0018 + 0.0015 * np.cos(38 * y - 13 * x))
        result[:, 2] += (fabric + 0.002) * below_ribs * np.tanh(z / 0.032)
        result[:, 0] += side_fold * np.tanh(x / 0.075)
        # A low shirt tail lies over the waistband. Pull its outer corners
        # in a further few millimetres without tightening the belly.
        outer_tail = hips * smooth(0.07, 0.15, np.abs(x))
        result[:, 0] -= 0.037 * x * outer_tail
        result[:, 2] -= 0.026 * z * hips
        # Smooth the low edge around the whole garment, with a small rolled
        # seam at the edge and ease away from it to form actual fabric folds.
        sewn_edge = (1 - smooth(hem + 0.025, hem + 0.105, points[:, 1])) * torso
        edge = hem_basis(np.arctan2(z, x)) @ hem_wave
        result[:, 1] -= sewn_edge * np.clip(edge, -0.036, 0.036)
        roll = 0.0026 * np.exp(-((points[:, 1] - hem - 0.018 - edge) / 0.013)**2) * torso
        result[:, 0] += roll * np.tanh(x / 0.085)
        result[:, 2] += roll * np.tanh(z / 0.056)
        if piece == "Tank" and waistband is not None:
            # Tuck the bottom inside the shared waist opening. This removes
            # alternating wedges of tank and skort when the two bend.
            waist_y, waist_width, waist_depth, waist_z = waistband
            tuck = 1 - smooth(waist_y + .010, waist_y + .105, points[:, 1])
            cross = result[:, (0, 2)] - np.array([0.0, waist_z])
            scale = np.array([waist_width, waist_depth])
            radius = np.sum(np.abs(cross/scale)**2.55, axis=1)**(1/2.55)
            inset = (1 - 1/np.maximum(1, radius)) * tuck
            result[:, 0] -= cross[:, 0] * inset
            result[:, 2] -= cross[:, 1] * inset
    elif piece in BOTTOM:
        # Ease grows away from the waistband, so its fitted edge and the top
        # stay registered during motion. The lining has its own quiet outline.
        hem_weight = 1 - smooth(hem + 0.015, hem + 0.225, points[:, 1])
        angle = np.arctan2(z, x)
        ease = hem_weight * (0.0032 + 0.0020 * np.cos(5 * angle + 12 * y))
        result[:, 0] += ease * np.cos(angle)
        result[:, 2] += ease * np.sin(angle)
        result[:, 1] += hem_weight * 0.0035 * np.sin(3 * angle + 0.6)
        if piece == "Skort":
            # Flat upper panels roll naturally into free pleats below the hip.
            skirt_hip = hips * (1 - smooth(-0.175, -0.065, y))
            result[:, 0] -= 0.028 * x * skirt_hip
            result[:, 2] -= 0.038 * z * skirt_hip
            if woman:
                # Preserve the sewn waistband and taper the free pleats.
                flare = 1 - smooth(hem + .074, hem + .275, points[:, 1])
                result[:, 0] -= 0.095 * x * flare
                result[:, 2] -= 0.088 * z * flare
    return result


def fit_mesh(mesh, center, woman, top_hems, leg, waistband):
    piece = mesh.GetPrim().GetName()
    points = np.array(mesh.GetPointsAttr().Get(), dtype=np.float64)
    hem, wave = top_hems[piece in {"Tank", "TankBinding"}] if piece in TOP else (float(points[:, 1].min()), None)
    def fit(value):
        return deform(value, center, woman, piece, hem, wave, leg, waistband)
    reshape_mesh(mesh, points, fit)


def reshape_mesh(mesh, points, fit):
    fitted = fit(points)
    if np.array_equal(fitted, points):
        return

    mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(fitted.astype(np.float32)))
    extent = np.stack((fitted.min(axis=0), fitted.max(axis=0)))
    mesh.GetExtentAttr().Set(Vt.Vec3fArray.FromNumpy(extent.astype(np.float32)))

    normals = np.array(mesh.GetNormalsAttr().Get(), dtype=np.float64)
    if mesh.GetNormalsInterpolation() != UsdGeom.Tokens.vertex or normals.shape != points.shape:
        raise ValueError(f"{mesh.GetPath()} needs one normal per vertex.")
    # Apply the inverse-transpose of the local deformation to the authored
    # normals, preserving the smooth shading across UV and material splits.
    step = 0.00005
    derivatives = [(fit(points + step * axis) - fit(points - step * axis)) / (2 * step)
                   for axis in np.eye(3)]
    fitted_normals = sum(normals[:, i, None] * np.cross(derivatives[(i + 1) % 3], derivatives[(i + 2) % 3])
                         for i in range(3))
    fitted_normals /= np.linalg.norm(fitted_normals, axis=1, keepdims=True)
    mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(fitted_normals.astype(np.float32)))


def expression_fit(stage, skeleton, name):
    if name not in WIDE_EYES:
        return
    joints = joint_positions(skeleton)

    def shape(points, piece):
        result = points.copy()
        for side, sign in (("L", -1), ("R", 1)):
            eye = joints["eye"+side]
            offset = points - eye
            if piece == "Eyes":
                weight = (points[:, 0]*sign > 0).astype(float)
            else:
                radial = np.linalg.norm(offset[:, :2], axis=1)
                weight = (1 - smooth(.018, .038, radial)) * (1 - smooth(.013, .053, offset[:, 2]))
                weight *= smooth(.007, .015, points[:, 0]*sign)
            result += offset * weight[:, None] * [0.20, 0.20, 0.06]
            if name in DIMPLES and piece in SKIN:
                corner = joints["lipCorner"+side]
                x, y, z = (points-corner).T
                crease = ((x*sign-.013)/.009)**2 + ((y-.004-.22*x*sign)/.006)**2
                visible = 1-smooth(.02,.055,z)
                result[:, 2] += visible * (0.0029*np.exp(-crease)-0.00065*np.exp(-crease*.36))
                lip_lift = np.exp(-((x*sign-.002)/.011)**2-(y/.010)**2) * (1-smooth(.004,.028,z))
                result[:, 0] += sign*.0028*lip_lift
                result[:, 1] += .0044*lip_lift
        return result

    # Move the skin and lid anchors together so blinking still covers the
    # full eye. The iris and socket preserve their original centres.
    paths = list(skeleton.GetJointsAttr().Get())
    lookup = {path: i for i, path in enumerate(paths)}
    bind = np.array(skeleton.GetBindTransformsAttr().Get())
    rest = np.array(skeleton.GetRestTransformsAttr().Get())
    for i, path in enumerate(paths):
        if path.rsplit("/", 1)[-1].startswith(("lidTop", "lidBottom", "brow")):
            bind[i, 3, :3] = shape(bind[i:i+1, 3, :3], "Face")[0]
            rest[i] = bind[i] @ np.linalg.inv(bind[lookup[path.rsplit("/", 1)[0]]])
    skeleton.GetBindTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(bind))
    skeleton.GetRestTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(rest))
    if name in DIMPLES:
        mesh = UsdGeom.Mesh.Get(stage, "/Athlete/Teeth")
        points = np.asarray(mesh.GetPointsAttr().Get(), dtype=np.float64)
        skin = UsdSkel.BindingAPI(mesh)
        indices = np.asarray(skin.GetJointIndicesPrimvar().Get()).reshape(len(points), -1)
        weights = np.asarray(skin.GetJointWeightsPrimvar().Get()).reshape(indices.shape)
        jaw = next(i for i, path in enumerate(paths) if path.rsplit("/", 1)[-1] == "jaw")
        lower = (weights * (indices == jaw)).sum(axis=1)

        def smile_teeth(value):
            fitted = value.copy()
            fitted[:, 1] -= .0033 * lower
            fitted[:, 2] += .0038 * lower
            return fitted

        reshape_mesh(mesh, points, smile_teeth)
    for piece in SKIN | {"Eyes", "Lashes", "Brows", "HairRoots"}:
        mesh = UsdGeom.Mesh.Get(stage, "/Athlete/"+piece)
        if mesh:
            reshape_mesh(mesh, np.array(mesh.GetPointsAttr().Get(), dtype=np.float64),
                         lambda points: shape(points, piece))


def fit_asset(source, destination, name):
    original = Usd.Stage.Open(str(source))
    stage = Usd.Stage.Open(original.Flatten())
    rig = stage.GetDefaultPrim()
    revision = rig.GetCustomDataByKey("tourFitRevision")
    if revision is not None and revision != FIT_REVISION:
        raise ValueError(f"{source.name} must be rebuilt from the unrefined sculpt.")
    if revision is None:
        woman = name in WAIST_GAIN
        skeleton = UsdSkel.Skeleton.Get(stage, "/Athlete/Rig")
        center, leg = landmarks(skeleton, woman)
        meshes = {prim.GetName(): UsdGeom.Mesh(prim) for prim in stage.Traverse()
                  if prim.IsA(UsdGeom.Mesh) and prim.GetName() in TOP | BOTTOM | SKIN}
        # The panels and trim are parts of the same garment and share its hem.
        top_hems = {
            True: hem_profile([meshes["Tank"]], center),
            False: hem_profile([meshes["Shirt"], meshes["SidePanel"]], center),
        }
        waistband = None
        if woman:
            skirt = np.array(meshes["Skort"].GetPointsAttr().Get())
            top = skirt[:, 1].max()
            seam = skirt[skirt[:, 1] >= top-.016]
            front, back = seam[:, 2].min(), seam[:, 2].max()
            waistband = top, .90*np.abs(seam[:, 0]).max(), .86*(back-front)/2, (front+back)/2
        for mesh in meshes.values():
            fit_mesh(mesh, center, woman, top_hems, leg, waistband)
        expression_fit(stage, skeleton, name)
        rig.SetCustomDataByKey("tourFitRevision", FIT_REVISION)

    with TemporaryDirectory() as temporary:
        contents = Path(temporary) / "athlete.usdc"
        package = Path(temporary) / destination.name
        stage.GetRootLayer().Export(str(contents))
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(contents)), str(package)):
            raise RuntimeError(f"Unable to package {destination.name}")
        destination.write_bytes(package.read_bytes())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("avatars", nargs="*", metavar="AVATAR")
    args = parser.parse_args()
    if any(avatar not in PROFILES for avatar in args.avatars):
        parser.error("Unrecognized roster avatar.")
    if args.source.resolve() == args.destination.resolve():
        parser.error("Use separate directories for the sculpted source and refined models.")
    args.destination.mkdir(parents=True, exist_ok=True)
    for athlete in args.avatars or PROFILES:
        filename = f"Court{athlete}.usdz"
        fit_asset(args.source / filename, args.destination / filename, athlete)
        print(filename, flush=True)
