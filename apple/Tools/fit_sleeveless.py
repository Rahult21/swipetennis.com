"""Fit the tour sleeveless cuts and arm anatomy on finished bind meshes.

python fit_sleeveless.py FITTED_PLAYERS OUTPUT_PLAYERS
Reuse the tank's common skin and fabric border so every pose stays sewn.
"""
import argparse
from collections import Counter, defaultdict
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np
from pxr import Sdf, Usd, UsdGeom, UsdSkel, UsdUtils

from refine_tour_fit import SKIN, TOP, joint_positions, reshape_mesh, smooth
from sculpt_tour_roster import LEFT, PROFILES, WAIST_GAIN

from tour_finishing import accessories, cut_flared_skort, fit_skort, fit_womens_hips, lower_womens_inseams

TANK = {"Tank", "TankBinding", "TankSkin"}


def neckline(points, woman, joints):
    x, y, z = points.T
    side = np.abs(x)
    neck = joints["neck"]
    height = y - neck[1]
    depth = z - neck[2]
    front = 1 - smooth(-0.032, 0.009, depth)
    # Work in the upper bodice only, with a separate envelope around
    # the armhole. Keep the neck and arm openings connected to the skin.
    collar = smooth(-0.137, -0.073, height) * (1 - smooth(0.008, 0.049, height))
    inner = collar * (1 - smooth(0.080, 0.111, side))
    outer = smooth(0.083, 0.144, side) * (1 - smooth(0.174, 0.218, side))
    shoulder = smooth(-0.182, -0.104, height) * (1 - smooth(0.010, 0.039, height))
    scoop = np.exp(-(x / 0.071)**4)
    result = points.copy()
    if woman:
        # A smooth U neck and narrower straps that curve into the front armhole.
        result[:, 0] += x * (0.112 * inner - 0.081 * shoulder * outer)
        result[:, 1] -= front * inner * (0.010 + 0.023 * scoop)
        result[:, 1] += 0.006 * shoulder * outer * front
    else:
        # The higher V neck and wider shoulders cover more of the deltoid.
        result[:, 0] += x * (-0.137 * inner + 0.115 * shoulder * outer)
        v = smooth(0.012, 0.054, side)
        result[:, 1] += front * inner * (0.008 + 0.008 * (1-v))
        result[:, 1] -= 0.007 * shoulder * outer
    return result


def arms(points, woman, joints, name):
    result = points.copy()
    for side, sign in (("L", -1), ("R", 1)):
        shoulder = joints["upperArm" + side]
        elbow = joints["forearm" + side]
        vector = elbow - shoulder
        axis = vector / np.linalg.norm(vector)
        t = ((points - shoulder) @ axis) / np.linalg.norm(vector)
        radial = points - shoulder - t[:, None] * vector
        radius = np.linalg.norm(radial, axis=1)
        side_blend = smooth(0.108, 0.182, sign * points[:, 0])
        mask = side_blend * (1 - smooth(0.085, 0.120, radius))
        outward = np.clip((radial[:, 0] * sign + 0.42 * radial[:, 1]) / np.maximum(radius, 0.001), 0, 1)
        anterior = np.clip(-radial[:, 2] / np.maximum(radius, 0.001), 0, 1)
        posterior = np.clip(radial[:, 2] / np.maximum(radius, 0.001), 0, 1)
        deltoid = np.exp(-((t - 0.11) / 0.26)**2) * smooth(-0.30, -0.10, t)
        upper_arm = smooth(0.05, 0.30, t) * (1 - smooth(0.66, 0.99, t))
        if woman:
            # A narrow arm still has volume at the shoulder cap and biceps.
            strength = deltoid * (0.11 * outward - 0.052)
            strength += upper_arm * (-0.095 + 0.105 * anterior + 0.081 * posterior)
        else:
            strength = deltoid * (0.073 + 0.175 * outward)
            strength += upper_arm * (0.054 + 0.195 * anterior + 0.123 * posterior)
        dominant = (side == "L") == (name in LEFT)
        result += radial * (mask * strength * (1.08 if dominant else 0.96))[:, None]
    return result


def tank_edge(stage, transform):
    """Find the shared skin/binding edge independently of the UV islands."""
    skin = UsdGeom.Mesh.Get(stage, "/Athlete/TankSkin")
    binding = UsdGeom.Mesh.Get(stage, "/Athlete/TankBinding")
    points = np.asarray(skin.GetPointsAttr().Get(), dtype=float)
    trim = np.asarray(binding.GetPointsAttr().Get(), dtype=float)
    keys, first, inverse = np.unique(np.round(points, 4), axis=0, return_inverse=True, return_index=True)
    faces = inverse[np.asarray(skin.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)]
    edges = Counter(tuple(sorted((a, b))) for triangle in faces
                    for a, b in zip(triangle, np.roll(triangle, -1)) if a != b)
    near = np.min(np.sum((keys[:, None] - trim[None, :])**2, axis=2), axis=1) < .0011**2
    neighbours = defaultdict(set)
    for (a, b), count in edges.items():
        if count == 1 and near[a] and near[b]:
            neighbours[a].add(b)
            neighbours[b].add(a)

    directions = np.zeros((len(keys), 3))
    used = []
    active = set(neighbours)
    while active:
        root = min(active)
        pending, region = [root], {root}
        active.remove(root)
        while pending:
            node = pending.pop()
            for neighbour in neighbours[node] & active:
                active.remove(neighbour)
                region.add(neighbour)
                pending.append(neighbour)
        if len(region) < 6 or any(len(neighbours[node]) > 2 for node in region):
            continue
        endpoints = [node for node in region if len(neighbours[node]) == 1]
        order = [min(endpoints or region)]
        while next_nodes := neighbours[order[-1]] - set(order):
            order.append(min(next_nodes))

        seam = transform(points[first[order]])
        length = np.concatenate(([0.0], np.cumsum(np.linalg.norm(np.diff(seam, axis=0), axis=1))))
        span = np.abs(length[:, None] - length[None, :])
        if not endpoints:
            perimeter = length[-1] + np.linalg.norm(seam[0]-seam[-1])
            span = np.minimum(span, perimeter-span)
        # Weight by arc length so clustered triangulation does not pull
        # a sewn contour into the adjacent arm or across the neck.
        samples = .5 * (np.diff(length, prepend=length[0]) + np.diff(length, append=length[-1]))
        if not endpoints:
            samples[[0, -1]] += .5*np.linalg.norm(seam[0]-seam[-1])
        weights = np.exp(-(span / .025)**2) * np.maximum(samples, .0002)
        filtered = (weights @ seam) / weights.sum(axis=1)[:, None]
        moved = filtered - seam
        if endpoints:
            moved *= smooth(0, .032, np.minimum(length, length[-1]-length))[:, None]
        directions[order] = np.clip(moved, -.023, .023)
        used.extend(order)

    if not used:
        raise ValueError("Expected a sewn tank edge.")
    return transform(points[first[used]]), directions[used]


# A shuffled, fixed roster assignment keeps a player's kit fit consistent in replays.
SUPPORT_LIFT = {
    "IconPlayer": .012, "Lina": .019, "Faye": .015, "Bea": .012, "Woman": .015,
    "Mara": .019, "Zuri": .015, "Tessa": .012, "Sylvie": .019, "Etta": .015,
}


def athletic_legs(points, joints, woman):
    """Shape the quads, rear hamstring columns and paired calf heads along the bind bones."""
    result = points.copy()
    for side, sign in (("L", -1), ("R", 1)):
        for thigh in (True, False):
            start = joints[("thigh" if thigh else "shin") + side]
            end = joints[("shin" if thigh else "foot") + side]
            axis = end - start
            t = ((points-start) @ axis) / (axis @ axis)
            radial = points - start - t[:, None]*axis
            radius = np.linalg.norm(radial, axis=1)
            angle = np.arctan2(sign*radial[:, 0], radial[:, 2])
            # Posterior is zero, lateral is pi/2. Distinct longitudinal bellies
            # taper into the knee and Achilles without grooves cut across the leg.
            def belly(direction, width, station, length):
                angular = (np.cos(angle-direction)-1) / width**2
                return np.exp(angular-((t-station)/length)**2)
            if thigh:
                relief = (.010*belly(2.35,.58,.51,.34) + .009*belly(-2.60,.48,.72,.20)
                          + .006*belly(3.12,.36,.43,.33) + .009*belly(.58,.43,.52,.32)
                          + .007*belly(-.52,.35,.60,.28) - .002*belly(.01,.27,.55,.27))
            else:
                relief = (.010*belly(-.45,.52,.34,.22) + .008*belly(.56,.52,.27,.20)
                          + .003*belly(.07,.29,.64,.22))
            # Two tapered cords angle around the back of the knee. Longer
            # oblique ridges within the calf follow the fibre direction as
            # the skinned surface rotates with the tibia during push-off.
            if thigh:
                relief += (.0042*belly(-.47-.24*t,.17,.73,.22)
                           + .0037*belly(.44+.30*t,.18,.72,.22))
            else:
                relief += (.0037*belly(-.70+.64*t,.16,.42,.24)
                           + .0032*belly(.72-.61*t,.18,.38,.23))
            weight = smooth(.02,.17,t)*(1-smooth(.83,.98,t))
            weight *= smooth(.006,.038,sign*points[:,0])*(1-smooth(.115,.15,radius))
            relief *= weight * (.83 if woman else 1.20)
            result += radial * (relief/np.maximum(radius,.001))[:,None]
    return result


def jersey(points, joints, name):
    x, y, z = (points-joints["chest"]).T
    result = points.copy()
    front = 1-smooth(-.092,-.023,z)
    if name in SUPPORT_LIFT:
        lift = SUPPORT_LIFT[name]
        # One supported fabric panel with a higher lower contour and gentle
        # fullness above it. Blend into both side seams and leave the collar fixed.
        panel = front*(1-smooth(.092,.167,np.abs(x)))
        result[:,1] += lift*panel*np.exp(-((y+.038)/.077)**2)
        result[:,2] += panel*(.006*np.exp(-((y+.080)/.040)**2)
                               - (lift*.38)*np.exp(-((y-.023)/.061)**2))
    else:
        # Taper the sleeve cap inward, fading to zero at the exposed arm.
        cap = smooth(.135,.213,np.abs(x))*(1-smooth(.255,.34,np.abs(x)))
        cap *= smooth(-.048,.044,y)*(1-smooth(.165,.229,y))
        result[:,0] -= np.sign(x)*.018*cap
        result[:,1] -= .005*cap
        # Follow the sloping humerus toward the cuff. A horizontal trim of
        # the shoulder alone leaves the outward-facing half of the sleeve flared.
        for suffix, sign in (("L", -1), ("R", 1)):
            socket = joints["upperArm"+suffix]
            axis = joints["forearm"+suffix]-socket
            station = ((points-socket) @ axis)/(axis @ axis)
            radial = points-socket-station[:,None]*axis
            envelope = smooth(-.25,.08,station)*(1-smooth(.61,.91,station))
            envelope *= smooth(.15,.20,sign*points[:,0])
            envelope *= 1-smooth(.108,.145,np.linalg.norm(radial,axis=1))
            result -= radial*(.185*envelope[:,None])
        chest = np.exp(-((y+.005)/.100)**2)*(1-smooth(.155,.205,np.abs(x)))
        result[:,2] -= .010*front*chest
        result[:,0] += x*.047*chest
    return result


def shape(stage, name):
    woman = name in WAIST_GAIN
    skeleton = UsdSkel.Skeleton.Get(stage, "/Athlete/Rig")
    joints = joint_positions(skeleton)

    def fitted_tank(points):
        return arms(neckline(points, woman, joints), woman, joints, name)

    edge, movement = tank_edge(stage, fitted_tank)

    def fair_tank(points):
        fitted = fitted_tank(points)
        gaps = np.sum((fitted[:, None] - edge[None, :])**2, axis=2)
        # An inverse-distance field keeps both cloth and skin on the same
        # path and fades into the underarm and bound edge without a crease.
        weights = np.maximum(0, 1-gaps/.033**2)**2 / (gaps+1e-7)
        return fitted + (weights @ movement) / np.maximum(1e-5, weights.sum(axis=1))[:, None] * (
            1-smooth(.003, .030, np.sqrt(gaps.min(axis=1))))[:, None]

    for piece in TOP | SKIN | {"Wristband"}:
        mesh = UsdGeom.Mesh.Get(stage, "/Athlete/" + piece)
        if mesh:
            points = np.asarray(mesh.GetPointsAttr().Get(), dtype=float)
            reshape_mesh(mesh, points, fair_tank if piece in TANK else lambda points: arms(points, woman, joints, name))

    for piece in SKIN | TOP | {"Shorts", "Liner", "Skort", "Sock"}:
        mesh = UsdGeom.Mesh.Get(stage, "/Athlete/" + piece)
        if not mesh:
            continue
        def sculpt(points):
            if piece in SKIN | {"Shorts", "Liner", "Skort", "Sock"}:
                points = athletic_legs(points, joints, woman)
            if piece in SKIN | TOP and (woman or piece not in TANK):
                points = jersey(points, joints, name)
            return points
        reshape_mesh(mesh, np.asarray(mesh.GetPointsAttr().Get(), dtype=float), sculpt)

    if woman:
        fit_skort(stage, skeleton)
        fit_womens_hips(stage, skeleton)
        cut_flared_skort(stage, skeleton)
        lower_womens_inseams(stage)
    ids = {path.split('/')[-1]:i for i,path in enumerate(skeleton.GetJointsAttr().Get())}
    accessories(stage, name, joints, ids, name in LEFT)


def fit(source, destination, name):
    original = Usd.Stage.Open(str(source))
    stage = Usd.Stage.Open(original.Flatten())
    athlete = stage.GetDefaultPrim()
    if athlete.GetCustomDataByKey("sleevelessRevision") is not None:
        raise ValueError(f"{source.name} already has fitted sleeveless openings.")
    shape(stage, name)
    athlete.SetCustomDataByKey("sleevelessRevision", 2)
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
    parser.add_argument("output", type=Path)
    parser.add_argument("avatars", nargs="*", metavar="AVATAR")
    args = parser.parse_args()
    if args.source.resolve() == args.output.resolve() or any(name not in PROFILES for name in args.avatars):
        parser.error("Use separate player directories and valid avatar names.")
    args.output.mkdir(parents=True, exist_ok=True)
    for name in args.avatars or PROFILES:
        filename = f"Court{name}.usdz"
        fit(args.source / filename, args.output / filename, name)
        print(filename, flush=True)
