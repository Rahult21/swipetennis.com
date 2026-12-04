"""Sports silhouettes for the shared and Sara rigs. Requires usd-core and numpy.

Use the build 144 Players directory after refreshing the four tied hairstyles
with tour_hair.py. Raul has a separate mesh and is baked with finish_raul.py.
Keep the original rigs, textures and garment choices.
"""
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile
import argparse

import numpy as np
from pxr import Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt

from refine_tour_fit import joint_positions, reshape_mesh, smooth

WOMEN = {'Woman','Mara','IconPlayer','Etta','Zuri','Lina','Bea','Sylvie','Tessa','Faye','Sara'}
CLOTH = {'Shirt','Tank','TankBinding','SidePanel','Sleeves','SleeveEdge','Skort',
         'Shorts','Liner','SaraFabric','SaraPiping'}
BODY = {'Skin','TankSkin','CrewSkin','SaraSkin'}


def tailor(values, joints, name, part):
    women = name in WOMEN
    out = values.copy()
    x, y, z = values.T
    lateral = abs(x)
    ankle, knee = joints['footR'], joints['shinR']
    # Keep the patella and sock opening unchanged. Use the actual tilted
    # shin axis so a narrow stance cannot produce a second bend in the calf.
    height = (y-ankle[1])/(knee[1]-ankle[1])
    taper = smooth(.33,.67,height)*(1-smooth(.70,.98,height))
    center_x = ankle[0]+height*(knee[0]-ankle[0])
    center_z = ankle[2]+height*(knee[2]-ankle[2])
    out[:,0] -= (x-np.sign(x)*center_x)*taper*(.205 if women else .155)
    out[:,2] -= (z-center_z)*taper*(.115 if women else .085)

    # A continuous midriff across the tucked tank and waistband. The released
    # lower courses retain ease over the lead thigh on a lunge.
    waist = joints['waist'][1]
    shape = smooth(waist-.161,waist-.026,y)*(1-smooth(waist+.025,waist+.200,y))
    shape *= 1-smooth(.155,.216,lateral)
    out[:,0] += x*shape*(.135 if women else .052)
    out[:,2] += (z+.04)*shape*(.068 if women else .033)
    # Join the fitted tank to the upper courses without a square ledge.
    # The lower course must still cover the liner in a wide split step.
    if women and part in ('Tank','TankBinding','Skort'):
        band = smooth(waist-.172,waist-.060,y)*(1-smooth(waist-.046,waist+.053,y))
        out[:,0] *= 1+(-.089 if part == 'Skort' else .062)*band
        out[:,2] += (z+.033)*(.035 if part != 'Skort' else -.022)*band
    if women and part in ('Skort','SaraFabric','SaraPiping'):
        release = smooth(waist-.155,waist-.38,y)
        outer = smooth(.117,.232,lateral)
        out[:,0] -= x*.061*release*outer*smooth(.63,.70,y)
    if part in ('Tank','Shirt','SidePanel','SaraFabric','SaraPiping'):
        # Narrow compression folds gather at the side seams, dying out
        # before the smooth neckline and the middle of the panel.
        fold = .0021*np.sin((y-waist)*127 + 14*x + 8*z)*shape
        out[:,2] += fold*np.tanh((z+.04)/.044)
        out[:,0] += fold*np.tanh(x/.062)

    # Ease the deltoid into the elbow without moving the racket landmarks.
    shoulder = joints['upperArmR']
    axis = joints['forearmR']-shoulder
    relative = np.column_stack((lateral,y,z))-shoulder
    u = (relative*axis).sum(1)/np.dot(axis,axis)
    perpendicular = relative - np.maximum(0,u)[:,None]*axis
    upper = smooth(.132,.21,lateral)*(1-smooth(.60,1.03,u))*smooth(-.42,.02,u)
    upper *= 1-smooth(.091,.151,np.linalg.norm(perpendicular,axis=1))
    upper *= .145 if women else .069
    out -= upper[:,None]*perpendicular*np.column_stack((np.sign(x),np.ones((len(x),2))))

    if name == 'Sara' and part in {'SaraFabric','SaraPiping','SaraSkin'}:
        # Sara's separate wrist cuffs shared the same radius as the skin.
        # Fit a little terry-cloth loft around the actual forearm axis.
        for side in 'LR':
            delta = values-joints['hand'+side]
            axis = joints['forearm'+side]-joints['hand'+side]
            axis /= np.linalg.norm(axis)
            along = (delta*axis).sum(axis=1)
            offset = delta-along[:,None]*axis
            radius = np.linalg.norm(offset,axis=1)
            cuff = smooth(.020,.038,along)*(1-smooth(.090,.106,along))
            cuff *= 1-smooth(.040,.060,radius)
            loft = -.0016 if part == 'SaraSkin' else .0045
            out += offset*(cuff*loft/np.maximum(.008,radius))[:,None]

    # A shallow flare into the lower jaw. Keep the face UVs and facial
    # expression landmarks fixed above the chin.
    neck = smooth(1.49,1.555,y)*(1-smooth(1.565,1.606,y))
    neck *= (1-smooth(.051,.079,lateral))*(1-smooth(.055,.089,abs(z+.014)))
    out[:,0] += x*neck*.056
    return out


def bind_cuffs(prim, points, rig, joints):
    # At the same distance from the wrist both layers must pronate together.
    binding = UsdSkel.BindingAPI(prim)
    keys = [str(j).split('/')[-1] for j in rig.GetJointsAttr().Get()]
    indices = np.array(binding.GetJointIndicesPrimvar().Get()).reshape(-1,4)
    weights = np.array(binding.GetJointWeightsPrimvar().Get()).reshape(-1,4)
    for side in 'LR':
        delta = points-joints['hand'+side]
        axis = joints['forearm'+side]-joints['hand'+side]
        axis /= np.linalg.norm(axis)
        along = (delta*axis).sum(axis=1)
        radius = np.linalg.norm(delta-along[:,None]*axis,axis=1)
        inside = (along>.020)&(along<.115)&(radius<.051)
        twist = .48*(1-smooth(.027,.115,along[inside]))
        hand = .18*(1-smooth(.020,.043,along[inside]))
        indices[inside] = [keys.index(k+side) for k in ('forearm','twist','hand')]+[0]
        weights[inside] = np.column_stack((1-twist-hand,twist,hand,np.zeros_like(hand)))
    binding.GetJointIndicesPrimvar().Set(Vt.IntArray.FromNumpy(indices.flatten()))
    binding.GetJointWeightsPrimvar().Set(Vt.FloatArray.FromNumpy(weights.flatten()))


def topknot(mesh, rig):
    """Wind a ribbed coil above the crown using Sara's embedded strand atlas."""
    sides = 80
    course = np.linspace(0,1,25)[:,None]
    turn = np.linspace(0,2*np.pi,sides+1)[None,:]
    angle = turn+course*1.15
    radius = np.interp(course,[0,.14,.27,.50,.68,.84,1],[.018,.032,.034,.055,.056,.041,.0002])
    radius = radius*(1+.043*np.cos(11*turn+.12)+.021*np.cos(7*turn-.35))
    y = 1.764+.104*course+.002*np.sin(3*angle)*np.sin(course*np.pi)
    points = np.stack([radius*np.cos(angle),y,.046+.022*course+radius*np.sin(angle)],axis=2)
    uv = np.stack(np.broadcast_arrays(.53+turn*(.45/(2*np.pi)),.10+.80*course),axis=2)
    row, col = np.gradient(points,axis=(0,1))
    normal = np.cross(row,col)
    normal[:,0] = normal[:,-1] = (normal[:,0]+normal[:,-1])*.5
    normal /= np.linalg.norm(normal,axis=2,keepdims=True)
    count = len(mesh.GetPointsAttr().Get())
    indices = np.arange(points.shape[0]*(sides+1)).reshape(-1,sides+1)+count
    a, b = indices[:-1,:-1].flatten(),indices[1:,:-1].flatten()
    faces = np.vstack((np.column_stack((a,b,b+1)),np.column_stack((a,b+1,a+1))))

    def append(attr, extra, kind):
        old = np.array(attr.Get())
        new = np.concatenate((old,extra.reshape((-1,)+old.shape[1:])))
        attr.Set(kind.FromNumpy(new.astype(old.dtype)))

    append(mesh.GetPointsAttr(),points,Vt.Vec3fArray)
    append(mesh.GetNormalsAttr(),normal,Vt.Vec3fArray)
    append(mesh.GetFaceVertexCountsAttr(),np.full(len(faces),3),Vt.IntArray)
    append(mesh.GetFaceVertexIndicesAttr(),faces,Vt.IntArray)
    prim = mesh.GetPrim()
    append(UsdGeom.PrimvarsAPI(prim).GetPrimvar('st'),uv,Vt.Vec2fArray)
    binding = UsdSkel.BindingAPI(prim)
    head = [str(j).split('/')[-1] for j in rig.GetJointsAttr().Get()].index('head')
    rows = (indices.size,1)
    append(binding.GetJointIndicesPrimvar(),np.tile([head,0,0,0],rows),Vt.IntArray)
    append(binding.GetJointWeightsPrimvar(),np.tile([1,0,0,0],rows),Vt.FloatArray)
    v = np.array(mesh.GetPointsAttr().Get())
    mesh.GetExtentAttr().Set(Vt.Vec3fArray.FromNumpy(np.stack([v.min(0),v.max(0)])))


def gather(points):
    # Sara's scanned layers use the same atlas as her face. Draw the long
    # side locks behind her ears and gather them at the nape without replacing
    # the fringe or the authored curls.
    x,y,z = points.T
    out = points.copy()
    sweep = (1-smooth(1.566,1.691,y))
    low = 1-smooth(1.508,1.600,y)
    out[:,0] *= 1-.62*sweep-.09*low
    out[:,2] += sweep*(.107-.73*z)+.016*low
    # Tuck the sides behind the ears and lift the front off the eyes.
    out[:,0] *= 1-.205*smooth(.062,.138,abs(x))
    out[:,1] += .025*(1-smooth(1.678,1.765,y))*(1-smooth(-.113,-.062,z))
    out[:,1] += .135*low+.045*sweep
    out[:,2] -= .042*sweep
    return out


def bake(source, destination):
    name = source.stem[5:]
    with TemporaryDirectory() as tmp:
        with ZipFile(source) as archive:
            archive.extractall(tmp)
        path = next(Path(tmp).glob('*.usdc'))
        stage = Usd.Stage.Open(str(path))
        rig = next(UsdSkel.Skeleton(p) for p in stage.Traverse() if p.IsA(UsdSkel.Skeleton))
        joints = joint_positions(rig)
        for prim in stage.Traverse():
            if not prim.IsA(UsdGeom.Mesh):
                continue
            part = prim.GetName()
            if part not in (BODY | CLOTH | {'SaraHair'}):
                continue
            mesh = UsdGeom.Mesh(prim)
            points = np.array(mesh.GetPointsAttr().Get(),dtype=float)
            def fit(values):
                return gather(values) if part == 'SaraHair' else tailor(values,joints,name,part)
            reshape_mesh(mesh,points,fit)
            assert np.isfinite(np.array(mesh.GetNormalsAttr().Get())).all()
            assert np.isfinite(np.array(mesh.GetPointsAttr().Get())).all()
            if part in {'SaraFabric','SaraPiping','SaraSkin'}:
                bind_cuffs(prim,points,rig,joints)
            if part == 'SaraHair':
                binding = UsdSkel.BindingAPI(prim)
                keys = [str(j).split('/')[-1] for j in rig.GetJointsAttr().Get()]
                indices = np.array(binding.GetJointIndicesPrimvar().Get()).reshape(-1,4)
                weights = np.array(binding.GetJointWeightsPrimvar().Get()).reshape(-1,4)
                y = points[:,1]
                mask = y < 1.63
                amount = 1-smooth(1.518,1.63,y[mask])
                indices[mask] = [keys.index('head'),keys.index('tailTip'),0,0]
                weights[mask] = np.column_stack((1-amount,amount,np.zeros((len(amount),2))))
                binding.GetJointIndicesPrimvar().Set(Vt.IntArray.FromNumpy(indices.flatten()))
                binding.GetJointWeightsPrimvar().Set(Vt.FloatArray.FromNumpy(weights.flatten()))
                topknot(mesh,rig)
        # Rewrite rather than appending new arrays to the old binary crate.
        clean = Path(tmp)/'CourtFit.usdc'
        stage.GetRootLayer().Export(str(clean))
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(clean)), str(destination)):
            raise RuntimeError(name)
        with ZipFile(destination) as archive:
            assert archive.testzip() is None
            if name == 'Sara':
                assert 'SaraAtlas.png' in archive.namelist()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source",type=Path)
    parser.add_argument("output",type=Path)
    options = parser.parse_args()
    if options.source.resolve() == options.output.resolve():
        parser.error('Use separate source and destination directories')
    options.output.mkdir(parents=True,exist_ok=True)
    for path in sorted(options.source.glob('Court*.usdz')):
        if path.stem != 'CourtRaul':
            bake(path,options.output/path.name)
            print(path.name,flush=True)
