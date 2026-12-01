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
        for name in ('Skin', 'HairRoots'):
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
        fan=.012+.018*tip+.006*(1-cos(angle))
        row=[]
        # The turn of cloth is 8 mm high. The pointed ends of the folded
        # collar lie on the chest with the same moving seam as the polo.
        for u,(width,rise) in enumerate([(-.002,.001),(-.002,.009),(.003,.010),(fan,.002-.021*tip)]):
            row.append((seam+outward*width+[0,rise,0],unit(outward*.35+[0,.75,0]),
                        (angle/(2*pi),u/3),bones))
        rows.append(row)
    stage.RemovePrim('/Athlete/Collar');stage.RemovePrim('/Athlete/CollarEdge')
    collar=Surface();collar.rings(rows,False);collar.write(stage,'Collar',joint_index)


def braided_pony(a,scalp,skull):
    surface=Surface();eye=a['eyeR'][1];center=a['head'][2]+.003
    # Narrow raised rows follow the curvature of the skull and converge
    # at the gathering point behind the crown.
    for j in range(-8,9):
        track=[];radii=[]
        for t in np.linspace(0,1,33):
            u=j/9*(.97-.70*max(0,(t-.62)/.38)); angle=.57+2.10*t+.035*abs(j/8)
            h=sqrt(1-u*u)
            point=np.array([.085*u,eye+.005+(scalp-eye+.002)*h*sin(angle),center-.108*h*cos(angle)])
            base,normal=skull.sample(point)
            radius=(.0019+.0016*sin(pi*t)**.48)*min(1,.18+11*t)*(1+.12*sin(t*66*pi+j))
            track.append(base+normal*radius*.38)
            radii.append(radius)
        surface.tube(track,radii,[{'crown':1}]*len(track))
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


def cropped_curls(a,scalp):
    surface=Surface();locks=Surface();eye=a['eyeR'][1];cz=a['head'][2]+.007
    cy=eye+.009;ry=scalp-cy+.025
    def patch(angle,u):
        around=abs((angle+pi)%(2*pi)-pi)
        border=np.interp(around,[0,.6,1.02,1.28,1.53,1.85,2.25,pi],
                         [.053,.063,.024,-.016,.012,-.006,-.045,-.061])+eye
        theta=max(.003,1-u)*np.arccos(np.clip((border-cy)/ry,-1,1))
        sn=sin(theta)
        normal=unit(np.array([sin(angle)*sn,cos(theta),-cos(angle)*sn]))
        volume=.0028*(sin(18*angle+7*theta)+.57*cos(13*angle-19*theta))*sn
        return np.array([.092*sin(angle)*sn,cy+ry*cos(theta),cz-.121*cos(angle)*sn])+normal*volume,normal
    rows=[]
    for u in np.linspace(0,1,20):
        ring=[]
        for j in range(70):
            angle=2*pi*j/70
            pos,n=patch(angle,u)
            ring.append((pos,n,(j/70,u),{'crown':.68,'head':.32}))
        rows.append(ring)
    surface.rings(rows)
    rng=np.random.default_rng(916)
    for band in range(17):
        u=(band+.28)/17
        for j in range(max(5,round(70*(1-u*.78)))):
            count=max(5,round(70*(1-u*.78)))
            angle=2*pi*(j+.5*(band%2)+rng.uniform(-.25,.25))/count
            pos,n=patch(angle,u+rng.uniform(-.017,.017))
            across=unit(np.cross([0,1.,0],n));down=unit(np.cross(across,n))
            points=[];radii=[]
            start=rng.random()*2*pi;length=rng.uniform(.009,.021)
            twist=rng.uniform(2.6,5.2);width=rng.uniform(.0024,.0052)
            tilt=rng.uniform(-1.2,1.2);side=across*cos(tilt)+down*sin(tilt)
            run=unit(np.cross(n,side))
            for t in np.linspace(0,1,15):
                spin=start+twist*pi*t
                points.append(pos+n*(.002+.0032*sin(spin))+
                    side*(width*cos(spin)+.0011*sin(2*spin))+run*length*t)
                radii.append((.0010+.00045*sin(pi*t))*(1-.58*t))
            locks.tube(points,radii,[{'crown':.76,'head':.24}]*len(points),4)
    return surface,locks


def layered_flow(a,scalp,skull):
    """A parted crown, solid underlayer and individually weighted ends."""
    eye=a['eyeR'][1];cz=skull.center[2]
    def line(phi,t):
        az=abs((phi+pi)%(2*pi)-pi)
        # Short front locks part at the left brow and sweep past each temple.
        part=np.exp(-((phi+.25+pi)%(2*pi)-pi)**2/.033)
        border=np.interp(az,[0,.50,.75,1.0,1.34,1.68,2.15,pi],
                          [.057,.061,.046,.021,.005,-.013,-.030,-.044])
        drop=np.interp(az,[0,.55,.78,1.05,1.38,1.76,2.35,pi],
                        [.0,.004,.016,.048,.084,.090,.103,.111])
        ang=phi+.13*sin(pi*t)*sin(phi+.23)+.045*sin(phi*6+4*t)*t*t
        sense=np.array([sin(ang),0,-cos(ang)])
        end=np.arccos(np.clip((eye+border-skull.center[1])/(scalp-skull.center[1]),-.97,.97))
        tip=.73 if drop>.025 else .94
        v=min(1,t/tip)
        theta=.006+end*v
        candidate=skull.center+sense*.106*sin(theta)+[0,(scalp-skull.center[1])*cos(theta),0]
        base,n=skull.sample(candidate)
        extension=max(0,(t-tip)/(1-tip))
        lift=(.007+.004*sin(phi*10+6*t)*sin(theta)**2+.002*sin(phi*19-3*t))*min(1,.42+3*v)
        lift+=.010*(1-part)*sin(pi*v*.84)
        base=base+n*lift
        base+=sense*(.005*extension+.009*sin(pi*extension)) + [0,-drop*extension,0]
        base[2]+=.012*extension*max(0,.6-cos(phi))
        base[1]+=(.003*sin(phi*9)+.002*sin(phi*15))*t**3
        return base,n,extension
    shell=Surface();rings=[]
    for t in np.linspace(.005,1,31):
        row=[]
        for i in range(101):
            phi=2*pi*i/100
            pt,n,ext=line(phi,t);w=.46*ext*ext
            row.append((pt,n,(i/100,1-t),{'head':1-w,'tailTip':w}))
        rings.append(row)
    shell.rings(rings,False)
    locks=Surface()
    for i in range(55):
        phi=2*pi*i/55;phase=2.397*i
        rows=[]
        for t in np.linspace(.17,1,21):
            row=[]
            for v in (0,.5,1):
                angle=phi+(v-.5)*.162*(1-.75*t**4)+.027*sin(6*t+phase)*t
                pt,n,extension=line(angle,t)
                pt+=n*(.0005+.0031*sin(pi*v)*sin(pi*t*.90))
                pt[1]-=(.007+.006*sin(phase))*extension**3
                w=.52*extension*extension
                row.append((pt,n,(v,1-t),{'head':1-w,'tailTip':w}))
            rows.append(row)
        locks.rings(rows,False)
    return shell,locks


def tapered_sweep(a,scalp,skull,name):
    """A fitted hairline, drawn-in temples and directional ridges at the part."""
    crown,fringe,part,hand = {
        'Ilan':(.022,.020,-.50,1), 'Remy':(.013,.010,.77,-1),
        'Anton':(.011,.008,-.72,1), 'Ellis':(.021,.015,.51,-1)
    }[name]
    eye=a['eyeR'][1]
    shell=Surface(); rings=[]
    for t in np.linspace(0,1,33):
        row=[]
        for i in range(101):
            angle=2*pi*i/100
            signed=(angle+pi)%(2*pi)-pi
            az=abs(signed)
            edge=np.interp(az,[0,.47,.74,1.02,1.23,1.45,1.64,1.90,2.23,2.7,pi],
                          [.050,.057,.058,.046,.003,-.010,.020,.003,-.038,-.063,-.070])
            edge+=.0023*cos(11*angle)+.001*sin(28*angle)
            theta=np.arccos(np.clip((eye+edge-skull.center[1])/(scalp-skull.center[1]),-.99,.99))*(1-.997*t)
            phi=angle+hand*(.33*sin(pi*t)*np.exp(-(az/1.85)**2)+.093*t)
            nominal=skull.center+np.array([.089*sin(theta)*sin(phi),
                (scalp-skull.center[1])*cos(theta),-.112*sin(theta)*cos(phi)])
            point,n=skull.sample(nominal)
            distance=(signed-part+.28*hand*t+pi)%(2*pi)-pi
            channel=np.exp(-(distance/.088)**2)*(1-t**4)
            front=np.exp(-((signed+hand*.1)/1.25)**2)
            clump=.0017*(sin(angle*16+4*t)+.46*sin(angle*28-7*t))
            thickness=.0007+min(1,t*8)*(crown*(.30+.68*t)+fringe*front*sin(pi*t)**.8+clump*(1-t))
            thickness*=1-.58*channel
            bend=.006*hand*front*sin(pi*t)*min(1,t*11)
            pt=point+n*thickness+[bend,0,.0012*t]
            row.append((pt,n,(i/100,1-t),{'crown':.72,'head':.28}))
        rings.append(row)
    shell.rings(rings,False)
    return shell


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


def author(stage,name,anchors,scalp,joint_index):
    folded_collar(stage,anchors,joint_index)
    if name=='Zuri':
        stage.RemovePrim('/Athlete/Hair')
        braided_pony(anchors,scalp,Scalp(stage,anchors)).write(stage,'Braids',joint_index)
    elif name=='Etta':
        stage.RemovePrim('/Athlete/Hair');stage.RemovePrim('/Athlete/Waves')
        base,locks=cropped_curls(anchors,scalp)
        base.write(stage,'CurlUndercoat',joint_index);locks.write(stage,'CroppedCurls',joint_index)
    elif name=='Emil':
        stage.RemovePrim('/Athlete/Hair')
        base,locks=layered_flow(anchors,scalp,Scalp(stage,anchors))
        base.write(stage,'FeatheredBase',joint_index);locks.write(stage,'FeatheredLocks',joint_index)
    elif name in ('Ilan','Remy','Anton','Ellis'):
        stage.RemovePrim('/Athlete/Hair')
        tapered_sweep(anchors,scalp,Scalp(stage,anchors),name).write(stage,'SideSweep',joint_index)
    elif name=='Bea':
        spectacles(anchors).write(stage,'SportsFrames',joint_index)
