"""Refit the build 210 CourtRaul upper body, preserving the original rig.

Run with a clean build 210 source and a separate output path. Requires
numpy and usd-core. Measures are in bind-space metres, forward along +Z.
"""
import hashlib
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from pxr import Sdf, Usd, UsdGeom, Vt


def ease(a, b, x):
    t = np.clip((x-a)/(b-a), 0, 1)
    return t*t*(3-2*t)


def bell(centre, radius, x):
    return ease(radius, 0, np.abs(x-centre))


def profile(y, rows):
    """Cubic interpolation of the width and depth multipliers along the torso."""
    t, width, depth = np.array(rows).T
    i = np.clip(np.searchsorted(t, y)-1, 0, len(t)-2)
    h = t[i+1]-t[i]
    u = np.clip((y-t[i])/h, 0, 1)

    def sample(v):
        slope = np.gradient(v, t)
        return (v[i]*(1-u)**2*(1+2*u) + v[i+1]*u*u*(3-2*u)
                + h*u*(1-u)*((1-u)*slope[i]-u*slope[i+1]))

    return sample(width), sample(depth)


def fit(points, name):
    result = points.copy()
    x, y, z = result.T
    if name in {'Jersey', 'FlankPiping', 'ShoulderPiping'}:
        # The waist is centred left of the root. CourtAvatarFit applies
        # two lateral tapers, so a 17.65% bake gives 20% at rest.
        width, front = profile(y, [
            (1.045,1,1), (1.070,1.026,1), (1.090,1.070,1),
            (1.110,1.136,1), (1.135,1.156,1), (1.157,1.1765,1),
            (1.180,1.155,1), (1.200,1.105,.983), (1.220,1.067,.940),
            (1.250,1.024,.897), (1.290,1,.844), (1.330,1,.814),
            (1.365,1,.813), (1.400,1,.820), (1.445,1,.893),
            (1.490,1,1), (1.520,1,1)])
        x += (x+.016)*(width-1)
        # Keep the back fixed and blend through the front side seam.
        z += z*(front-1)*ease(0,.085,z)
    elif name in {'Arms', 'Sleeves', 'Cuffs'}:
        # The two arms rest at different angles. Carry the biceps
        # reduction through the cuff and ease it out above the elbow.
        side = np.sign(x)
        axis = np.where(x < 0,.257,.244) - .19*(y-1.300)
        blend = ease(1.251,1.323,y)*(1-ease(1.385,1.490,y))
        x -= .20*(x-side*axis)*blend
        z -= .20*(z-.004)*blend
        if name == 'Sleeves':
            # Draw the high outer corner inward along a continuous arc.
            # Keep the underarm, cuff and collar anchors in place.
            outer = ease(.187,.303,np.abs(x))
            x -= side*.016*outer*bell(1.451,.063,y)
            y += .008*ease(.160,.246,np.abs(x))*bell(1.493,.067,y)
    return result


def bake(source, target):
    digest = hashlib.sha256(Path(source).read_bytes()).hexdigest()
    if digest != '153315feb9ae371a2c780aeff9dd7f1efa15fbc9ffc5319f910b445c0a273483':
        raise ValueError('Expected the unmodified build 210 CourtRaul.usdz')
    if Path(source).resolve() == Path(target).resolve():
        raise ValueError('Choose a separate output path')
    with TemporaryDirectory() as folder, ZipFile(source) as package:
        package.extractall(folder)
        layer = Path(folder)/package.namelist()[0]
        stage = Usd.Stage.Open(str(layer))
        changed = []
        for prim in stage.Traverse():
            if not prim.IsA(UsdGeom.Mesh):
                continue
            name = prim.GetName().split('_')[0]
            mesh = UsdGeom.Mesh(prim)
            original = np.array(mesh.GetPointsAttr().Get(), dtype=float)
            points = fit(original, name)
            if np.array_equal(points, original):
                continue
            # Apply the inverse transpose of the local deformation so the
            # original smooth shading survives at UV and garment seams.
            n = np.array(mesh.GetNormalsAttr().Get(), dtype=float)
            dx, dy, dz = [(fit(original+d,name)-fit(original-d,name))/.0002
                          for d in np.eye(3)*.0001]
            if np.min(np.sum(np.cross(dx,dy)*dz,axis=1)) <= 0:
                raise ValueError('Inverted deformation in '+name)
            normals = (n[:,0:1]*np.cross(dy,dz) + n[:,1:2]*np.cross(dz,dx)
                       + n[:,2:3]*np.cross(dx,dy))
            normals /= np.linalg.norm(normals,axis=1)[:,None]
            vertices = Vt.Vec3fArray.FromNumpy(points)
            mesh.GetPointsAttr().Set(vertices)
            mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normals))
            mesh.GetExtentAttr().Set(UsdGeom.PointBased.ComputeExtent(vertices))
            changed.append(name)
        if set(changed) != {'Jersey', 'FlankPiping', 'ShoulderPiping', 'Arms', 'Sleeves', 'Cuffs'}:
            raise RuntimeError('Unexpected set of fitted parts: '+str(changed))
        stage.GetRootLayer().Save()
        with Sdf.ZipFileWriter.CreateNew(str(target)) as writer:
            for name in package.namelist():
                writer.AddFile(str(Path(folder)/name), name)


if __name__ == '__main__':
    bake(*sys.argv[1:])
