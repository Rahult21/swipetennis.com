"""Fit the final skort silhouette and joint-bound details on the tour roster."""
import numpy as np
from pxr import UsdGeom, UsdSkel, Vt

from refine_tour_fit import reshape_mesh, smooth
from tour_hair import Scalp, Surface, unit


def set_surface(mesh, points):
    faces = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)
    a, b, c = points[faces].transpose(1, 0, 2)
    face_normals = np.cross(b-a, c-a)
    normals = np.zeros_like(points)
    for corner in faces.T:
        np.add.at(normals, corner, face_normals)
    normals /= np.maximum(np.linalg.norm(normals, axis=1, keepdims=True), 1e-10)
    mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(points.astype('f')))
    mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normals.astype('f')))
    mesh.GetExtentAttr().Set(Vt.Vec3fArray.FromNumpy(np.array([points.min(0), points.max(0)], dtype='f')))


def fit_skort(stage, rig):
    skirt = UsdGeom.Mesh.Get(stage, '/Athlete/Skort')
    pts = np.asarray(skirt.GetPointsAttr().Get(), dtype=float)
    uv = np.asarray(UsdGeom.PrimvarsAPI(skirt).GetPrimvar('st').Get())
    rim = pts[uv[:, 1] == 0]
    waist = np.median(rim[:, 1])
    width = np.ptp(rim[:, 0])/2
    front, back = np.min(rim[:, 2]), np.max(rim[:, 2])
    height = waist-np.median(pts[uv[:, 1] == uv[:, 1].max(), 1])
    # The narrowest point is above the garment join. The body and the skirt
    # share its continuous slope down to the fullest part of the high hip.
    def fullness(depth):
        u = np.clip((depth+.074)/.263, 0, 1)
        return u*u*(3-2*u)

    for name in ('Tank', 'TankBinding', 'Shirt', 'SidePanel', 'Skin', 'CrewSkin', 'TankSkin'):
        mesh = UsdGeom.Mesh.Get(stage, '/Athlete/'+name)
        points = np.asarray(mesh.GetPointsAttr().Get(), dtype=float)
        def torso(value):
            x, y, z = value.T
            depth = waist-y
            influence = fullness(depth)*(1-smooth(.11,.17,depth))
            influence *= 1-smooth(.137,.198,np.abs(x))
            result = value.copy()
            result[:, 0] += x*.31*influence
            result[:, 2] += (z-(front+back)/2)*.22*influence
            return result
        reshape_mesh(mesh, points, torso)

    # Spend more rows on the curved upper panel. The last few centimetres
    # retain the original pleats and hem undulation.
    rows, row_id = np.unique(uv[:, 1], return_inverse=True)
    depths = height*np.array([0,.019,.070,.144,.235,.347,.474,.608,.760,.946,1])
    depth = depths[row_id]
    u = fullness(depth)
    free = smooth(.15,height,depth)
    angle = uv[:, 0].astype(float)*2*np.pi
    width_at = width*(1+.44*u) + free*(.021+.003*np.cos(12*angle))
    front_at = front-.004-.037*u-.006*free
    back_at = back+.005+.061*u+.010*free
    # Blend the fitted waistband's original cross section into an oval hip.
    # Keeping corresponding UV columns preserves the seam around the back.
    ring = rim[np.argsort(uv[uv[:,1] == 0,0])]
    reference = ring[np.rint(uv[:,0]*len(ring)).astype(int)%len(ring)]
    ellipse_x = width*np.sin(angle)
    ellipse_z = (front+back)/2-(back-front)/2*np.cos(angle)
    keep = 1-smooth(.010,.12,depth)
    fitted = pts.copy()
    fitted[:,0] = width_at*np.sin(angle)+(reference[:,0]-ellipse_x)*keep
    fitted[:,2] = (front_at+back_at)/2-(back_at-front_at)/2*np.cos(angle)+(reference[:,2]-ellipse_z)*keep
    for i in range(len(rows)):
        select = row_id == i
        fitted[select,1] = waist-depth[select]+(pts[select,1]-np.median(pts[select,1]))*free[select]
    set_surface(skirt, fitted)
    # Each drape guide has a vertex with unit weight at the panel centre.
    # Move its bind and rest pivot together so collision uses the fitted hip.
    binding = UsdSkel.BindingAPI(skirt)
    ids = np.asarray(binding.GetJointIndicesPrimvar().Get()).reshape(len(pts),-1)
    weights = np.asarray(binding.GetJointWeightsPrimvar().Get()).reshape(ids.shape)
    bind = np.array(rig.GetBindTransformsAttr().Get())
    rest = np.array(rig.GetRestTransformsAttr().Get())
    for i, path in enumerate(rig.GetJointsAttr().Get()):
        if path.split('/')[-1].startswith('drape'):
            vertex, = np.flatnonzero(np.any((ids==i)&(weights>.999), axis=1))
            delta = fitted[vertex]-bind[i,3,:3]
            bind[i,3,:3] += delta
            rest[i,3,:3] += delta
    rig.GetBindTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(bind))
    rig.GetRestTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(rest))


def loop(surface, center, a, b, radius, bone, waves=0):
    angles = np.linspace(0, 2*np.pi, 65)
    gathers = np.cos(waves*angles) if waves else np.zeros_like(angles)
    path = center+(1+.115*gathers)[:,None]*(np.cos(angles)[:,None]*a+np.sin(angles)[:,None]*b)
    if waves:
        path += np.sin(waves*angles)[:,None]*unit(np.cross(a,b))*.0027
    surface.tube(path, radius*(1+.16*gathers), [{bone:1}]*len(path), 10)


# Individually fitted combinations. Bands sit on the non-racket forearm.
HOOPS = {'Mara','Sylvie','Faye','Nico','Remy'}
STUDS = {'Woman','IconPlayer','Bea','Zuri','Ilan','Luca','Ellis'}
SLIDES = {'Etta','Bea','Faye','IconPlayer'}
TRACKERS = {'Lina','Tessa','Zuri','Man','Emil','Finn','Tomas'}
CORDS = {'Woman','Etta','Bea','Mara','Anton','Ilan','Luca','Ellis','Remy','Nico'}


def accessories(stage, name, anchors, ids, left_handed):
    metal, cloth, graphite = Surface(), Surface(), Surface()
    head = anchors['head']
    if name in HOOPS | STUDS | SLIDES:
        scalp = Scalp(stage,anchors)
    for sign in (-1,1):
        if name in HOOPS | STUDS:
            lobe, normal = scalp.sample(head+[sign*.105,.006,.013])
            if name in HOOPS:
                center = lobe+normal*.002-[0,.005,0]
                loop(metal,center,np.array([0,.007,0]),np.array([sign*.003,0,.0045]),.0015,'head')
            else:
                metal.tube([lobe,lobe+normal*.0035,lobe+normal*.0058],
                           [.0028,.0043,.0011],[{'head':1}]*3,14)
    if name in SLIDES:
        for rise in (.0,.005):
            line = []
            for t in np.linspace(0,1,8):
                p,n = scalp.sample(head+[-.081,.065+rise+.016*t,-.039+.035*t])
                line.append(p+n*.008)
            metal.tube(line,[.0018]*len(line),[{'head':1}]*len(line),8)
    elastic = UsdGeom.Mesh.Get(stage,'/Athlete/PonyElastic')
    if elastic:
        pts = np.array(elastic.GetPointsAttr().Get())
        center = (pts.min(0)+pts.max(0))/2
        _,_,axes = np.linalg.svd(pts-center,full_matrices=False)
        loop(cloth,center,axes[0]*.0205,axes[1]*.018,.0055,'tailBase',10)
    if name in CORDS | TRACKERS:
        side = 'R' if left_handed else 'L'
        bone = 'twist'+side
        wrist, elbow = anchors['hand'+side], anchors['forearm'+side]
        axis = unit(elbow-wrist)
        a = unit(np.cross(axis,[0,0,1]))
        b = np.cross(axis,a)
        center = wrist+(elbow-wrist)*.31
        # Fit the bracelet around the measured forearm in this player's bind mesh.
        skin = np.array(UsdGeom.Mesh.Get(stage,'/Athlete/Skin').GetPointsAttr().Get())
        rel = skin-center
        band = rel[(abs(rel@axis)<.022)&(np.linalg.norm(rel,axis=1)<.075)]
        if len(band)>3:
            lo,hi=np.percentile(band@np.stack([a,b]).T,[0,100],axis=0)
            center += a*(lo[0]+hi[0])/2+b*(lo[1]+hi[1])/2
            ar,br=(hi-lo)/2+.0015
        else:
            ar,br=.032,.031
        if name in CORDS:
            loop(cloth,center,a*ar,b*br,.0021,bone)
            loop(metal,center+axis*.004,a*ar,b*br,.0011,bone)
        else:
            for offset in (-.004,0,.004):
                loop(graphite,center+axis*offset,a*ar,b*br,.0034,bone)
            outward = a if a[0]*center[0]>0 else -a
            top = center+outward*ar
            graphite.tube([top,top+outward*.003,top+outward*.005],[.009,.010,.0085],[{bone:1}]*3,12)
    for surface, material in ((metal,'TourMetal'),(cloth,'TourCord'),(graphite,'TourTracker')):
        if surface.faces:
            surface.write(stage,material,ids)
