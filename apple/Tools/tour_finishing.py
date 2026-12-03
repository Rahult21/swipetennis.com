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
        u = np.clip((depth+.074)/.285, 0, 1)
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
    width_at = width*(1+.35*u) + free*(.012+.002*np.cos(12*angle))
    front_at = front-.004-.037*u-.020*free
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
    set_skirt_and_guides(skirt, rig, fitted)


def set_skirt_and_guides(skirt, rig, fitted):
    set_surface(skirt, fitted)
    # Each drape guide has a vertex with unit weight at the panel centre.
    # Move its bind and rest pivot together so collision uses the fitted hip.
    binding = UsdSkel.BindingAPI(skirt)
    ids = np.asarray(binding.GetJointIndicesPrimvar().Get()).reshape(len(fitted),-1)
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


def horizontal_section(mesh, height):
    """Intersect triangle edges with a horizontal plane in bind space."""
    points = np.asarray(mesh.GetPointsAttr().Get(), dtype=float)
    triangles = points[np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)]
    return edge_crossings(triangles, 1, height)


def edge_crossings(triangles, axis, level):
    ends = np.roll(triangles, -1, axis=1)
    crosses = (triangles[:, :, axis] > level) != (ends[:, :, axis] > level)
    a, b = triangles[crosses], ends[crosses]
    t = (level-a[:, axis]) / (b[:, axis]-a[:, axis])
    return a + t[:, None]*(b-a)


def fit_womens_hips(stage, rig):
    paths = list(rig.GetJointsAttr().Get())
    tags = [path.split('/')[-1] for path in paths]
    bind = np.array(rig.GetBindTransformsAttr().Get())
    hip = bind[tags.index('thighR'), 3, 1]
    shorts = UsdGeom.Mesh.Get(stage, '/Athlete/Shorts')
    points = np.asarray(shorts.GetPointsAttr().Get())
    triangles = points[np.asarray(shorts.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)]
    # The lowest point of the centre seam locates the two leg openings.
    leg_top = edge_crossings(triangles, 0, 0)[:, 1].min() - .003
    def hip_width_for(triangles):
        legs = edge_crossings(triangles, 1, leg_top)[:, 0]
        return 1.10*(np.ptp(legs[legs < 0])+np.ptp(legs[legs > 0]))

    def fit_for(mesh, target, skirt=False):
        scale = target / np.ptp(horizontal_section(mesh, hip)[:, 0])
        # A fixed multiplier would exaggerate the already wider cloth just
        # below the socket. Blend widths along the upper thigh instead.
        levels = np.linspace(leg_top, hip, 24)
        widths = np.array([np.ptp(horizontal_section(mesh, h)[:, 0]) for h in levels])
        def deform(values):
            x, y, _ = values.T
            # Keep the skirt panel full down to its free hem. On divided
            # garments, blend back into each original upper thigh.
            gain = scale-1
            if not skirt:
                u = smooth(leg_top, hip, y)
                width = np.interp(y, levels, widths)
                desired = widths[0] + u*(widths[-1]*scale-widths[0])
                gain = np.where(y < hip, desired/width-1, gain)
            influence = 1-smooth(hip, hip+.155, y)
            influence *= 1-smooth(.23, .29, abs(x))
            result = values.copy()
            result[:, 0] += x*gain*influence
            return result
        # Cross sections can cut long triangles whose corners sit outside
        # the plateau. Solve against the interpolated fitted surface.
        vertices = np.asarray(mesh.GetPointsAttr().Get(), dtype=float)
        faces = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)
        for _ in range(12):
            fitted = deform(vertices)[faces]
            width = np.ptp(edge_crossings(fitted, 1, hip)[:, 0])
            desired = target if skirt else hip_width_for(fitted)
            if abs(desired-width) < 1e-8:
                break
            scale *= desired/width
        return deform

    body_fit = fit_for(shorts, hip_width_for(triangles))
    skort = UsdGeom.Mesh.Get(stage, '/Athlete/Skort')
    fitted_points = body_fit(points.astype(float))
    target = hip_width_for(fitted_points[np.asarray(shorts.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)])
    skirt_fit = fit_for(skort, target, skirt=True)
    for name in ('Skin','TankSkin','CrewSkin','Shorts','Liner','Skort','Tank',
                 'TankBinding','Shirt','SidePanel','Placket','PoloButtons'):
        mesh = UsdGeom.Mesh.Get(stage, '/Athlete/'+name)
        if mesh:
            reshape_mesh(mesh, np.asarray(mesh.GetPointsAttr().Get(), dtype=float),
                         skirt_fit if name == 'Skort' else body_fit)

    for i, tag in enumerate(tags):
        fit = skirt_fit if tag.startswith('drape') else body_fit
        bind[i, 3, :3] = fit(bind[i:i+1, 3, :3])[0]
    rest = bind.copy()
    lookup = {path:i for i,path in enumerate(paths)}
    for i, path in enumerate(paths):
        parent = path.rpartition('/')[0]
        if parent:
            rest[i] = bind[i] @ np.linalg.inv(bind[lookup[parent]])
    rig.GetBindTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(bind))
    rig.GetRestTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(rest))


def cut_flared_skort(stage, rig):
    """Shape the fitted hip block into a broad waistband and a flared skirt."""
    skirt = UsdGeom.Mesh.Get(stage, '/Athlete/Skort')
    points = np.asarray(skirt.GetPointsAttr().Get(), dtype=float)
    uv = np.asarray(UsdGeom.PrimvarsAPI(skirt).GetPrimvar('st').Get())
    rows, row = np.unique(uv[:, 1], return_inverse=True)
    top = points[row == 0]
    waist = np.median(top[:, 1])
    length = waist-np.median(points[row == len(rows)-1, 1])
    # Three close rings turn the lower edge of the smooth waistband. Two
    # more at the bottom form the narrow turned hem visible in side light.
    depth = np.array([0, .035, .145, .169, .179, .193, .35, .56, .77, .98, 1])[row]
    angle = uv[:, 0].astype(float)*2*np.pi
    joint_names = [path.split('/')[-1] for path in rig.GetJointsAttr().Get()]
    hip = np.asarray(rig.GetBindTransformsAttr().Get())[joint_names.index('thighR'), 3, 1]
    hip_depth = (waist-hip)/length
    hip_section = horizontal_section(skirt, hip)
    belt_width = np.ptp(top[:, 0])/2+.010
    hip_width = np.ptp(hip_section[:, 0])/2
    flare = np.clip((depth-.18)/.82, 0, 1)
    # Continue the side seam from the high hip to the hem on one bias.
    width = np.interp(depth, [0,.18,hip_depth,1],
                      [belt_width, belt_width+.018, hip_width, hip_width+.057])
    seam = .0028*np.exp(-((depth-.169)/.012)**2)
    hem = .0015*smooth(.97,.98,depth)*(1-smooth(.98,1,depth))
    # Broad alternating folds gather depth toward the free edge. A small
    # phase shift lets each fold lean and keeps the front from looking pleated.
    phase = 7*angle+.65*np.sin(2*angle+.4)+.48*flare
    fold = (.014*np.cos(phase)+.003*np.cos(3*angle-.6))*flare**.85
    top_front, top_back = top[:, 2].min(), top[:, 2].max()
    center_z = np.interp(depth, [0,hip_depth,1],
                         [(top_front+top_back)/2, np.mean([hip_section[:,2].min(),hip_section[:,2].max()]), -.023])
    radius_z = np.interp(depth, [0,.18,hip_depth,1],
                         [(top_back-top_front)/2+.005, (top_back-top_front)/2+.017,
                          np.ptp(hip_section[:,2])/2+.003, np.ptp(hip_section[:,2])/2+.048])
    fitted = points.copy()
    fitted[:, 0] = (width+seam+hem+fold)*np.sin(angle)
    fitted[:, 2] = center_z-(radius_z+seam+hem+fold)*np.cos(angle)
    fitted[:, 1] = waist-depth*length + .0055*np.cos(phase-.3)*flare**2
    # The original skirt strip was wound toward the liner. Orient the
    # triangles outward so the folds catch the court lights on their face.
    faces = np.asarray(skirt.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)
    skirt.GetFaceVertexIndicesAttr().Set(Vt.IntArray.FromNumpy(faces[:, ::-1].flatten()))
    set_skirt_and_guides(skirt, rig, fitted)


def lower_womens_inseams(stage):
    """Halve the vertical opening from hem to crotch on each divided garment."""
    for piece in ('Shorts', 'Liner'):
        mesh = UsdGeom.Mesh.Get(stage, '/Athlete/'+piece)
        points = np.asarray(mesh.GetPointsAttr().Get(), dtype=float)
        faces = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)
        crotch = edge_crossings(points[faces], 0, 0)[:, 1].min()
        # Use the hem beside the inseam, allowing for each leg's flared cut.
        hem = points[abs(points[:, 0]) < .080, 1].min()
        opening = crotch-hem
        def lower(values):
            x, y, _ = values.T
            inner = 1-smooth(.036, .115, abs(x))
            above = 1-smooth(crotch+.020, crotch+.105, y)
            result = values.copy()
            result[:, 1] -= .5*np.clip(y-hem, 0, opening+.012)*inner*above
            return result
        reshape_mesh(mesh, points, lower)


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
