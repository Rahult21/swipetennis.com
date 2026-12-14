"""Fit build 266 from a build 265 Players directory into a separate output directory."""
import argparse
from pathlib import Path

import numpy as np
from PIL import Image
from pxr import Usd, UsdGeom, UsdSkel, Vt

from finish_womens_lobby import PLAYERS, points, write_model
from fit_womens_portraits import PORTRAITS, mouth_landmarks
from refine_tour_fit import joint_positions, reshape_mesh, smooth

CHEEKS = {'Woman', 'IconPlayer', 'Etta', 'Faye'}
CLOSED_SMILES = {'Woman', 'IconPlayer', 'Faye', 'Mara', 'Tessa', 'Zuri'}


def lip_color(source, dest):
    # On this rotated atlas U crosses the lips vertically and V runs corner to corner.
    # Replace the photographed highlights and outer pink ring with a single pigment.
    with Image.open(source) as image:
        w, h = image.size
        box = (int(.880*w), int(.486*h), int(.942*w), int(.548*h))
        patch = np.asarray(image.crop(box).convert('RGB'), dtype=float)
        y, x = np.mgrid[box[1]:box[3], box[0]:box[2]]
        u, v = (x+.5)/w, (y+.5)/h
        along = (v-.51684)/.0204
        seam = .90306+.0047*np.minimum(1, along**2)
        across = (u-seam)/np.where(u < seam, .0094, .0220)
        radius = np.sqrt(along**2+across**2)
        # Sample clean muzzle skin on each side of the mouth at the same latitude.
        def stripe(at):
            center = round(at*w)-box[0]
            return np.median(patch[:, center-2:center+3], axis=1)[:, None]
        blend = np.clip((u-.883)/(.930-.883),0,1)[:, :, None]
        skin = stripe(.883)*(1-blend)+stripe(.930)*blend
        core = (abs(along)<.34) & (u>.9175) & (u<.9215)
        inner = (abs(along)<.34) & (u>.910) & (u<.914)
        tone = .72*np.median(patch[core],axis=0) + .28*np.median(patch[inner],axis=0)
        color = (1-smooth(.74,1.12,radius))[:, :, None]
        # A little of the natural complexion carries through the entire lip.
        painted = skin + .92*color*(tone-skin)
        feather = (1-smooth(1.13,1.52,radius))[:, :, None]
        patch = np.uint8(np.clip(np.rint(patch+feather*(painted-patch)),0,255))
        image.paste(Image.fromarray(patch), (box[0],box[1]))
        image.save(dest, quality='keep', subsampling='keep')


def fit_model(player, source, dest):
    stage = Usd.Stage.Open(Usd.Stage.Open(str(source)).Flatten())
    root = stage.GetDefaultPrim()
    if root.GetCustomDataByKey('womensPortraitRevision') != 265:
        raise ValueError('Expected a build 265 model')
    mesh = UsdGeom.Mesh.Get(stage,'/Athlete/CrewSkin')
    center, left, right = mouth_landmarks(mesh)
    half_width = (right[0]-left[0])/2
    joints = joint_positions(UsdSkel.Skeleton.Get(stage,'/Athlete/Rig'))
    eye = joints['eyeR']
    # Measure the existing bow off the upper vermilion itself. Each half is
    # fitted separately so small differences between the two sides survive.
    uv = np.asarray(UsdGeom.PrimvarsAPI(mesh).GetPrimvar('st').Get())
    surface = points(mesh)
    contour = np.array([surface[np.argmin(np.linalg.norm(uv-[.8954,v],axis=1))]
                        for v in np.linspace(.465,.501,45)])
    xs, indices = np.unique(contour[:,0], return_index=True)
    heights = contour[indices,1]
    middle_height = np.interp(0,xs,heights)

    def fit(p):
        out = p.copy()
        x,y,z = p.T
        if player in CHEEKS:
            profile = PORTRAITS[player]
            peak_x = profile.cheek_width*.001
            peak_y = eye[1]-profile.cheek_drop*.001
            cheek = np.exp(-((abs(x)-peak_x)/.026)**2-((y-peak_y)/.028)**2)
            cheek *= 1-smooth(eye[2]+.003,eye[2]+.055,z)
            cheek *= smooth(.016,.032,abs(x))*(1-smooth(.068,.088,abs(x)))
            # Reduce projection from the inner cheek and temple plane by one eighth.
            # The broad falloff blends both directions into the surrounding face.
            out[:,0] -= .125*cheek*np.sign(x)*np.maximum(0,abs(x)-eye[0]*.73)
            out[:,2] += .125*cheek*np.maximum(0,eye[2]+.012-z)
        if player in CLOSED_SMILES:
            t = abs(x-center[0])/half_width
            side = np.where(x<center[0],left[2],right[2])
            depth = center[2]+np.minimum(1,t**2)*(side-center[2])
            h = y-center[1]
            front = (1-smooth(.004,.018,z-depth))*(1-smooth(.78,1.10,t))
            upper = smooth(-.003,.005,h)*(1-smooth(.011,.023,h))*front
            # Suppress the paired peaks, with a low central arc. Add fullness
            # toward the viewer rather than lifting the upper lip off its seam.
            arch = middle_height+.0021-.0020*np.minimum(1,t*t)
            correction = np.clip(arch-np.interp(x,xs,heights),-.005,.004)
            out[:,1] += .85*upper*correction
            out[:,2] -= .0026*upper
            margin = np.exp(-((h-.002)/.005)**2)*front
            out[:,1] -= .0011*margin
            # Carry both sides of the closed seam with the central pad. This
            # levels the deep central notch between the two upper-lip lobes.
            pad = np.exp(-(t/.34)**2)
            lobe = np.exp(-((t-.52)/.23)**2)
            level = (.00115*pad-.00065*lobe)*front*np.exp(-((h-.004)/.011)**2)
            out[:,1] += level
        return out

    for cut in ('CrewSkin','TankSkin'):
        mesh = UsdGeom.Mesh.Get(stage,'/Athlete/'+cut)
        reshape_mesh(mesh,points(mesh),fit)
        # The rolled margin points down at the upper lip and up at the lower
        # lip. Blend into a shallow muzzle arc so light crosses the pigment
        # boundary continuously. Keep the crease between the lips legible.
        p = points(mesh)
        st = np.asarray(UsdGeom.PrimvarsAPI(mesh).GetPrimvar('st').Get())
        sideways = (st[:,1]-.48316)/.0204
        seam_u = .90306+.0047*np.minimum(1,sideways**2)
        vertical = (st[:,0]-seam_u)/np.where(st[:,0]<seam_u,.0094,.0220)
        r = np.hypot(sideways,vertical)
        normal = np.array(mesh.GetNormalsAttr().Get(),dtype=float)
        surface = np.stack((15*p[:,0], -.08-.12*np.cos(vertical*np.pi), -np.ones(len(p))),axis=1)
        surface /= np.linalg.norm(surface,axis=1)[:,None]
        weight = (.68+.18*smooth(.62,.98,r))*(1-smooth(1.05,1.65,r))
        # Avoid moving the inward-facing mucosa normals through a right angle.
        weight *= smooth(-.1,.55,-normal[:,2])
        normal += weight[:,None]*(surface-normal)
        normal /= np.linalg.norm(normal,axis=1)[:,None]
        mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normal.astype('f')))
    root.SetCustomDataByKey('womensPortraitRevision',266)
    write_model(stage,dest)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source',type=Path)
    parser.add_argument('destination',type=Path)
    args = parser.parse_args()
    if args.source.resolve() == args.destination.resolve():
        parser.error('Use separate directories')
    args.destination.mkdir(parents=True,exist_ok=True)
    for player in PLAYERS:
        atlas = 'Court'+player+'Skin.jpg'
        lip_color(args.source/atlas,args.destination/atlas)
        model = 'Court'+player+'.usdz'
        fit_model(player,args.source/model,args.destination/model)
