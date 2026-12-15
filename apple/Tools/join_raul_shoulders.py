"""Sew CourtRaul's build 287 sleeves into the jersey. Requires numpy and usd-core."""
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from pxr import Sdf, Usd, UsdGeom, Vt


def read(mesh, name, columns=None):
    data = np.array(mesh.GetAttribute(name).Get())
    return data.reshape(-1, columns) if columns else data


def bridge(a, b, angles):
    """Zip a nonuniform armhole to a circular course of sleeve vertices."""
    result = []
    i = j = 0
    while i < len(a) or j < len(b):
        x, y = a[i % len(a)], b[j % len(b)]
        if j == len(b) or (i < len(a) and angles[i+1] <= (j+1)*2*np.pi/len(b)):
            i += 1
            result.append((x, y, a[i % len(a)]))
        else:
            j += 1
            result.append((x, y, b[j % len(b)]))
    return np.array(result)


def join(shirt, sleeve):
    points = read(shirt,'points').astype(float)
    faces = read(shirt,'faceVertexIndices',3)
    joints = read(shirt,'primvars:skel:jointIndices',4)
    weights = read(shirt,'primvars:skel:jointWeights',4)
    cuffs = read(sleeve,'points').reshape(2,29,36,3)
    if points.shape != (66*72,3) or not np.array_equal(faces[0],[0,1,72]):
        raise ValueError('Expected the original Raul shirt grid')
    remove = np.zeros(len(faces),bool)
    additions = []
    smooth = []
    for arm, sign, column, bone in [(0,-1,54,7),(1,1,18,15)]:
        # Cut through the curved yoke, with the upper edge near the neck
        # and the lower edge where the arm meets the side of the shirt.
        rows = points[column::72,1]
        r = np.min(faces//72,axis=1)
        c = np.min(faces%72,axis=1)
        y = (rows[r]+rows[r+1])*0.5
        cut = ((y-1.45)/.084)**2+((c+.5-column)/9.6)**2 < 1
        remove |= cut
        edges = np.vstack([faces[cut][:,[i,(i+1)%3]] for i in range(3)])
        edge, count = np.unique(np.sort(edges,axis=1),axis=0,return_counts=True)
        rim = np.unique(edge[count==1])
        angle = np.arctan2((rows[rim//72]-1.45)/.084,-sign*(rim%72-column)/9.6)
        order = np.argsort(angle%(2*np.pi))
        rim, angle = rim[order], (angle%(2*np.pi))[order]
        start = points[rim]
        # Run from the front over the shoulder and around to the armpit.
        # Keep the lower seven sleeve courses so the cuff still fits.
        circle = (sign*np.arange(36))%36
        bottom = cuffs[arm,6,circle]
        f = angle[:,None]*36/(2*np.pi)
        k = np.floor(f[:,0]).astype(int)
        end = bottom[k%36]+(f-k[:,None])*(bottom[(k+1)%36]-bottom[k%36])
        # A quarter turn at the cap rounds the trapezius into the
        # deltoid. Let the inner edge fold back under the arm.
        up = np.maximum(0,np.sin(angle))
        front = np.cos(angle)
        outer = np.clip((np.sin(angle)+.7)/1.7,0,1)
        a = start.copy()
        b = end.copy()
        a[:,0] += sign*(.058*outer+.025*up)
        a[:,1] -= .012*up
        b[:,1] += .096*outer+.026*up
        b[:,0] -= sign*.003
        a[:,2] -= .015*front
        b[:,2] += .028*front
        rings = []
        for t in np.arange(1,13)/13:
            v = 1-t
            ring = v**3*start+3*t*v*v*a+3*t*t*v*b+t**3*end
            rings.append(ring)
        new = np.vstack(rings+[cuffs[arm,i,circle] for i in range(6,-1,-1)])
        n = len(points)
        ids = np.arange(n,n+12*len(rim)).reshape(12,-1)
        hem = np.arange(n+12*len(rim),n+len(new)).reshape(7,36)
        panels = []
        for stack in [np.vstack([rim,ids]),hem]:
            for u,v in zip(stack,stack[1:]):
                panels += [np.array([u,v,np.roll(u,-1)]).T,np.array([np.roll(u,-1),v,np.roll(v,-1)]).T]
        panels.append(bridge(ids[-1],hem[0],np.r_[angle,angle[0]+2*np.pi]))
        patch = np.vstack(panels)
        additions.append(patch if sign > 0 else patch[:,::-1])
        smooth.extend([rim,ids.ravel(),hem[0]])
        points = np.vstack([points,new])
        # Skin every shared vertex once. The clavicle carries the middle
        # of the cap between the chest and the upper arm.
        t = np.repeat(np.arange(1,13)/13,len(rim))
        t = t*t*(3-2*t)
        t = np.r_[t,np.ones(7*36)]
        joints = np.vstack([joints,np.tile([3,bone-1,bone,0],(len(new),1))])
        weights = np.vstack([weights,np.column_stack([(1-t)**2,2*t*(1-t),t*t,t*0])])
    faces = np.vstack([faces[~remove]]+additions)
    used, inverse = np.unique(faces,return_inverse=True)
    # Relax the new courses across the old panel boundary. The existing
    # torso, collar and cuff remain fixed outside the join.
    movable = np.concatenate(smooth)
    edges = np.vstack([faces[:,[i,(i+1)%3]] for i in range(3)])
    pairs, counts = np.unique(np.sort(edges,axis=1),axis=0,return_counts=True)
    if counts.max()!=2 or np.sum(counts==1)!=2*72+2*36 or len(np.unique(edges,axis=0))!=len(edges):
        raise ValueError('Unexpected open or reversed seam')
    src,dst = edges.T
    degree = np.bincount(src,minlength=len(points))
    for _ in range(12):
        total = np.zeros_like(points)
        np.add.at(total,src,points[dst])
        points[movable] += .47*(total[movable]/degree[movable,None]-points[movable])
    xyz = points[used]
    triangles = inverse.reshape(-1,3)
    normals = np.zeros_like(xyz)
    a,b,c = xyz[triangles].transpose(1,0,2)
    area = np.cross(b-a,c-a)
    for index in triangles.T:
        np.add.at(normals,index,area)
    normals /= np.linalg.norm(normals,axis=1,keepdims=True)
    if not np.isfinite(normals).all() or not np.allclose(weights[used].sum(axis=1),1,atol=1e-5):
        raise ValueError('Invalid normals or skin weights')
    # Project one cloth atlas across the whole garment, including both caps.
    x,y,z = xyz.T
    # UV0 defines the knit tangent basis across both sleeves.
    uv = np.column_stack([.312+.29*x,.239+.212*(y-1.039)])
    cloth = np.column_stack([(.75+np.arctan2(x,z)/(2*np.pi))%1,(y-1.0385)/.504])
    st = cloth[triangles]
    u = st[:,:,0]
    u += (np.ptp(u,axis=1)[:,None]>.5)&(u<.5)
    for key,data,kind in [
        ('points',xyz,Vt.Vec3fArray),('normals',normals,Vt.Vec3fArray),
        ('extent',np.array([xyz.min(axis=0),xyz.max(axis=0)]),Vt.Vec3fArray),
        ('faceVertexCounts',np.full(len(triangles),3),Vt.IntArray),
        ('faceVertexIndices',triangles.ravel(),Vt.IntArray),
        ('primvars:skel:jointIndices',joints[used].ravel(),Vt.IntArray),
        ('primvars:skel:jointWeights',weights[used].ravel(),Vt.FloatArray),
        ('primvars:st',uv,Vt.Vec2fArray),('primvars:st1',st.reshape(-1,2),Vt.Vec2fArray)]:
        shirt.GetAttribute(key).Set(kind.FromNumpy(np.ascontiguousarray(data)))


def bake(source, target):
    if Path(source).resolve()==Path(target).resolve():
        raise ValueError('Use separate input and output paths')
    with TemporaryDirectory() as folder, ZipFile(source) as package:
        package.extractall(folder)
        stage = Usd.Stage.Open(str(Path(folder)/package.namelist()[0]))
        parts = {p.GetName().split('_')[0]:p for p in stage.Traverse() if p.IsA(UsdGeom.Mesh)}
        join(parts['Jersey'],parts['Sleeves'])
        for name in ['Sleeves','ShoulderPiping']:
            stage.RemovePrim(parts[name].GetPath())
        stage.GetRootLayer().Save()
        with Sdf.ZipFileWriter.CreateNew(str(target)) as writer:
            for name in package.namelist():
                writer.AddFile(str(Path(folder)/name),name)


if __name__ == '__main__':
    bake(*sys.argv[1:])
