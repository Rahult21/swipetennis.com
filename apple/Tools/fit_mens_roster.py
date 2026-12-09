"""Bake build 212's eleven standard men's rigs with individual court kit fits.

Usage: python3 fit_mens_roster.py SOURCE_PLAYERS OUTPUT_PLAYERS
Use separate directories and the unmodified d17f479 source. Requires usd-core
and NumPy. All distances are in metres, in each original skeleton's bind pose.
"""
import hashlib
import os
import sys
from datetime import datetime
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from pxr import Sdf, Usd, UsdGeom, UsdSkel, Vt

from fit_raul_physique import bell, ease, profile


SOURCES = {
    'Man': '527279a4dc59f07ba10937dd4c49b43679bb2ee181bc8f0fd04263f3af5bda55',
    'Ilan': '864d90ed233581446decc7f052920d17f9cb9101a367552c5d4384db72f9fe0c',
    'Nico': '723ad093710587fb09bfb4d1b7ba1a0db4c925bc1bd334687ccac4f099010027',
    'Emil': '75bd8ed7d59040547ff9f9dd3aecaba21f71e6bd2ab85dd0948d5d0b14a573a2',
    'Anton': '03b504e9a0f6cd27bced123cebe7914b2b28c105ac788754f8eeca0ddb8caa3d',
    'Luca': '25b06bf0362faba832c5846a84386a240ef9620d98835a6d3b371eeb59ccaedd',
    'Finn': '6cdccb1ace33e6002243d0e5c62bc4ec4850e516ebcf92334d469f21de71f673',
    'Remy': '491c04cee77009788b5c7b39fdec691b31376c397f85eb1082414ee997100d81',
    'Tomas': 'dabd5901a7c3dccb5d88fdb34029823f2c3d97d86c87615600ffe5033ebd3eb2',
    'Ellis': '4420635cd6f28e76241c9453c366b72af87bba45f259ee9c979e25d752e17086',
    'MidnightBlue': 'e18cdcdd4e20455036ef4be891bb703744193ee84a2a5390446dcc29f200a293',
}


def section(mesh, height, leg=False):
    """Intersect triangles rather than assuming a particular mesh row layout."""
    points = np.array(mesh.GetPointsAttr().Get(), dtype=float)
    faces = np.array(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)
    triangles = points[faces]
    a = triangles.reshape(-1, 3)
    b = np.roll(triangles, 1, axis=1).reshape(-1, 3)
    mask = (a[:, 1] < height) != (b[:, 1] < height)
    a, b = a[mask], b[mask]
    hits = a + (b-a)*((height-a[:, 1])/(b[:, 1]-a[:, 1]))[:, None]
    if leg:
        hits = hits[hits[:, 0] > 0]
    return np.ptp(hits[:, [0, 2]], axis=0)


def fit_for(stage):
    skeleton, = [UsdSkel.Skeleton(p) for p in stage.Traverse() if p.IsA(UsdSkel.Skeleton)]
    joints = {str(path).split('/')[-1]: transform[3, :3]
              for path, transform in zip(skeleton.GetJointsAttr().Get(),
                                         np.array(skeleton.GetBindTransformsAttr().Get()))}
    meshes = {p.GetName(): UsdGeom.Mesh(p) for p in stage.Traverse() if p.IsA(UsdGeom.Mesh)}
    shoulder = joints['upperArmR'][0]
    knee = joints['shinR'][1]
    # Preserve the difference between narrow and broad shoulders. Reduce
    # the span of the correction at the belt, where the hips vary less.
    frame = (shoulder-.199)/.020

    box_cut = section(meshes['Tank'], 1.37)[0] > .4

    def jersey(part):
        # Standard tops face -Z and the sleeveless panel has a different
        # cut. Fit each to its own section. Leave room for CourtAvatarFit's
        # waist taper and keep a small amount of the original fabric ease.
        tank = part == 'Tank'
        rows = []
        for y, width, depth in [
                (1.035,.374,.236), (1.065,.369,.234), (1.100,.364,.234),
                (1.130,.361,.232), (1.155,.360,.234), (1.180,.360,.239),
                (1.205,.363,.244), (1.235,.369,.250), (1.270,.382,.258),
                (1.300,.395,.265), (1.335,.409,.275), (1.370,.420,.283),
                (1.410,.427,.271), (1.440,.425,.247)]:
            w, d = section(meshes[part], y)
            rise = ease(1.20, 1.41, y)
            # Keep the open armhole and neck on each authored tank.
            width += frame*(.009+.008*rise)
            if tank:
                width -= .004+.037*rise
                depth -= .019
            # The box-cut tanks already carry a wide, nearly vertical
            # armhole. Preserve that line and its narrow binding triangles.
            if tank and box_cut:
                rise = ease(1.22, 1.29, y)
                width = width*(1-rise) + w*rise
                depth = depth*(1-rise) + d*rise
            # Recover each original waist beneath the broad shoulder fit.
            # Keep the hem overlap at the belt and blend into the armholes.
            waist = ease(1.035, 1.18, y)*ease(1.37, 1.18, y)
            width += (w-width)*waist
            rows.append((y, 1+.96*(width/w-1), 1+.78*(depth/d-1)))
        return rows

    shirt = jersey('Shirt')
    tank = jersey('Tank')
    # Build 212 Raúl's calf, knee and quadriceps are very close to Nico's.
    # Correct volume about the local bone, with zero shift at shoe and hip.
    lower = section(meshes['Skin'], knee*.72, True)
    upper = section(meshes['Skin'], knee+.125, True)
    calf = .68*(np.array([.139,.146])/lower-1)
    quad = .76*(np.array([.160,.190])/upper-1)
    leg_axis = np.array([joints[k] for k in ('footR', 'shinR', 'thighR')])

    def fit(points, part):
        result = points.copy()
        x, y, z = result.T
        side = abs(x)
        if part in {'Skin', 'VarsityCrew', 'VarsityKnee'}:
            c = bell(knee*.72, .159, y)*ease(.235, .305, y)
            q = bell(knee+.125, .162, y)
            for coord, axis, index in [(x, 0, 0), (z, 2, 1)]:
                centre = np.interp(y, leg_axis[:, 1], leg_axis[:, axis])
                if axis == 0:
                    centre *= np.sign(x)
                coord += (coord-centre)*(calf[index]*c+quad[index]*q)
        elif part in {'Shorts', 'Liner'}:
            # Carry the extra thigh room into the leg openings. Hold the
            # waistband under the shirt through a turn, including polo kits.
            cuff = bell(joints['thighR'][1]-.19, .145, y)
            x += (x-.116*np.sign(x))*quad[0]*.60*cuff*ease(.025,.110,side)
            z += (z+.024)*quad[1]*.50*cuff
        elif part in {'Shirt', 'SidePanel', 'Tank', 'TankBinding', 'Placket',
                      'PoloButtons', 'Sleeves', 'SleeveEdge', 'TankSkin', 'CrewSkin'}:
            sleeveless = part in {'Tank', 'TankBinding', 'TankSkin'}
            width, depth = profile(y, tank if sleeveless else shirt)
            # Use the same continuous displacement for the cloth, panel
            # edges and underlying arm at each seam. Fade at the outer
            # deltoid so the sleeve stays rounded and the grip stays fixed.
            if part in {'Sleeves', 'SleeveEdge', 'TankSkin', 'CrewSkin'}:
                blend = ease(1.26,1.345,y)
            else:
                blend = 1
            weight = blend*ease(1.51,1.415,y)*ease(.315,.198,side)
            x += x*(width-1)*weight
            z += (z+.025)*(depth-1)*weight
            # Compress only the projecting front panel. Bring the centre
            # and side panels onto a flatter plane without moving the back.
            chest = ease(1.20,1.34,y)*ease(1.47,1.37,y)*ease(.205,.125,side)
            z += .31*np.maximum(0, -.092-z)*chest
            if sleeveless and box_cut:
                # Pull the open seam back from the upper arm, including its
                # matching strip of exposed skin. Keep the waistband covered
                # as the pelvis rotates under the looser tank.
                low = joints['thighR'][1] - .94
                armhole = ease(1.245+.42*low,1.332-.21*low,y)*ease(1.47,1.395,y)*ease(.105,.235,side)
                x -= np.sign(x)*.010*armhole*ease(-.060,.050,z)
                z -= .038*armhole*ease(-.080,.055,z)
                hem = ease(joints['thighR'][1]+.175,joints['thighR'][1]+.075,y)
                x *= 1+.054*hem
                z += (z+.024)*.060*hem
        return result

    return fit


def arm_seam_pairs(skin, upper_arm):
    """Pair the original cut by UV and bone influences, including UV splits."""
    def keys(mesh):
        points = np.array(mesh.GetPointsAttr().Get())
        attrs = [np.array(mesh.GetPrim().GetAttribute('primvars:'+name).Get()).reshape(len(points), -1)
                 for name in ('st', 'skel:jointIndices', 'skel:jointWeights')]
        return list(map(tuple, np.column_stack(attrs)))

    body = np.array(skin.GetPointsAttr().Get())
    lookup = {key:i for i,key in enumerate(keys(skin))
              if abs(body[i,0]) > .31 and 1.16 < body[i,1] < 1.36}
    pairs = [(i,lookup[key]) for i,key in enumerate(keys(upper_arm)) if key in lookup]
    assert len(pairs) >= 66, (upper_arm.GetPath(), len(pairs))
    return np.array(pairs).T


def close_arm_seam(stage, part):
    """Keep the selected upper arm joined to Skin through every elbow rotation."""
    skin, upper_arm = [UsdGeom.Mesh.Get(stage, '/Athlete/'+name) for name in ('Skin',part)]
    upper, lower = arm_seam_pairs(skin, upper_arm)
    body = np.array(skin.GetPointsAttr().Get())
    points = np.array(upper_arm.GetPointsAttr().Get())
    if np.array_equal(points[upper], body[lower]):
        return

    # Diffuse the seam displacement through adjacent rings, keeping the
    # tank opening, neck and shoulder fixed. Weld UV splits for this solve.
    verts, inverse = np.unique(points,axis=0,return_inverse=True)
    faces = np.array(upper_arm.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
    triangles = inverse[faces]
    edges = np.concatenate([triangles[:,cols] for cols in ([0,1],[1,2],[2,0])])
    edges, counts = np.unique(np.sort(edges,axis=1),axis=0,return_counts=True)
    free = (abs(verts[:,0]) > .25) & (verts[:,1] < 1.41)
    free[edges[counts == 1]] = False
    free[inverse[upper]] = False
    delta = np.zeros_like(verts)
    delta[inverse[upper]] = body[lower]-points[upper]
    i,j = np.concatenate([edges,edges[:,::-1]]).T
    i,j = i[free[i]],j[free[i]]
    degree = np.bincount(i,minlength=len(verts))
    for _ in range(80):
        total = np.zeros_like(delta)
        np.add.at(total,i,delta[j])
        delta[free] = total[free]/degree[free,None]
    fitted = points+delta[inverse]
    fitted[upper] = body[lower]

    def area_normals(p):
        a,b,c = p[faces].transpose(1,0,2)
        return np.cross(b-a,c-a)

    before, after = area_normals(points), area_normals(fitted)
    assert np.all((before*after).sum(axis=1) >= 0), (upper_arm.GetPath(), 'Folded arm triangle')
    normals = np.array(upper_arm.GetNormalsAttr().Get())
    # Rotate the original smooth normals with the local surface.
    def smooth(values):
        sums = np.zeros_like(verts)
        for col in triangles.T:
            np.add.at(sums,col,values)
        return (sums/np.maximum(np.linalg.norm(sums,axis=1,keepdims=True),1e-12))[inverse]

    a,b = smooth(before),smooth(after)
    axis = np.cross(a,b)
    turn = np.cross(axis,normals)
    normals += turn + np.cross(axis,turn)/(1+(a*b).sum(axis=1,keepdims=True))
    normals[upper] = np.array(skin.GetNormalsAttr().Get())[lower]
    data = Vt.Vec3fArray.FromNumpy(fitted)
    upper_arm.GetPointsAttr().Set(data)
    upper_arm.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normals))
    upper_arm.GetExtentAttr().Set(UsdGeom.PointBased.ComputeExtent(data))


def bake(source, target):
    if source.resolve() == target.resolve():
        raise ValueError("Choose a separate output directory")
    target.mkdir(parents=True, exist_ok=True)
    for name, digest in SOURCES.items():
        path = source/f'Court{name}.usdz'
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise ValueError(f'Expected the original build 212 {path.name}')
        with TemporaryDirectory() as folder, ZipFile(path) as package:
            package.extractall(folder)
            layer = Path(folder)/package.namelist()[0]
            stage = Usd.Stage.Open(str(layer))
            fit = fit_for(stage)
            for prim in stage.Traverse():
                if not prim.IsA(UsdGeom.Mesh):
                    continue
                part = prim.GetName()
                mesh = UsdGeom.Mesh(prim)
                original = np.array(mesh.GetPointsAttr().Get(), dtype=float)
                points = fit(original, part)
                if np.array_equal(points, original):
                    continue
                normals = np.array(mesh.GetNormalsAttr().Get(), dtype=float)
                dx, dy, dz = [(fit(original+d,part)-fit(original-d,part))/.0002
                              for d in np.eye(3)*.0001]
                if np.min(np.sum(np.cross(dx,dy)*dz,axis=1)) <= 0:
                    raise ValueError(f'Inverted deformation in {name} {part}')
                adjusted = (normals[:,0:1]*np.cross(dy,dz) + normals[:,1:2]*np.cross(dz,dx)
                            + normals[:,2:3]*np.cross(dx,dy))
                moved = (points != original).any(axis=1)
                normals[moved] = adjusted[moved]/np.linalg.norm(adjusted[moved],axis=1)[:,None]
                vertices = Vt.Vec3fArray.FromNumpy(points)
                mesh.GetPointsAttr().Set(vertices)
                mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normals))
                mesh.GetExtentAttr().Set(UsdGeom.PointBased.ComputeExtent(vertices))
            for part in ('TankSkin','CrewSkin'):
                close_arm_seam(stage, part)
            # Export a fresh crate so the package carries no superseded arrays.
            fresh = Path(folder)/'fitted.usdc'
            stage.GetRootLayer().Export(str(fresh))
            with Sdf.ZipFileWriter.CreateNew(str(target/path.name)) as writer:
                for item in package.infolist():
                    file = fresh if item.filename == layer.name else Path(folder)/item.filename
                    # The writer uses local file time in the archive header.
                    stamp = datetime(*item.date_time).timestamp()
                    os.utime(file, (stamp, stamp))
                    writer.AddFile(str(file), item.filename)


if __name__ == '__main__':
    bake(*map(Path, sys.argv[1:]))
