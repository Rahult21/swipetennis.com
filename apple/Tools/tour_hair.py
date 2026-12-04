"""Original tour hair geometry and prescription sports frames, in bind metres."""
from collections import Counter
from math import atan2, cos, pi, sin, sqrt
import numpy as np
from pxr import Gf, Sdf, UsdGeom, UsdSkel, Vt


def unit(v):
    return v/max(1e-12,np.linalg.norm(v))


class Surface:
    def __init__(self):
        self.p, self.n, self.uv, self.bones, self.faces = [], [], [], [], []

    def rings(self, rings, closed=True):
        first = len(self.p)
        width = len(rings[0])
        for ring in rings:
            for pos,normal,uv,bones in ring:
                self.p.append(pos); self.n.append(normal); self.uv.append(uv); self.bones.append(bones)
        for i in range(len(rings)-1):
            for j in range(width if closed else width-1):
                a=first+i*width+j; b=first+i*width+(j+1)%width
                self.faces.extend(((a,b,b+width),(a,b+width,a+width)))

    def tube(self, points, radii, bones, sides=6):
        points = np.array(points)
        axis = unit(points[-1]-points[0])
        ref = np.array([1.,0,0]) if abs(axis[0])<.8 else np.array([0.,1.,0])
        rings = []
        for i,(p,radius,weights) in enumerate(zip(points,radii,bones)):
            axis = unit(points[min(len(points)-1,i+1)]-points[max(0,i-1)])
            across = unit(ref-axis*(ref@axis)); depth = np.cross(axis,across); ref = across
            ring=[]
            for j in range(sides):
                angle=2*pi*j/sides; normal=across*cos(angle)+depth*sin(angle)
                ring.append((p+normal*radius,normal,(j/sides,i/(len(points)-1)),weights))
            rings.append(ring)
        self.rings(rings)

    def lock(self, line, across, widths, bones, thickness):
        """A tapered, lens-shaped interior beneath the feathered fibre cards."""
        rows=[]
        for i,(point,side,width,weights) in enumerate(zip(line,across,widths,bones)):
            tangent=unit(line[min(i+1,len(line)-1)]-line[max(0,i-1)])
            normal=unit(np.cross(side,tangent))
            side=unit(np.cross(tangent,normal))
            row=[]
            for angle in np.arange(6)*pi/3:
                offset=width*(.5*cos(angle)*side+thickness*sin(angle)*normal)
                shading=unit(2*cos(angle)*side+sin(angle)*normal/thickness)
                row.append((point+offset,shading,(angle/(2*pi),i/(len(line)-1)),weights))
            rows.append(row)
        self.rings(rows)

    def write(self,stage,name,joint_index):
        layer=stage.GetRootLayer()
        mesh_path=Sdf.Path('/Athlete/'+name)
        material=Sdf.Path('/Athlete/Looks/'+name)
        Sdf.CopySpec(layer,Sdf.Path('/Athlete/Headband'),layer,mesh_path)
        Sdf.CopySpec(layer,Sdf.Path('/Athlete/Looks/Headband'),layer,material)
        mesh=UsdGeom.Mesh.Get(stage,mesh_path)
        mesh.GetPrim().GetRelationship('material:binding').SetTargets([material])
        points=np.array(self.p,dtype='f')
        mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(points))
        mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(np.asarray(self.n,dtype='f')))
        mesh.GetExtentAttr().Set([Gf.Vec3f(*points.min(axis=0).tolist()),Gf.Vec3f(*points.max(axis=0).tolist())])
        mesh.GetFaceVertexCountsAttr().Set(Vt.IntArray.FromNumpy(np.full(len(self.faces),3,dtype='i')))
        mesh.GetFaceVertexIndicesAttr().Set(Vt.IntArray.FromNumpy(np.asarray(self.faces,dtype='i').ravel()))
        UsdGeom.PrimvarsAPI(mesh).GetPrimvar('st').Set(Vt.Vec2fArray.FromNumpy(np.array(self.uv,dtype='f')))
        j=np.zeros((len(points),4),dtype='i');w=np.zeros(j.shape,dtype='f')
        for i,weights in enumerate(self.bones):
            for k,(key,amount) in enumerate(weights.items()):
                j[i,k]=joint_index[key];w[i,k]=amount
        bind=UsdSkel.BindingAPI(mesh)
        bind.GetJointIndicesPrimvar().Set(Vt.IntArray.FromNumpy(j.ravel()))
        bind.GetJointWeightsPrimvar().Set(Vt.FloatArray.FromNumpy(w.ravel()))


class Scalp:
    """Radial samples of the fitted skin, in the same bind space as the hair."""
    def __init__(self, stage, a):
        self.center = np.array([0., a['eyeR'][1]+.015, a['head'][2]+.004])
        triangles = []
        for name in ('Skin','HairRoots','TankSkin'):
            mesh = UsdGeom.Mesh.Get(stage, '/Athlete/'+name)
            if not mesh: continue
            pts = np.asarray(mesh.GetPointsAttr().Get())
            faces = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
            tri = pts[faces]
            triangles.extend(tri[(tri[:,:,1].min(1)>self.center[1]-.155)&(abs(tri[:,:,0]).max(1)<.113)])
        tris = np.asarray(triangles)
        self.start = tris[:,0]
        self.edge = tris[:,1]-self.start
        self.other = tris[:,2]-self.start
        self.offset = self.center-self.start
        self.q = np.cross(self.offset,self.edge)
        self.depth = np.einsum('ij,ij->i',self.other,self.q)

    def sample(self, point):
        ray = unit(point-self.center)
        cross = np.cross(ray,self.other)
        denominator = np.einsum('ij,ij->i',self.edge,cross)
        inverse = np.divide(1.,denominator,out=np.zeros_like(denominator),where=abs(denominator)>1e-10)
        u = np.einsum('ij,ij->i',self.offset,cross)*inverse
        v = (self.q@ray)*inverse
        depth = self.depth*inverse
        hit = (u>=-1e-6)&(v>=-1e-6)&(u+v<=1.000001)&(depth>.025)&(depth<.162)
        if not hit.any(): return np.array(point),ray
        k = np.argmax(np.where(hit,depth,0))
        normal = unit(np.cross(self.edge[k],self.other[k]))
        if normal@ray<0: normal=-normal
        return self.center+ray*depth[k],unit(.55*normal+.45*ray)


def folded_collar(stage, anchors, joint_index):
    """Drape the polo fold from the shirt's actual neckline and its skin weights."""
    mesh = UsdGeom.Mesh.Get(stage,'/Athlete/Shirt')
    pts = np.asarray(mesh.GetPointsAttr().Get())
    faces = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
    unique, first, remap = np.unique(np.round(pts,5),axis=0,return_index=True,return_inverse=True)
    edges = Counter(tuple(sorted((a,b))) for tri in remap[faces] for a,b in zip(tri,np.roll(tri,-1)))
    border = {i for edge,count in edges.items() if count==1 for i in edge}
    neck = anchors['neck']
    api = UsdSkel.BindingAPI(mesh)
    indices = np.asarray(api.GetJointIndicesPrimvar().Get()).reshape(len(pts),-1)
    weights = np.asarray(api.GetJointWeightsPrimvar().Get()).reshape(len(pts),-1)
    names = {n:key for key,n in joint_index.items()}
    ring = []
    for i in border:
        q = unique[i]
        if abs(q[0])>.107 or q[1]<neck[1]-.055: continue
        angle = atan2(q[0],neck[2]-q[2])%(2*pi)
        if min(angle,2*pi-angle)<.10: continue
        joint = {names[j]:float(w) for j,w in zip(indices[first[i]],weights[first[i]]) if w>0}
        ring.append((angle,q,joint))
    ring.sort(key=lambda v:v[0])
    assert len(ring)>=20
    rows=[]
    for angle,seam,bones in ring:
        outward=unit(np.array([seam[0],0,seam[2]-neck[2]]))
        front=min(angle,2*pi-angle)
        tip=np.exp(-((front-.48)/.31)**2)
        fan=.015+.022*tip+.006*(1-cos(angle))
        row=[]
        # The turn of cloth is 8 mm high. The pointed ends of the folded
        # collar lie on the chest with the same moving seam as the polo.
        for u,(width,rise) in enumerate([(-.002,.001),(-.002,.009),(.003,.010),(fan,.001-.037*tip)]):
            row.append((seam+outward*width+[0,rise,0],unit(outward*.35+[0,.75,0]),
                        (angle/(2*pi),u/3),bones))
        rows.append(row)
    stage.RemovePrim('/Athlete/Collar');stage.RemovePrim('/Athlete/CollarEdge')
    collar=Surface();collar.rings(rows,False);collar.write(stage,'Collar',joint_index)


def braided_pony(a, sample):
    surface=Surface();eye=a['eyeR'][1];center=a['head'][2]+.003
    # Narrow raised rows follow the curvature of the skull and converge
    # at the gathering point behind the crown.
    for j in range(-7,8):
        strand, radii = [], []
        for t in np.linspace(0,1,28):
            phi = j*.117*(1+.78*t)+.033*sin(j*.77+4*t)
            # From the forehead over the crown and down towards the tie.
            v = 1-.99*t/.51 if t<.51 else (t-.51)/.49*.72+.01
            if t>=.51:
                phi = pi-phi
            p,n = sample(v,phi)
            radius=(.0012+.0015*sin(pi*t)**.65)*min(1,.12+10*t)
            strand.append(p+n*(.0004+.66*radius))
            radii.append(radius*(1+.17*sin(t*60*pi+j)))
        surface.tube(strand,radii,[{"head":1}]*len(strand),5)
    # Separate three-strand braids bend with the shared tie and tip
    # landmarks. Their varying lengths leave a readable outline in flight.
    start=np.array([.004,eye+.052,center+.104])
    for braid in range(9):
        phi=2*pi*braid/9
        for strand in range(3):
            line=[];radii=[];weights=[]
            for t in np.linspace(0,1,36):
                curl=t*14*pi+strand*2*pi/3+phi
                width=.012+.019*sin(pi*t*.84)
                pos=start+np.array([cos(phi)*width+.017*t*t,
                    -(.222+.056*(.5+.5*sin(2.4*braid)))*t,
                    .082*sin(pi*t*.62)+sin(phi)*width+.014*t])
                pos+=np.array([cos(curl),0,sin(curl)])*.0037*(1-.65*t)
                line.append(pos);radii.append(.0036*(1-.65*t))
                tip=t*t*(3-2*t)
                weights.append({'tailBase':1-tip,'tailTip':tip})
            surface.tube(line,radii,weights,5)
    return surface


# Length of tied hair (m), curl amplitude (m), crown lift (m), sweep direction.
# The short cuts use the same skull sampler and vary the taper and curl.
GROOM = {
    "Woman": (.206,.004,.006,1), "Mara": (.136,.010,.007,-1),
    "IconPlayer": (.228,.006,.015,1), "Etta": (.128,.012,.014,-1),
    "Zuri": (.214,.007,.006,1), "Lina": (.172,.005,.007,-1),
    "Bea": (.154,.007,.010,-1), "Sylvie": (.231,.003,.006,1),
    "Tessa": (.165,.008,.008,1), "Faye": (.225,.012,.011,-1),
    "Man": (0,.003,.017,-1), "Ilan": (0,.005,.023,1),
    "Nico": (0,.009,.019,-1), "Emil": (0,.004,.027,1),
    "Anton": (0,.002,.012,-1), "Luca": (0,.001,.003,1),
    "Finn": (0,.009,.024,1), "Remy": (0,.002,.013,-1),
    "Tomas": (0,.008,.018,1), "Ellis": (0,.004,.020,-1),
}

# Free layers: length below hairline, wave amplitude, fraction of a wave
# cycle per lock, and the angle where the curtain starts at each temple.
# Short back and sides can move separately from the swept top.
LAYERS = {
    "Etta": (.068,.008,2.30,1.12),
    "Bea": (.101,.005,.83,1.04), "Faye": (.148,.012,1.85,1.13),
    "Lina": (.072,.004,.72,1.48), "Sylvie": (.115,.004,.80,1.58),
    "Man": (.024,.003,.78,1.23), "Ilan": (.038,.005,1.05,1.18),
    "Nico": (.025,.005,2.00,1.28), "Emil": (.086,.008,1.18,1.12),
    "Finn": (.045,.007,1.96,1.15), "Remy": (.021,.002,.66,1.52),
    "Tomas": (.050,.006,1.57,1.39), "Ellis": (.058,.005,.86,1.26),
}


# Forehead height, signed part from centre, temple recession, and fullness.
# The first two geometric measures are metres and radians respectively.
HAIRLINES = {
    "Woman": (-.004, .22, .002, 1.08), "Mara": (-.001, -.60, -.002, 1.09),
    "IconPlayer": (.002, -.13, .001, 1.07), "Etta": (.003, -.22, -.003, 1.12),
    "Zuri": (-.002, .03, -.004, .98), "Lina": (-.002, -.36, .001, 1.09),
    "Bea": (.001, -.18, -.002, 1.12), "Sylvie": (-.003, .07, .003, 1.09),
    "Tessa": (-.005, .58, .001, 1.04), "Faye": (-.002, -.58, .001, 1.15),
    "Man": (.002, -.56, .010, 1.13), "Ilan": (-.002, .60, .005, 1.10),
    "Nico": (.003, -.24, .003, 1.22), "Emil": (-.003, .54, .004, 1.21),
    "Anton": (.005, -.41, .012, 1.15), "Luca": (.004, .06, .008, 1.02),
    "Finn": (-.004, .47, .006, 1.24), "Remy": (.001, -.30, .010, 1.12),
    "Tomas": (.005, .19, .014, 1.18), "Ellis": (-.002, -.41, .007, 1.16),
}

# Keep the short coiled and bob cuts distinct, pulling the long layers
# into a higher elastic so the athlete's face remains clear on a sprint.
TIED = {"Woman", "Mara", "Lina", "Sylvie", "Tessa", "Zuri", "IconPlayer", "Faye", "Bea", "Etta"}


def groom_guides(stage, joints):
    rig = UsdSkel.Skeleton.Get(stage, "/Athlete/Rig")
    paths = list(rig.GetJointsAttr().Get())
    bind = list(rig.GetBindTransformsAttr().Get())
    rest = list(rig.GetRestTransformsAttr().Get())
    head = joints["head"]
    for name, offset in {
        "groomCrownL": (-.043,.074,-.032), "groomCrownR": (.043,.074,-.032),
        "groomLockL": (-.067,.030,-.027), "groomLockR": (.067,.030,-.027),
        "groomNape": (0,.025,.077),
    }.items():
        if name in joints:
            continue
        local = Gf.Matrix4d(1)
        local.SetTranslate(Gf.Vec3d(*offset))
        joints[name] = len(paths)
        paths.append(str(paths[head]) + "/" + name)
        bind.append(local * bind[head])
        rest.append(local)
    rig.GetJointsAttr().Set(Vt.TokenArray(paths))
    rig.GetBindTransformsAttr().Set(Vt.Matrix4dArray(bind))
    rig.GetRestTransformsAttr().Set(Vt.Matrix4dArray(rest))


def icon_waves(stage, joints, sample, ribbon, clumps, anchors, part, rng):
    """Feathered shoulder-length layers and a parted, swept-out fringe."""
    def cross_section(line, normals):
        return [unit(np.cross(line[min(i+1,len(line)-1)]-line[max(0,i-1)], normal))
                for i,normal in enumerate(normals)]

    locks = Surface()
    eye = anchors["eyeR"][1]
    nape, _ = sample(.89, pi)
    anchors["tailBase"][:] = nape
    anchors["tailTip"][:] = nape + [0, -.103, .031]
    for layer, count in enumerate((46, 43, 34)):
        for j in range(count):
            phi = .89 + (2*pi-1.78)*(j+rng.uniform(-.15,.15))/(count-1)
            az = abs((phi+pi)%(2*pi)-pi)
            back = np.clip((az-1.45)/.86, 0, 1)
            root_level = .90-.13*layer+rng.uniform(-.060,.055)
            exit_level = min(.985,.94-.035*layer+rng.uniform(-.020,.025))
            root, _ = sample(exit_level, phi)
            radial = np.array([sin(phi),0,-cos(phi)])
            across = np.cross([0,1,0],radial)
            outward = 1 if sin(phi)>0 else -1
            guide = "groomLockR" if outward>0 else "groomLockL"
            # The upper tier ends around the jaw. The lower tier feathers
            # out at the shoulder, with a separate wave at the nape.
            tip_y = eye - (.184 + .024*back - .032*layer) + rng.uniform(-.015,.014)
            spread = (.013 + .006*layer) * (1-.26*back)
            wave = rng.uniform(.009,.016)*(1-.14*layer)
            rhythm = 2.7*az + .28*layer + rng.uniform(-.24,.24)
            width = rng.uniform(.016,.027)
            line=[]; normals=[]; widths=[]; bones=[]
            for progress in np.linspace(0,1,23):
                t = max(0,(progress-.21)/.79)
                growth = min(1,progress/.21)
                # Let each lock emerge along the scalp with a different
                # starting height, then carry it away from the head.
                scalp_point, normal = sample(root_level+(exit_level-root_level)*growth,phi)
                curl = wave*(sin(2*pi*.83*t+rhythm)-sin(rhythm))*t
                flick = t**4
                crest = (.025-.005*layer)*sin(2*pi*t)*sin(pi*t*.90)
                # Swing out at the ear, turn back in at the jaw, then let
                # the long ends flick outward and back across the shoulder.
                point = scalp_point + normal*(.0017+.0013*growth)
                point += radial*(spread*sin(pi*t) + .62*curl + crest + .035*flick)
                point += across*(.45*curl + outward*(.012*sin(pi*t)**2+.012*flick))
                turn_up = (.035+.009*(1-back))*t**5
                point += [0, (tip_y-root[1])*t + turn_up, .057*t*t*(1-.40*back)]
                line.append(point); normals.append(unit(normal*(1-t)+radial*t))
                widths.append(width*(.17+.83*sin(pi*progress)**.67)*(1-.78*t*t))
                free = t*t*(3-2*t)
                tip = .32*free*t*t
                guide_weight = (free-tip)*(1-back)
                bones.append({"head":1-free, guide:guide_weight,
                              "groomNape":free-tip-guide_weight,"tailTip":tip})
            sides = cross_section(line,normals)
            ribbon(line,sides,widths,bones,locks)
            if layer == 0 or j%2 == 0:
                # Let the translucent fibres carry the fine tip beyond the
                # opaque interior, keeping its ends soft against the court.
                interior = [w*.82*(1-.81*(i/(len(widths)-1))**3) for i,w in enumerate(widths)]
                clumps.lock(line,sides,interior,bones,.19)
    locks.write(stage,"LooseLayers",joints)

    fringe=Surface()
    for sign in (-1,1):
        crown = "groomCrownL" if sign < 0 else "groomCrownR"
        guide = "groomLockL" if sign < 0 else "groomLockR"
        for j in range(22):
            start = .44+.49*(j+rng.uniform(0,1))/22
            offset = rng.uniform(.022,.056)
            drift = (.98+.36*(1-start))*rng.uniform(.95,1.10)
            length = rng.uniform(.052,.095)*(.78+.22*abs(j-10)/11)
            width = rng.uniform(.010,.018)
            line=[]; normals=[]; widths=[]; bones=[]
            for t in np.linspace(0,1,22):
                on_scalp = min(1,t/.73)
                end = max(0,(t-.73)/.27)
                angle = part+sign*(offset+drift*sin(on_scalp*pi*.46)+.20*end)
                pos, normal = sample(start+(.998-start)*on_scalp, angle)
                arch = (.010+.004*start)*sin(pi*t)**1.4
                pos += normal*(.001+arch+.010*end**2)
                pos += [sign*.022*end**1.4,-length*end+.018*end**4,.024*end*end]
                line.append(pos); normals.append(normal)
                widths.append(width*(.64+.36*sin(pi*t))*(1-.96*t**2.3))
                free=.84*t*t
                bones.append({"head":1-free, crown:free*(1-end), guide:free*end})
            ribbon(line,cross_section(line,normals),widths,bones,fringe)
    fringe.write(stage,"LooseFringe",joints)


def court_groom(stage, name, a, scalp, joints):
    length, curl, lift, hand = GROOM[name]
    front, part_angle, temple, fullness = HAIRLINES[name]
    icon = name == "IconPlayer"
    lift *= fullness * (1.16 if name != "Luca" else 1.06)
    coiled = name in ("Etta","Nico","Finn","Tomas")
    buzz = name == "Luca"
    part_strength = 0 if buzz or name == "Zuri" else .51 if name in TIED else .44 if icon else .37
    swept_part = name in (TIED | {"IconPlayer","Bea","Emil","Anton","Ilan","Ellis"})
    tied = name in TIED
    rng = np.random.default_rng(6200 + list(GROOM).index(name))
    skull = Scalp(stage, a)
    eye = a["eyeR"][1]
    radius = scalp-skull.center[1]
    # Cache a fitted cap on the measured skull. Individual clumps can then
    # interpolate across it without casting rays for every strand vertex.
    counts = 96
    levels = 22
    positions = np.empty((levels+1,counts,3))
    normals = np.empty_like(positions)
    skin = np.empty_like(positions)
    cap = Surface()
    rows = []
    for i in range(levels+1):
        t = i/levels
        row = []
        for j in range(counts):
            phi = j*2*pi/counts
            az = abs((phi+pi)%(2*pi)-pi)
            edge = np.interp(az,[0,.54,.83,1.08,1.30,1.48,1.72,1.98,2.35,pi],
                             [.049,.055,.053,.030,-.010,.004,.013,-.020,-.050,-.068])
            edge += front * max(0, cos(phi))
            # Fill the frontal corners with a soft split and carry the new
            # hairline into the temples. Athletic ties and braids still show
            # their individual parting and the buzz retains a close edge.
            front_fill = .007 if buzz else .014 if tied else .016 if icon else .012
            edge -= front_fill * np.exp(-((az - .40) / .71)**2)
            if tied:
                edge += .005 * np.exp(-((az - .54) / .43)**2)
            edge += .46 * temple * np.exp(-((az - .92) / .32)**2)
            edge += .0041*sin(phi*2+.62*hand)*max(0,cos(phi))
            edge += .0014*sin(phi*9+.53*hand)+.0007*sin(phi*21+part_angle)
            edge -= .0042*np.exp(-((phi-.10*hand)/.23)**2)
            theta = (.003+.997*t)*np.arccos(np.clip((eye+edge-skull.center[1])/radius,-.97,.97))
            heading = phi+hand*(.17 if name in TIED else .32)*sin(pi*t)*(.38+.62*cos(phi))
            ray = np.array([.088*sin(theta)*sin(heading),radius*cos(theta),-.111*sin(theta)*cos(heading)])
            pos,normal = skull.sample(skull.center+ray)
            part = 1-part_strength*np.exp(-(((phi-part_angle+pi)%(2*pi)-pi)/.20)**2)*max(0,cos(phi))
            taper = (.34+.66*max(0,cos(phi))) if not length else .84
            front_volume = (0 if buzz else .007 + .004 * abs(hand)) * np.exp(-((az - .39) / .94)**2)
            height = .0012 + lift * part * (1-t**2.5) * taper + front_volume * sin(pi*t)**1.13
            if not buzz:
                # The broad combed waves are supported by the cap and stay
                # anchored while the end fibres flex in wind.
                crest = .0023 * sin(10 * phi + hand * 8 * t) + .0018 * sin(5 * phi - 11 * t)
                height += max(0, crest) * sin(pi*t)**1.42
            if coiled:
                height += .0027*(1-t)*sin(14*phi+12*t)
            skin[i,j] = pos
            if not length:
                height += lift*.22*sin(pi*t)*(.5+.5*sin(7*phi+3*t))
            if swept_part and name != "Zuri":
                # A narrow scalp part interrupts the cap, tapering into
                # the crown rather than cutting a stripe across the head.
                delta = (phi-part_angle-.105*(1-t)+pi)%(2*pi)-pi
                line = .25+.75*np.clip((t-.42)/.27,0,1)
                part_width = .021 if icon else .028
                opening = np.exp(-((delta+sin(t*14)*.012)/part_width)**2)*line
                height = height * (1-.84*opening) - .00035*opening
            pos = pos + normal*height
            positions[i,j],normals[i,j] = pos,normal
            row.append((pos,normal,(j/counts,t),{"head":1}))
        row.append((row[0][0],row[0][1],(1,t),row[0][3]))
        rows.append(row)
    cap.rings(rows,False)
    cap.write(stage,"GroomBase",joints)

    def sample(t, phi, bare=False):
        y = min(levels-.0001,max(0,t*levels))
        x = (phi%(2*pi))*counts/(2*pi)
        i,j = int(y),int(x)
        fy,fx = y-i,x-j
        def interpolate(grid):
            v = grid[i:i+2,j]*(1-fx)+grid[i:i+2,(j+1)%counts]*fx
            return v[0]*(1-fy)+v[1]*fy
        return interpolate(skin if bare else positions),unit(interpolate(normals))

    cards = Surface()
    clumps = Surface()
    def ribbon(line, sides, widths, bones, target=cards):
        rows = []
        for i,(pt,across,width,bone) in enumerate(zip(line,sides,widths,bones)):
            tangent = unit(line[min(i+1,len(line)-1)]-line[max(0,i-1)])
            normal = unit(np.cross(across,tangent))
            t = i/(len(line)-1)
            rows.append([(pt+across*(u-.5)*width+normal*(.09*width*sin(pi*u)),normal,(u,1-t),bone)
                         for u in (0,.5,1)])
        target.rings(rows,False)

    def crown_bone(phi):
        if cos(phi)<-.57:
            return "groomNape"
        return "groomCrownL" if sin(phi)<0 else "groomCrownR"

    # Fine juvenile hairs feather the fitted cap across the forehead and
    # temples. Roots follow the scalp and only their tapered tips can move.
    linework = Surface()
    count = 198 if icon else 220 if buzz else 268
    for strand in range(count):
        phi = -1.57+3.14*(strand+rng.uniform(.03,.97))/count
        start = rng.uniform(.916,.996)
        reach = rng.uniform(.002,.005) if (icon or buzz) else rng.uniform(.003,.008)
        width = rng.uniform(.00020,.00048) if buzz else rng.uniform(.00023,.00060)
        sign = 1 if phi>=part_angle else -1
        key = "groomLockL" if phi<0 else "groomLockR"
        line=[]; sides=[]; widths=[]; weights=[]
        for t in np.linspace(0,1,8):
            axis = phi + sign*(.022*t+(.055 if not buzz else .014)*t*t)
            progress = start + .16*t
            p,n = sample(progress,axis,bare=True)
            sidestep = unit(np.cross([0,1,0],n))
            down = unit(np.cross(sidestep,n))
            if down[1]>0: down=-down
            tip = max(0,(progress-1)/.16)
            bend = (.0023 if not buzz else .0007)*t*t
            p += n*(.00055+bend*(.55 if icon else 1)) + down*(reach*tip) + sidestep*(sign*bend*.64)
            line.append(p);sides.append(sidestep)
            widths.append(width*(.90+.10*sin(pi*t))*(1-.96*t**2))
            k=(.51 if strand%5==0 and not buzz else .14)*t*t*t
            weights.append({"head":1-k,key:k})
        ribbon(line,sides,widths,weights,linework)
    linework.write(stage,"HairlineFibres",joints)

    if name == "Zuri":
        braided_pony(a,sample).write(stage,"Braids",joints)
    if swept_part and name != "Zuri":
        sweep_lines = Surface()
        for direction in (-1,1):
            for j in range(44):
                offset = rng.uniform(.044,.16)
                start = .37+.58*(j+rng.random())/44
                turn = (.38+.71*start)*rng.uniform(.74,1.16)
                width = rng.uniform(.0007,.0023)
                line=[]; sides=[]; widths=[]; weights=[]
                for t in np.linspace(0,1,13):
                    angle = part_angle+direction*(offset+turn*t**.79)
                    height = max(.17,start-(.30+.24*start)*t)+.014*sin(t*6+j)
                    p,n = sample(height,angle)
                    p += n*(.0008+.0031*sin(pi*t)**1.3)
                    line.append(p);sides.append(unit(np.cross([0,1,0],n)))
                    widths.append(width*(.29+.71*sin(t*pi)**.70)*(1-.73*t**2))
                    k=.38*t*t
                    weights.append({"head":1-k,crown_bone(angle):k})
                ribbon(line,sides,widths,weights,sweep_lines)
        sweep_lines.write(stage,"SweepFibres",joints)
    if name in ("Woman","Mara","Lina","Sylvie","Tessa"):
        # A few longer temple strands break away from the tied style.
        # The lengths and arcs vary so they do not read as a uniform fringe.
        for j in range(26):
            direction = (-1 if j%3 else 1) if part_angle>=0 else (1 if j%3 else -1)
            angle = direction*rng.uniform(.42,1.29)
            root,n=sample(rng.uniform(.83,.98),angle)
            side=unit(np.cross([0,1,0],n))
            down=unit(np.cross(side,n))
            if down[1]>0: down=-down
            reach = rng.uniform(.012,.040)*GROOM[name][0]/.183
            width = rng.uniform(.0007,.0019)
            line=[];sides=[];widths=[];weights=[]
            for t in np.linspace(0,1,12):
                p = root+n*(.001+.0065*sin(t*pi*.96))+down*(reach*t*t)
                p += side*(direction*(.017+.005*sin(j))*t)
                line.append(p);sides.append(side)
                widths.append(width*(1-.91*t*t))
                k=.69*t*t
                weights.append({"head":1-k,"groomLockL" if direction<0 else "groomLockR":k})
            ribbon(line,sides,widths,weights)
    # Denser, overlapping locks flow from the part or natural crown
    # direction. Their tips have groom weights and their roots stay on
    # the fitted scalp to avoid exposing skin during swings.
    if not buzz and name != "Zuri":
        for index in range(72):
            phi = -1.30 + 2.60 * (index + rng.uniform(.08,.92)) / 72
            signed = (1 if phi >= part_angle else -1) if tied or icon else hand
            root = rng.uniform(.23,.53)
            rise = rng.uniform(.003,.009) * (1.18 if coiled else 1)
            sweep = signed * rng.uniform(.15,.39)
            length_fraction = rng.uniform(.35,.51)
            width = rng.uniform(.0048,.0095)
            line, sides, widths, bones = [], [], [], []
            for t in np.linspace(0,1,13):
                heading = phi + sweep * (t - .5) + .030 * sin(8*t + index) * sin(pi*t)
                pos, normal = sample(min(.996, root + length_fraction*t), heading)
                arch = sin(pi*t)**1.12
                pos += normal * (.0010 + rise*arch)
                tangent = unit(np.cross([0,1,0],normal))
                line.append(pos); sides.append(tangent)
                widths.append(width * (.54 + .46*arch) * (1 - .89*t**3))
                k = .49*t*t
                bones.append({"head":1-k,crown_bone(heading):k})
            ribbon(line,sides,widths,bones)
            if index % 3 == 0:
                clumps.lock(line,sides,widths,bones,.18)
    for band in range(6):
        end = .20+.15*band
        count = round(23+54*end)
        for j in range(count):
            phi = 2*pi*(j+rng.uniform(-.35,.35))/count
            span = rng.uniform(.018,.038) if buzz else rng.uniform(.17,.36)
            finish = min(.993,end+rng.uniform(-.090,.065))
            # At the silhouette a few separated wisps cross the opaque edge.
            loose = band==5 and j%4==0 and not buzz
            width = rng.uniform(.004,.010) if not loose else rng.uniform(.0018,.0036)
            if buzz: width *= .28
            lift_out = rng.uniform(.0007,.0023) if length else rng.uniform(.0015,.0045)*min(1,lift/.012)
            line,across,widths,bones = [],[],[],[]
            for t in np.linspace(0,1,9):
                v = finish-span*(1-t)
                sweep = 1 if phi>part_angle else -1
                if name not in TIED:
                    sweep = hand
                heading = phi+sweep*(.29 if length else .44)*t+.068*sin(t*pi*2+j)*curl/.01
                pos,n = sample(v,heading)
                side = unit(np.cross([0,1,0],n))
                if coiled:
                    # Each tuft follows a short arc on its own tangent plane.
                    # Interleaving these arcs breaks up the outline at the crown.
                    phase = t*2.9*pi+j*2.40
                    tangent = unit(np.cross(side,n))
                    amp = (.002+.003*(1-v))*sin(pi*t*.91)
                    pos += side*(amp*cos(phase))+tangent*(amp*sin(phase))
                    pos += n*amp*(.72+.65*sin(phase))
                pos += n*(.0007+lift_out*sin(pi*t)+(.0025 if loose else 0)*t)
                if loose: pos += np.array([.003*sin(phi+j),-.008,.002*cos(phi)])*t**3
                line.append(pos); across.append(side)
                widths.append(width*(.65+.35*sin(pi*t))*(1-.90*t**3))
                movement=(.16 if buzz else .62)*t*t
                bones.append({"head":1-movement,crown_bone(heading):movement})
            ribbon(line,across,widths,bones)
            if not buzz and (not length or coiled) and j%2==0:
                clumps.lock(line,across,widths,bones,.20)
    # Longer guide locks make a swept fringe or an irregular curly outline.
    # The lower temple slips beneath the visor while the ends move in wind.
    for sign in (-1,1):
        for j in range(11 if length else (0 if buzz else 14)):
            angle = sign*(rng.uniform(.99,1.38) if length else rng.uniform(.05,1.52))
            v0 = rng.uniform(.82,.97)
            pos,n = sample(v0,angle)
            side = unit(np.cross([0,1,0],n))
            downward = unit(np.cross(side,n))
            if downward[1]>0: downward=-downward
            reach = rng.uniform(.025,.065) if length else rng.uniform(.012,.045)*min(1,lift/.015)
            width = rng.uniform(.0011,.0034) if length else rng.uniform(.003,.007)
            line=[]; sides=[]; widths=[]; bones=[]
            phase = rng.uniform(0,2*pi)
            for t in np.linspace(0,1,13):
                arc=sin(pi*t)
                sweep=sign*.004*arc if length else hand*.014*t
                pt=pos+n*(.001+.004*arc)+downward*reach*t
                pt+=side*(sweep+curl*.65*(sin(5*t+phase)-sin(phase))*t)
                if length: pt[2]+=.014*t*t
                line.append(pt);sides.append(side)
                widths.append(width*(.85+.15*arc)*(1-.94*t*t))
                k=.64*t*t
                bones.append({"head":1-k,"groomLockL" if sign<0 else "groomLockR":k})
            ribbon(line,sides,widths,bones)
    # Break the crown outline with small lifted locks. The tight crops get
    # shorter tips and the wavier cuts have separated, variable-height ends.
    for j in range(0 if buzz else 69):
        angle=rng.uniform(-pi,pi)
        start=rng.uniform(.15,.70)
        span=rng.uniform(.065,.21)
        high=rng.uniform(.002,.008)*(1 if length else min(1.4,lift/.017))
        phase=rng.uniform(0,2*pi)
        line=[];sides=[];widths=[];bones=[]
        for t in np.linspace(0,1,10):
            pos,n=sample(start+span*t,angle+hand*.19*t+curl*5*sin(5*t+phase))
            pos+=n*(.001+high*sin(pi*t*.84))
            side=unit(np.cross([0,1,0],n))
            line.append(pos);sides.append(side)
            widths.append((.0015 if length else .0045)*(1-.87*t))
            bones.append({"head":1-.57*t,crown_bone(angle):.57*t})
        ribbon(line,sides,widths,bones)
    if icon and not tied:
        icon_waves(stage, joints, sample, ribbon, clumps, a, part_angle, rng)
    elif name in LAYERS and (not tied or name in ("Sylvie","Lina")):
        drop, wave, cycles, temple = LAYERS[name]
        locks = Surface()
        if name not in ("Sylvie","Lina"):
            nape,_ = sample(.89,pi)
            a["tailBase"][:] = nape
            a["tailTip"][:] = nape + [0,-.52*drop,.12*drop]
        # Overlap two staggered rows from the fitted scalp. Vary adjacent
        # strands around a common wave so locks read together at court scale.
        for layer in range(2):
            count = 56 if length else 40
            for j in range(count):
                phi = temple+(2*pi-2*temple)*(j+.23*layer+rng.uniform(-.19,.19))/(count-1)
                root,n = sample(.84+.08*layer,phi)
                radial = unit(np.array([sin(phi),0,-cos(phi)]))
                across = unit(np.cross([0,1,0],radial))
                reach = drop*(.85+.15*cos(phi-pi))*rng.uniform(.84,1.10)*(1-.20*layer)
                phase = 3*phi+.6*layer+rng.uniform(-.28,.28)
                base = ("groomLockR" if sin(phi)>0 else "groomLockL") if cos(phi)>-.45 else "groomNape"
                line=[]; sides=[]; widths=[]; bones=[]
                for t in np.linspace(0,1,16):
                    bend = wave*(sin(2*pi*cycles*t+phase)-sin(phase))*t
                    # Sweep away from the cheeks and keep shoulder-length
                    # ends behind the swinging arm.
                    point = root + radial*(.005+(.013+.004*layer)*sin(pi*t)+bend*.80)
                    point += across*bend + np.array([0,-reach*t,.30*reach*t*t])
                    line.append(point); sides.append(across)
                    widths.append((.018 if length else .014)*(1-.97*t**2.8))
                    free=t*t*(3-2*t)
                    tip=.29*free*t if name in ("Etta","Bea","Faye","Emil") else 0
                    bones.append({"head":1-free,base:free-tip,"tailTip":tip})
                ribbon(line,sides,widths,bones,locks)
                if layer==0:
                    clumps.lock(line,sides,[w*.88 for w in widths],bones,.19)
        locks.write(stage,"LooseLayers",joints)
    if not icon and not buzz and name not in TIED:
        # Cover the bare forehead with swept, tapered fringe. Headwear tucks
        # this layer back while the side and nape locks stay visible.
        fringe=Surface()
        for j in range(30):
            phi = -1.13+2.26*(j+rng.random())/30
            long = name in ("Emil","Faye","Ilan","Ellis")
            sweep = (1 if phi>part_angle else -1) if name == "Faye" else hand
            reach = (.035 if long else .011)*rng.uniform(.38,1.1)*(.58+.42*abs(phi))
            width = rng.uniform(.006,.014)
            line=[]; sides=[]; widths=[]; bones=[]
            for t in np.linspace(0,1,14):
                arc = (.80 if long else .44)*sin(.50*pi*t)
                angle = phi-sweep*(1-t)*.42+sweep*arc
                pos,n=sample(.56+.44*min(1,t/.67),angle)
                end=max(0,(t-.67)/.33)
                lift = (.014 if long else .006)*sin(pi*t)
                pos+=n*(.002+lift)+np.array([sweep*.014*end,-reach*end,0])
                line.append(pos);sides.append(unit(np.cross([0,1,0],n)))
                widths.append(width*(1-.96*t**3))
                bones.append({"head":1-.62*t*t,crown_bone(angle):.62*t*t})
            ribbon(line,sides,widths,bones,fringe)
        fringe.write(stage,"LooseFringe",joints)
    if length and tied and name != "Zuri":
        # The tie sits on the occiput. A tapered volume supports a layered
        # mantle of loose ribbons, leaving a continuous silhouette in motion.
        tie_level, offset = {"Woman":(.68,.0),"Mara":(.57,-.23),"Lina":(.87,.15),
                              "Sylvie":(.54,.04),"Tessa":(.80,-.32),
                              "IconPlayer":(.48,-.035),"Faye":(.55,.11),
                              "Etta":(.65,.06),"Bea":(.69,-.14)}[name]
        tie,_ = sample(tie_level,pi+offset)
        tie += [hand*.008,.004+.23*(length-.18),.005]
        a["tailBase"][:] = tie
        def center(t):
            return tie + np.array([hand*(.028+curl)*t*t, .018*sin(pi*t)-length*t**1.18,
                                   .070*sin(pi*t*.70)+.032*t])
        a["tailTip"][:] = center(.58)
        pony_elastic(stage,center(.051),center(.07)-center(.035),.014,joints)
        def weights(t):
            k = np.clip((t-.28)/.65,0,1)
            tip = k*k*(3-2*k)
            return {"tailBase":1-tip,"tailTip":tip}
        def path(t,angle,phase):
            width = (.012+.010*sin(pi*t))*(1-.91*t**3)
            coil = curl*(.3+.7*t)*sin(9*t+phase)
            return center(t)+[width*cos(angle)+coil,.002*sin(angle+phase)*t,
                              .70*width*sin(angle)+curl*.6*cos(9*t+phase)*t]
        tail=Surface()
        rows=[]
        for t in np.linspace(0,1,20):
            row=[]
            for i in range(28):
                angle=2*pi*i/28
                row.append((path(t,angle,0),unit(np.array([cos(angle),.10,sin(angle)])),
                            (i/28,t),weights(t)))
            rows.append(row)
        tail.rings(rows);tail.write(stage,"PonyCore",joints)
        for j in range(74):
            angle=2*pi*j/74;phase=rng.uniform(0,2*pi)
            reach=rng.uniform(.70,1.16); width=rng.uniform(.0014,.0085)
            line=[]; sides=[]; widths=[]; bones=[]
            for t in np.linspace(0,1,15):
                v=t*reach; phi=angle+.25*sin(6*t+phase)
                pos=path(min(1,v),phi,phase)
                pos[1]-=length*max(0,v-1)
                pos+=np.array([cos(phi),0,sin(phi)])*(.0015+curl*sin(pi*t)**2)
                line.append(pos);sides.append(np.array([-sin(phi),0,cos(phi)]))
                widths.append(width*(.85+.15*sin(pi*t))*(1-.92*t**3));bones.append(weights(v))
            ribbon(line,sides,widths,bones)
    if clumps.faces:
        clumps.write(stage,"LockBody",joints)
    cards.write(stage,"GroomStrands",joints)



def fit_headband(stage,anchors,with_layers=False):
    """Pull each ring around the groom at its own height and azimuth."""
    band=UsdGeom.Mesh.Get(stage,"/Athlete/Headband")
    def shell_triangles(name):
        shell=UsdGeom.Mesh.Get(stage,"/Athlete/"+name)
        points=np.asarray(shell.GetPointsAttr().Get())
        return points[np.asarray(shell.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)]
    triangles=shell_triangles("GroomBase")
    if with_layers:
        # The visor hides the fringe, but must clear the upper side locks
        # and their volume, especially where they pass each temple.
        triangles=np.concatenate((triangles,shell_triangles("LockBody"),shell_triangles("LooseLayers")))
        y=np.asarray(band.GetPointsAttr().Get())[:,1]
        triangles=triangles[(triangles[:,:,1].min(1)<=y.max())&(triangles[:,:,1].max(1)>=y.min())]
    start=triangles[:,0]
    edge=triangles[:,1]-start;other=triangles[:,2]-start
    pts=np.array(band.GetPointsAttr().Get())
    normals=np.array(band.GetNormalsAttr().Get())
    for i,point in enumerate(pts):
        source=np.array([0.,point[1],anchors["head"][2]+.004])
        ray=unit(point-source)
        cross=np.cross(ray,other)
        det=np.einsum("ij,ij->i",edge,cross)
        inv=np.divide(1,det,out=np.zeros_like(det),where=abs(det)>1e-10)
        offset=source-start
        u=np.einsum("ij,ij->i",offset,cross)*inv
        q=np.cross(offset,edge)
        v=(q@ray)*inv
        depth=np.einsum("ij,ij->i",other,q)*inv
        hits=(u>=0)&(v>=0)&(u+v<=1)&(depth>.045)&(depth<.16)
        if hits.any():
            # Fabric sits over the cap with a few millimetres for its
            # short overlying strands. Flyaways and the pony exit freely.
            distance=max(np.linalg.norm(point-source),float(depth[hits].max())+(.0065 if with_layers else .0045))
            pts[i]=source+ray*distance
            normals[i]=unit(ray*.9+normals[i]*.1)
    band.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(pts.astype('f')))
    band.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normals.astype('f')))
    band.GetExtentAttr().Set([Gf.Vec3f(*pts.min(axis=0).tolist()),Gf.Vec3f(*pts.max(axis=0).tolist())])


def pony_elastic(stage,center,tangent,width,joints):
    axis=unit(tangent)
    across=unit(np.cross(axis,[0,1,0]))
    vertical=unit(np.cross(axis,across))
    band=Surface()
    loop=[center+width*cos(phi)*across+.89*width*sin(phi)*vertical for phi in np.linspace(0,2*pi,31)]
    band.tube(loop,[.0025]*len(loop),[{"tailBase":1}]*len(loop),8)
    band.write(stage,"PonyElastic",joints)


def visor_brim(stage,joints):
    band=UsdGeom.Mesh.Get(stage,"/Athlete/Headband")
    p=np.asarray(band.GetPointsAttr().Get())
    # Follow the fitted band itself, including its different temple and
    # forehead radii. Its horizontal texture coordinate identifies each ray.
    st=np.asarray(UsdGeom.PrimvarsAPI(band).GetPrimvar("st").Get())
    columns=np.unique(np.round(st[:,0],5))
    seam=np.array([p[np.isclose(st[:,0],u,atol=1e-5)].mean(0) for u in columns])
    turns=columns*2*pi
    brim=Surface(); rows=[]
    # A continuous rounded rim with a cloth-covered underside. Ends meet
    # the band at the temples and the centre bows over the bridge.
    for phi in np.linspace(-1.36,1.36,49):
        row=[]
        span=(cos(phi)-cos(1.39))/(1-cos(1.39))
        root=np.array([np.interp(phi,turns,seam[:,i],period=2*pi) for i in range(3)])
        for v,under in [(0,0),(.42,0),(.85,0),(1,.0006),(1,.0027),(.82,.0031),(0,.0031)]:
            x=root[0]*(1+.14*v)
            z=root[2]-(.066*span+.002)*v
            h=root[1]-.004-.009*v*v-.008*(sin(phi)**2)*v-under
            n=unit(np.array([.12*sin(phi),1 if under<.002 else -1,-.13*v]))
            row.append((np.array([x,h,z]),n,((phi+1.36)/2.72,v),{"head":1}))
        rows.append(row)
    brim.rings(rows,False)
    stage.RemovePrim("/Athlete/Visor")
    brim.write(stage,"Visor",joints)


def polo_placket(stage,anchors,joints):
    mesh=UsdGeom.Mesh.Get(stage,"/Athlete/Shirt")
    points=np.asarray(mesh.GetPointsAttr().Get())
    tri=np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
    near=points[tri]
    front=(near[:,:,2].mean(1)<anchors["neck"][2]) & (abs(near[:,:,0].mean(1))<.065)
    near=near[front]
    high=near[abs(near[:,:,0]).min(1)<.012][:,:,1].max()
    def front_z(x,y):
        ab=near[:,1,:2]-near[:,0,:2]; ac=near[:,2,:2]-near[:,0,:2]
        dx=x-near[:,0,0]; dy=y-near[:,0,1]
        det=ab[:,0]*ac[:,1]-ac[:,0]*ab[:,1]
        inv=np.divide(1,det,out=np.zeros_like(det),where=abs(det)>1e-10)
        b=(dx*ac[:,1]-dy*ac[:,0])*inv;c=(ab[:,0]*dy-ab[:,1]*dx)*inv
        hit=(b>=0)&(c>=0)&(b+c<=1)&(inv!=0)
        if hit.any():
            return np.min((near[:,0,2]+b*(near[:,1,2]-near[:,0,2])+c*(near[:,2,2]-near[:,0,2]))[hit])
        # At the very top the shirt may have a narrow centre notch.
        p=near.reshape(-1,3); k=np.argmin((p[:,0]-x)**2+(p[:,1]-y)**2)
        return p[k,2]
    seam=Surface();rows=[]
    def point(x,y,offset):
        return np.array([x,y,front_z(x,y)-offset])
    for t in np.linspace(0,1,13):
        y=high-.010-.054*t;row=[]
        for u in (0,.14,.86,1):
            x=(u-.5)*.014
            row.append((point(x,y,.0012+.0006*sin(pi*u)),[0,0,-1],(u,t),{"chest":1}))
        rows.append(row)
    seam.rings(rows,False);seam.write(stage,"Placket",joints)
    buttons=Surface()
    for drop in (.024,.044):
        y=high-drop
        pts=[point(0,y,.0016),point(0,y,.0032)]
        buttons.tube(pts,[.0022,.0020],[{"chest":1}]*2,10)
        # Close the top so the button is visible head-on.
        rows=[]
        for radius in (.0020,.00005):
            rows.append([(pts[-1]+[radius*cos(phi),radius*sin(phi),-.0002],[0,0,-1],(.5,.5),{"chest":1})
                         for phi in np.arange(10)*2*pi/10])
        buttons.rings(rows)
    buttons.write(stage,"PoloButtons",joints)


def spectacles(a):
    frame=Surface()
    for side in ('L','R'):
        sign=1 if side=='R' else -1
        center=a['eye'+side]+np.array([0,.001,-.030])
        points=[]
        for theta in np.linspace(0,2*pi,39):
            x=.0285*cos(theta)
            points.append(center+[x,.018*sin(theta),.15*x*sign])
        frame.tube(points,[.0019]*len(points),[{'head':1}]*len(points),6)
        temple=[center+[.0275*sign,.004,.005],center+[.042*sign,.002,.036],
                center+[.048*sign,-.002,.086],center+[.050*sign,-.015,.102]]
        frame.tube(temple,[.002,.002,.002,.001], [{'head':1}]*4)
    middle=(a['eyeL']+a['eyeR'])/2
    bridge=[middle+[v,.004+.003*cos(v*85),-.033] for v in np.linspace(-.012,.012,8)]
    frame.tube(bridge,[.0018]*8,[{'head':1}]*8)
    return frame


GROOM_MESHES = (
    "GroomBase", "GroomStrands", "HairlineFibres", "SweepFibres", "LockBody", "LooseLayers",
    "LooseFringe", "Braids", "PonyCore", "PonyElastic", "Knot", "HairTie",
)


def refresh_hair(stage, name):
    """Fit the hair and headwear directly to a finished athlete's scalp."""
    rig = UsdSkel.Skeleton.Get(stage, "/Athlete/Rig")
    paths = list(rig.GetJointsAttr().Get())
    bind = np.array(rig.GetBindTransformsAttr().Get())
    tags = [str(path).rsplit("/",1)[-1] for path in paths]
    anchors = dict(zip(tags, bind[:,3,:3]))
    joints = {name:i for i,name in enumerate(tags)}
    skull = [UsdGeom.Mesh.Get(stage, "/Athlete/"+mesh) for mesh in ("Skin","HairRoots","TankSkin")]
    scalp = max(np.asarray(mesh.GetPointsAttr().Get())[:,1].max() for mesh in skull if mesh)

    for part in GROOM_MESHES + ("Hair","Waves"):
        stage.RemovePrim("/Athlete/"+part)
        stage.RemovePrim("/Athlete/Looks/"+part)

    groom_guides(stage, joints)
    court_groom(stage, name, anchors, scalp, joints)
    fit_headband(stage,anchors,with_layers=name=="IconPlayer" and name not in TIED)
    visor_brim(stage,joints)

    rest = list(rig.GetRestTransformsAttr().Get())
    matrices = list(rig.GetBindTransformsAttr().Get())
    for tag in ("tailBase","tailTip"):
        i = joints[tag]
        change = Gf.Matrix4d(matrices[i])
        change.SetTranslateOnly(Gf.Vec3d(*anchors[tag]))
        matrices[i] = change
        parent = str(paths[i]).rpartition("/")[0]
        rest[i] = change * matrices[paths.index(parent)].GetInverse()
    rig.GetBindTransformsAttr().Set(Vt.Matrix4dArray(matrices))
    rig.GetRestTransformsAttr().Set(Vt.Matrix4dArray(rest))


def author(stage,name,anchors,joint_index):
    folded_collar(stage,anchors,joint_index)
    polo_placket(stage,anchors,joint_index)
    if name == "Bea":
        spectacles(anchors).write(stage,"SportsFrames",joint_index)


def main():
    from argparse import ArgumentParser
    from pathlib import Path
    from tempfile import TemporaryDirectory
    from zipfile import ZipFile
    from pxr import Usd, UsdUtils

    parser = ArgumentParser(description="Refresh hair on fitted SwipeTennis assets.")
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("avatars", nargs="*", metavar="AVATAR")
    args = parser.parse_args()
    if args.source.resolve() == args.output.resolve():
        parser.error("Use separate source and output directories.")
    if any(name not in GROOM for name in args.avatars):
        parser.error("Unrecognized roster avatar.")
    args.output.mkdir(parents=True,exist_ok=True)
    for name in args.avatars or GROOM:
        asset = f"Court{name}.usdz"
        source = Usd.Stage.Open(str(args.source/asset))
        with TemporaryDirectory() as folder:
            archived = Path(folder)/asset
            path = Path(folder)/"athlete.usdc"
            source.Flatten().Export(str(path))
            stage = Usd.Stage.Open(str(path))
            refresh_hair(stage,name)
            stage.GetRootLayer().Save()
            if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(path)),str(archived)):
                raise RuntimeError(f"Unable to package {asset}")
            with ZipFile(archived) as contents:
                assert contents.testzip() is None
            (args.output/asset).write_bytes(archived.read_bytes())
            print(asset,flush=True)


if __name__ == "__main__":
    main()
