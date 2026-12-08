"""Fit the build 208 CourtRaul body to CourtNico's athletic proportions.

Run with a clean build 208 source and a separate output path. Requires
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
    """Cubic interpolation of the width and depth multipliers along the limb."""
    t, width, depth = np.array(rows).T
    i = np.clip(np.searchsorted(t, y)-1, 0, len(t)-2)
    h = t[i+1]-t[i]
    u = np.clip((y-t[i])/h, 0, 1)

    def sample(v):
        slope = np.gradient(v, t)
        return (v[i]*(1-u)**2*(1+2*u) + v[i+1]*u*u*(3-2*u)
                + h*u*(1-u)*((1-u)*slope[i]-u*slope[i+1]))

    return sample(width), sample(depth)


def legs(points, name):
    x, y, z = points.T
    # Nico's widest calf and lower quad are 141 × 147 and 170 × 201 mm.
    # Register by shin/thigh length to the shorter leg. Keep the patella
    # narrow, with a fuller medial quad above it and the sole fixed.
    width, depth = profile(y, [
        (.130,1,1), (.200,1.07,1.09), (.265,1.105,1.08),
        (.365,1.11,1.045), (.440,1.09,1.04), (.520,1.045,1.01),
        (.570,1.055,1.03), (.665,1.155,1.17), (.710,1.14,1.105),
        (.780,1.03,1.01), (.850,1,1)])
    side = np.sign(x)
    # The original stance is asymmetric. Keep both legs on their own
    # pivots, including the small outward bow below each knee.
    axis = np.where(x < 0,
                    np.interp(y,[.090,.520,.690,.780],[-.1945,-.139,-.125,-.109]),
                    np.interp(y,[.090,.520,.690,.780],[.2044,.152,.106,.082]))
    front = np.interp(y,[.090,.260,.380,.490,.520,.640,.790],
                        [.010,-.008,-.019,-.005,.018,.005,0])
    dx = x-axis
    dz = z-front
    # The calf bulges higher on the outer edge. Carry the same surface
    # through the long socks, trim and exposed shin.
    medial = ease(.025,-.045,side*dx)
    calf = bell(.394-.034*medial,.108,y)
    quad = bell(.669-.056*medial,.076,y)
    x += dx*(width-1) + side*(.004*calf + .005*quad)
    z += dz*(depth-1) + .005*calf + (.006+.005*medial)*quad
    if name == 'Legs':
        # Clear the ankle flexion inside the sock. Its cuff is weighted
        # closer to the shin than the heel is during a deep plant.
        inset = .78*(1-ease(.153,.217,y))
        x -= dx*inset
        z -= dz*inset
    else:
        room = .05*bell(.172,.086,y)
        x += dx*room
        z += dz*room


def shorts(points):
    x, y, z = points.T
    # Make room over the quads without opening the inseam. Nico's shorts
    # flare below the hip and sit flatter against the front of the belt.
    width, depth = profile(y, [
        (.705,1.175,1.16), (.760,1.165,1.10), (.820,1.12,1.015),
        (.885,1.064,.918), (.945,1.015,.878), (.985,1.024,.933),
        (1.026,1.07,1.06), (1.060,1.028,1.035), (1.088,1,1)])
    x += (x+.012)*(width-1)
    z *= depth


def trunk(points):
    x, y, z = points.T
    # Fit the shirt and both piping runs together. The chest peaks below
    # the armholes. Preserve the original seam at the crew neck.
    width, depth = profile(y, [
        (1.038,1.035,.982), (1.072,1.015,.976), (1.105,1.016,1.005),
        (1.135,1.027,1.113), (1.162,1.087,1.156), (1.198,1.137,1.221),
        (1.235,1.16,1.235), (1.270,1.142,1.269), (1.330,1.156,1.348),
        (1.370,1.11,1.346), (1.415,1.046,1.149), (1.460,1.025,.970),
        (1.520,1,1)])
    # Carry more width from the waistband into the lower ribs. Account
    # for the second, fitted taper applied to the jersey in CourtAvatarFit.
    x *= width
    # Keep the side seam near the sleeve and distribute extra depth
    # over the pectorals and back, with a slight hollow at the sternum.
    ribs = ease(.224,.121,np.abs(x))
    chest = bell(1.360,.130,y)
    pectoral = bell(.089,.083,np.abs(x))*ease(.015,.095,z)
    z += ribs*(z*(depth-1) + chest*(.009+.005*pectoral))


def arms(points):
    x, y, z = points.T
    # Project each sleeve and arm onto its own elbow-to-shoulder axis.
    # Nico has a 135 mm cuff and a 98 mm forearm. Retain the taper to
    # Raul's existing wristband, articulated hands and native grip.
    side = np.sign(x)
    wrist = np.where(x < 0,.3168,.2845)
    lower = ease(1.265,1.035,y)
    axis = .2545 + np.maximum(0,1.250-y)/.220*(wrist-.2545) - np.maximum(0,y-1.250)*.0635/.210
    width, depth = profile(y,[
        (1.105,1,1), (1.160,1.10,1.035), (1.208,1.055,1.015),
        (1.250,1.045,1.075), (1.291,1.18,1.125), (1.345,1.20,1.10),
        (1.395,1.185,1.035), (1.465,1.12,1.015), (1.525,1,1)])
    outer = ease(.128,.222,np.abs(x))
    delta = (np.abs(x)-axis)*(width-1)
    x += side*(delta + .013*outer*bell(1.429,.146,y))
    z += (z-.036*lower)*(depth-1)
    # Round the sleeve along the deltoid. Leave the underarm against
    # the jersey and fade into the original upper arm below the cuff.
    cap = ease(.166,.283,np.abs(x))*bell(1.370,.145,y)
    x += side*.036*cap
    z *= 1+.08*cap


def fit(points, name):
    result = points.copy()
    if name in {'Legs','Socks','SockStripe','VarsityCrew','VarsityKnee'}:
        legs(result, name)
    elif name in {'Shorts','ShortsTrim'}:
        shorts(result)
    elif name in {'Arms','Sleeves','Cuffs'}:
        arms(result)
    elif name in {'Jersey','Hem','FlankPiping','ShoulderPiping'}:
        trunk(result)
    return result


def bake(source, target):
    digest = hashlib.sha256(Path(source).read_bytes()).hexdigest()
    if digest != '1ad08ae1b88ff74a3ac715ac08dee7ab434bf40eacfbcb0bb09cba2313aa59de':
        raise ValueError('Expected the unmodified build 208 CourtRaul.usdz')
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
        if len(changed) != 14:
            raise RuntimeError('Unexpected set of fitted parts: '+str(changed))
        stage.GetRootLayer().Save()
        with Sdf.ZipFileWriter.CreateNew(str(target)) as writer:
            for name in package.namelist():
                writer.AddFile(str(Path(folder)/name), name)


if __name__ == '__main__':
    bake(*sys.argv[1:])
