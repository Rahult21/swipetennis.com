"""Sculpt Sara's two head-bound pinnae and bake their skin into a free atlas tile."""

import argparse
import ast
import re
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from PIL import Image


# Ear plane coordinates run from anterior to posterior and inferior to superior.
HELIX = [(-.28,.02),(-.54,.10),(-.72,.33),(-.68,.58),(-.46,.78),(-.12,.87),
         (.23,.84),(.55,.68),(.76,.39),(.84,.04),(.75,-.31),(.56,-.56),(.29,-.72)]
ANTIHELIX = [(-.02,-.46),(.21,-.35),(.37,-.10),(.40,.12),(.29,.29),(.09,.43),(-.09,.61)]
CRUS = [(.26,.24),(.38,.34),(.46,.46),(.50,.57)]


def ramp(x, low, high):
    t = np.clip((x-low)/(high-low), 0, 1)
    return t*t*(3-2*t)


def fold(a, b, controls, width):
    """A cartilage roll along a cubic centreline, rounded at both ends."""
    points = np.array([controls[0], *controls, controls[-1]])
    distance = np.full_like(a, np.inf)
    for i in range(1, len(points)-2):
        p, q, r, s = points[i-1:i+3]
        for t in np.linspace(0, 1, 12):
            x, y = .5*((2*q)+(-p+r)*t+(2*p-5*q+4*r-s)*t*t+(-p+3*q-3*r+s)*t**3)
            distance = np.minimum(distance, (15.2*(a-x))**2 + (25.5*(b-y))**2)
    return np.exp(-distance/width**2)


def bump(a, b, x, y, w, h):
    return np.exp(-((a-x)/w)**2-((b-y)/h)**2)


def surface(theta, angle, sign):
    q = np.cos(theta)
    a, b = np.sin(theta)*np.cos(angle), np.sin(theta)*np.sin(angle)
    y = 1.646 + .0255*b
    # Follow Sara's measured temple/jaw width. The posterior rim projects
    # farther out, turning the cupped surface slightly toward the face.
    head = np.interp(y, [1.619,1.628,1.640,1.650,1.662,1.674],
                     [.0683,.0707,.0742,.0757,.0762,.0765])
    x = head+.0038+(.0051+.00065*b)*a + np.where(q>0, .0038*q, .011*q)
    z = -.0468 + .0152*a*(1+.20*b) + .0037*b
    relief = .0037*fold(a,b,HELIX,2.35) + .00255*fold(a,b,ANTIHELIX,2.0)
    relief += .00155*fold(a,b,CRUS,1.65)
    relief -= .00365*bump(a,b,-.17,-.09,.44,.33)  # conchal bowl
    relief -= .00175*bump(a,b,-.32,-.09,.16,.12)  # meatus
    relief += .0039*bump(a,b,-.60,-.12,.19,.165)  # tragus
    relief += .00175*bump(a,b,-.07,-.40,.18,.14)  # antitragus
    relief += .00170*bump(a,b,-.04,-.72,.48,.23)  # soft lobule
    x += ramp(q,0,.30)*relief
    return np.stack([sign*x, y, z], axis=-1), a, b


def ear_mesh(sign):
    columns = 88
    angles = np.arange(columns)*2*np.pi/columns
    positions, normals, uv, triangles = [], [], [], []
    for front, bands in [(True, 28), (False, 16)]:
        # Duplicate the equator for the atlas seam; both sides evaluate
        # the same position and outward normal there.
        start = len(positions)
        for row in range(bands+1):
            theta = np.pi*.5*((row/bands) if front else (1+row/bands))
            pt, a, b = surface(theta, angles, sign)
            interior = np.clip(theta, .0001, np.pi-.0001)
            dt = surface(interior+.00001,angles,sign)[0]-surface(interior-.00001,angles,sign)[0]
            da = surface(interior,angles+.00001,sign)[0]-surface(interior,angles-.00001,sign)[0]
            normal = -sign*np.cross(dt,da)
            normal /= np.linalg.norm(normal,axis=1)[:,None]
            positions.extend(pt)
            normals.extend(normal)
            if front:
                uv.extend(zip(.307+.048*b, .523+.016*a))
            else:
                uv.extend(zip(.280+.008*a, .345+.022*b))
            if row:
                for col in range(columns):
                    j = start+(row-1)*columns+col
                    k = start+(row-1)*columns+(col+1)%columns
                    if not (front and row == 1):
                        triangles.append((j,k,j+columns))
                    if not (not front and row == bands):
                        triangles.append((k,k+columns,j+columns))
    tri = np.asarray(triangles)
    if sign < 0:
        tri = tri[:,::-1]
    return np.asarray(positions), np.asarray(normals), np.asarray(uv), tri


def ear_texture(path):
    image = Image.open(path).convert('RGB')
    pixels = np.asarray(image).copy()
    height, width = pixels.shape[:2]
    # This strip between the torso and face UV islands includes a mip gutter.
    top, bottom = int((1-.543)*height), int((1-.503)*height)
    left, right = int(.253*width), int(.361*width)
    iy, ix = np.mgrid[top:bottom,left:right]
    b = ((ix+.5)/width-.307)/.048
    a = (1-(iy+.5)/height-.523)/.016
    sample_x = ((.280+.008*a)*width).astype(int)
    sample_y = ((1-.345-.022*b)*height).astype(int)
    skin = pixels[sample_y,sample_x].astype(float)
    bowl = bump(a,b,-.16,-.10,.48,.37)
    canal = bump(a,b,-.32,-.09,.18,.14)
    warm = bump(a,b,.06,.25,.94,1.1)
    skin *= 1-(.065*bowl+.22*canal)[...,None]
    skin *= 1+warm[...,None]*[.018,-.018,-.025]
    pixels[top:bottom,left:right] = np.uint8(np.clip(np.rint(skin),0,255))
    Image.fromarray(pixels).save(path)


def replace_ears(mesh):
    def array(key):
        return np.array(ast.literal_eval(re.search(r' '+key+r' = (\[.*?\])',mesh).group(1)))

    points = array('points')
    uv = array('primvars:st')
    # Sara's imported ears are separate islands sharing the body skin.
    in_ear = (np.abs(points[:,0]) > .060) & (points[:,1] > 1.618) & (points[:,1] < 1.675)
    ear_tile = ((uv[:,1] > .30) & (uv[:,1] < .38)) | ((uv[:,1] > .503) & (uv[:,1] < .543))
    in_ear &= ear_tile & (points[:,2] < -.023)
    faces = array('faceVertexIndices').reshape(-1,3)
    remove = in_ear[faces].all(axis=1)
    if not remove.any() or np.any(in_ear[faces].any(axis=1) != remove):
        raise ValueError("Sara's ear islands could not be isolated")
    ids = array('primvars:skel:jointIndices').reshape(-1,4)
    weights = array('primvars:skel:jointWeights').reshape(-1,4)
    sample = np.flatnonzero(in_ear)[0]
    head = ids[sample,weights[sample].argmax()]
    if not np.all((weights[in_ear]*(ids[in_ear] == head)).sum(axis=1) > .999):
        raise ValueError("Unexpected binding on Sara's ear islands")
    keep = ~in_ear
    remap = np.cumsum(keep)-1
    triangles = [remap[faces[~remove]]]
    pos, norm, tex = [points[keep]], [array('normals')[keep]], [uv[keep]]
    binds, amounts = [ids[keep]], [weights[keep]]
    count = len(pos[0])
    for sign in (-1, 1):
        p, n, st, tri = ear_mesh(sign)
        triangles.append(tri+count)
        count += len(p)
        pos.append(p)
        norm.append(n)
        tex.append(st)
        binds.append(np.tile([head,0,0,0],(len(p),1)))
        amounts.append(np.tile([1.,0,0,0],(len(p),1)))
    triangles = np.concatenate(triangles)
    updates = {'points':np.concatenate(pos),'normals':np.concatenate(norm),'primvars:st':np.concatenate(tex),
               'primvars:skel:jointIndices':np.concatenate(binds).ravel(),
               'primvars:skel:jointWeights':np.concatenate(amounts).ravel(),
               'faceVertexIndices':triangles.ravel(),'faceVertexCounts':np.full(len(triangles),3)}
    for key, values in updates.items():
        values = values.tolist()
        if isinstance(values[0],list):
            values = list(map(tuple,values))
        mesh = re.sub(r' '+key+r' = \[.*?\]', lambda _: ' '+key+' = '+str(values), mesh, count=1)
    return mesh


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source',type=Path)
    parser.add_argument('output',type=Path)
    args = parser.parse_args()
    output = args.output.resolve()
    if output == args.source.resolve():
        parser.error('Use separate source and output paths.')
    with TemporaryDirectory() as tmp:
        directory = Path(tmp)
        with ZipFile(args.source) as package:
            atlas = next(p for p in package.namelist() if p.endswith('SaraAtlas.png'))
            layer = next(p for p in package.namelist() if p.endswith('.usdc'))
            package.extract(atlas,directory)
        subprocess.run(['usdcat',str(args.source.resolve()),'-o','model.usda'],cwd=directory,check=True)
        source = (directory/'model.usda').read_text()
        match = re.search(r'    def Mesh "SaraSkin".*?\n    \}',source,re.S)
        (directory/'model.usda').write_text(source[:match.start()]+replace_ears(match.group())+source[match.end():])
        ear_texture(directory/atlas)
        subprocess.run(['usdcat','model.usda','-o',layer],cwd=directory,check=True)
        subprocess.run(['usdzip',str(output),layer,atlas],cwd=directory,check=True)


if __name__ == '__main__':
    main()
