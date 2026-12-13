"""Sew Sara's sleeve caps into the jersey and skin the join across the shoulder."""

import argparse
import ast
import re
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np


def ramp(x, start, end):
    t = np.clip((x-start)/(end-start), 0, 1)
    return t*t*(3-2*t)


def unit(vector):
    return vector/np.maximum(np.linalg.norm(vector, axis=-1, keepdims=True), 1e-12)


def attribute(text, name):
    return np.array(ast.literal_eval(re.search(' '+name+r' = (\[.*?\])', text).group(1)))


def sew(a, b, angle_a, angle_b):
    """Triangulate between circular courses with unequal stitch counts."""
    i = j = 0
    faces = []
    while i < len(a) or j < len(b):
        ai, bj = a[i%len(a)], b[j%len(b)]
        next_a = angle_a[(i+1)%len(a)] + (2*np.pi if i+1 >= len(a) else 0)
        next_b = angle_b[(j+1)%len(b)] + (2*np.pi if j+1 >= len(b) else 0)
        if j == len(b) or (i < len(a) and next_a <= next_b):
            i += 1
            faces.append((ai,bj,a[i%len(a)]))
        else:
            j += 1
            faces.append((ai,bj,b[j%len(b)]))
    return np.array(faces)


def blend_cloth_uv(start, end, fraction):
    # Travel the short way around the side seam of the cylindrical projection.
    delta = end-start
    delta[:,0] -= np.round(delta[:,0])
    return start + fraction*delta


def fit(mesh, joints):
    points = attribute(mesh,'points')
    normals = attribute(mesh,'normals')
    uv = attribute(mesh,'primvars:st')
    indices = attribute(mesh,'faceVertexIndices').reshape(-1,3)
    cloth_corners = attribute(mesh,'primvars:st1').reshape(-1,3,2)
    if len(cloth_corners) != len(indices):
        raise ValueError('Cloth coordinates must cover every triangle corner')
    cloth_uv = np.zeros((len(points),2))
    cloth_uv[indices.ravel()] = cloth_corners.reshape(-1,2)
    cloth_uv[:,0] %= 1.0
    new_cloth_uv = []
    bindings = attribute(mesh,'primvars:skel:jointIndices').reshape(-1,4)
    weights = attribute(mesh,'primvars:skel:jointWeights').reshape(-1,4)
    # The original yoke is a 51 by 60 grid of continuous horizontal
    # courses. Each short sleeve has 13 rings of 32 vertices, cuff first.
    chest = points[:3060].reshape(51,60,3).copy()
    if not np.array_equal(indices[0],[0,1,60]):
        raise ValueError('Unexpected Sara jersey layout')
    removed = np.zeros(len(indices),dtype=bool)
    new_faces = []
    new_p, new_uv, new_j, new_w = [], [], [], []
    recalc = []

    for side, suffix, col, offset in [(1,'R',45,8468),(-1,'L',15,11018)]:
        sleeve = points[offset:offset+416].reshape(13,32,3)
        if abs(side*sleeve[0,0,0]-.242) > .004 or abs(sleeve[-1,0,1]-1.465) > .004:
            raise ValueError('Unexpected sleeve cap')
        center_y, height, breadth = 1.425, .066, 7.2
        rows = chest[:,col,1]
        def chest_sample(horizontal, vertical):
            c = col + side*breadth*horizontal
            r = np.interp(center_y+height*vertical,rows,np.arange(len(rows)))
            i, k = int(r), int(c)
            dr, dc = r-i, c-k
            return ((1-dr)*(1-dc)*chest[i,k]+dr*(1-dc)*chest[i+1,k]
                   +(1-dr)*dc*chest[i,k+1]+dr*dc*chest[i+1,k+1])

        # Open one oval armhole in the yoke. Trace the boundary on the
        # actual mesh so the sleeves share vertex indices with the chest.
        torso = indices.max(axis=1)<3060
        row = np.min(indices//60,axis=1)
        column = np.min(indices%60,axis=1)
        ring_height = (rows[np.minimum(50,row)]+rows[np.minimum(50,row+1)])/2
        cut = torso & (((column+.5-col)/breadth)**2+((ring_height-center_y)/height)**2<1)
        removed |= cut
        edges = np.vstack([indices[cut][:,[0,1]],indices[cut][:,[1,2]],indices[cut][:,[2,0]]])
        edges, counts = np.unique(np.sort(edges,axis=1),axis=0,return_counts=True)
        seam = np.unique(edges[counts==1])
        h = side*(seam%60-col)/breadth
        v = (rows[seam//60]-center_y)/height
        angles = np.mod(np.arctan2(-v,h),2*np.pi)
        order = np.argsort(angles)
        seam, angles = seam[order], angles[order]
        h, v = np.cos(angles), -np.sin(angles)
        start = np.array([chest_sample(a,b) for a,b in zip(h,v)])
        tangent = unit(np.array([chest_sample(.95*a,.95*b) for a,b in zip(h,v)])-start)
        # Ease toward the oval within each boundary cell. Moving all
        # the way to the ideal curve can invert a neighboring yoke face.
        start = points[seam]+.55*(start-points[seam])
        points[seam] = start
        # The cuff and adjacent ring retain their original UVs and fit.
        # Discard the section that overlapped the solid torso.
        proximal = (indices >= offset+32) & (indices < offset+416)
        removed |= proximal.all(axis=1)
        sleeve_ring = offset+32+(side*np.arange(32))%32
        along = angles*32/(2*np.pi)
        lo = along.astype(int)%32
        hi = (lo+1)%32
        frac = (along-np.floor(along))[:,None]
        end = points[sleeve_ring[lo]]*(1-frac)+points[sleeve_ring[hi]]*frac
        next_ring = points[sleeve_ring[lo]-32]*(1-frac)+points[sleeve_ring[hi]-32]*frac
        length = np.linalg.norm(end-start,axis=1)[:,None]
        m0 = tangent*length*1.07
        m1 = unit(next_ring-end)*length
        # The clavicle shares the upper yoke. It yields to the middle
        # deltoid and then the humerus over the cap, preserving its volume.
        clav = joints.index('clav'+suffix)
        arm = joints.index('upperArm'+suffix)
        deltoid = joints.index('deltoid'+suffix)
        rib = joints.index('chest')
        yoke = np.flatnonzero((side*points[:3060,0]>.060)&(points[:3060,1]>1.275))
        follow = .65*ramp(side*points[yoke,0],.068,.135)*ramp(points[yoke,1],1.357,1.47)
        # The lower armhole folds inward with an arm hanging at the side.
        # Feather that attachment down the lateral ribs to keep the short
        # underarm section from folding back through the chest.
        lower = .73*ramp(side*points[yoke,0],.080,.163)*ramp(points[yoke,1],1.275,1.359)
        lower *= 1-ramp(points[yoke,1],1.371,1.440)
        bindings[yoke,:] = [rib,clav,deltoid,arm]
        weights[yoke,:] = np.column_stack([(1-follow)*(1-lower),follow*(1-lower),.13*lower,.87*lower])
        start_weights = weights[seam]
        arm_at_cuff = (weights[sleeve_ring]*(bindings[sleeve_ring]==arm)).sum(axis=1)
        end_arm = arm_at_cuff[lo]*(1-frac[:,0])+arm_at_cuff[hi]*frac[:,0]
        cuff_uv = blend_cloth_uv(cloth_uv[sleeve_ring[lo]],cloth_uv[sleeve_ring[hi]],frac)
        previous = seam
        for t in np.arange(1,8)/8:
            t2,t3 = t*t,t*t*t
            p = (2*t3-3*t2+1)*start+(t3-2*t2+t)*m0+(-2*t3+3*t2)*end+(t3-t2)*m1
            base = len(points)+len(new_p)
            ring = base+np.arange(len(seam))
            new_p.extend(p)
            new_cloth_uv.extend(blend_cloth_uv(cloth_uv[seam],cuff_uv,t))
            new_uv.extend(uv[seam]*(1-t)+((1-frac)*uv[sleeve_ring[lo]]+frac*uv[sleeve_ring[hi]])*t)
            new_j.extend(np.tile([rib,clav,deltoid,arm],(len(ring),1)))
            end_weights = np.column_stack([end_arm*0,1-end_arm,end_arm*0,end_arm])
            w = (1-t)**2*start_weights + t*t*end_weights
            w[:,2] += 2*t*(1-t)
            new_w.extend(w)
            faces = sew(previous,ring,angles,angles)
            new_faces.append(faces if side>0 else faces[:,::-1])
            previous = ring
        faces = sew(previous,sleeve_ring,angles,np.arange(32)*2*np.pi/32)
        new_faces.append(faces if side>0 else faces[:,::-1])
        recalc.extend(seam)
        recalc.extend(sleeve_ring)

    original_count = len(points)
    points = np.vstack([points,new_p])
    faces = np.vstack([indices[~removed],*new_faces])
    # Each seam has exactly one normal shared by the yoke and sleeve.
    area = np.cross(points[faces[:,1]]-points[faces[:,0]],points[faces[:,2]]-points[faces[:,0]])
    smooth = np.zeros_like(points)
    for i in range(3):
        np.add.at(smooth,faces[:,i],area)
    update = np.r_[recalc,np.arange(original_count,len(points))]
    normals = np.vstack([normals,np.zeros_like(new_p)])
    normals[update] = unit(smooth[update])
    # Drop only the vertices formerly inside the two overlapping shells.
    used = np.zeros(len(points),dtype=bool)
    used[np.unique(faces)] = True
    # Some of the asset's other islands have authored unused vertices.
    # Keep their layout intact.
    old_unused = np.ones(original_count,dtype=bool)
    old_unused[np.unique(indices)] = False
    used[:original_count] |= old_unused
    remap = np.cumsum(used)-1
    # Preserve the original per-corner embroidery and pattern coordinates
    # on every retained face. Unwrap the new panels at the same side seam.
    panel_uv = np.vstack([cloth_uv,new_cloth_uv])[np.vstack(new_faces)]
    u = panel_uv[:,:,0]
    u %= 1.0
    u += (np.ptp(u,axis=1)[:,None] > .5) & (u < .5)
    all_cloth = np.concatenate([cloth_corners[~removed],panel_uv])
    values = {'primvars:st1':all_cloth.reshape(-1,2),'points':points[used], 'normals':normals[used], 'primvars:st':np.vstack([uv,new_uv])[used],
              'primvars:skel:jointIndices':np.vstack([bindings,new_j])[used].ravel(),
              'primvars:skel:jointWeights':np.vstack([weights,new_w])[used].ravel(),
              'faceVertexIndices':remap[faces].ravel(),'faceVertexCounts':np.full(len(faces),3)}
    if not np.allclose(values['primvars:skel:jointWeights'].reshape(-1,4).sum(axis=1),1,atol=1e-5):
        raise ValueError('Invalid skin weights')
    for key, data in values.items():
        rows = data.tolist()
        if isinstance(rows[0],list):
            rows = list(map(tuple,rows))
        mesh = re.sub(' '+key+r' = \[.*?\]', lambda _: ' '+key+' = '+str(rows),mesh,count=1)
    return mesh


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source',type=Path)
    parser.add_argument('output',type=Path)
    args = parser.parse_args()
    if args.source.resolve()==args.output.resolve():
        parser.error('Supply separate source and output files')
    with TemporaryDirectory() as tmp:
        folder = Path(tmp)
        with ZipFile(args.source) as package:
            atlas = next(p for p in package.namelist() if p.endswith('SaraAtlas.png'))
            layer = next(p for p in package.namelist() if p.endswith('.usdc'))
            package.extract(atlas,folder)
        subprocess.run(['usdcat',str(args.source.resolve()),'-o','model.usda'],cwd=folder,check=True)
        scene = (folder/'model.usda').read_text()
        joints = [k.split('/')[-1] for k in attribute(scene,'joints')]
        mesh = re.search(r'    def Mesh "SaraFabric".*?\n    \}',scene,re.S)
        (folder/'model.usda').write_text(scene[:mesh.start()]+fit(mesh.group(),joints)+scene[mesh.end():])
        subprocess.run(['usdcat','model.usda','-o',layer],cwd=folder,check=True)
        subprocess.run(['usdzip',str(args.output.resolve()),layer,atlas],cwd=folder,check=True)


if __name__=='__main__':
    main()
