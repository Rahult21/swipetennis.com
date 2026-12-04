"""Re-fit the build 144 Raul mesh. Pass original and output USDZ paths.
Requires numpy and usd-core. Preserve the portrait, align leg UVs and add support-hand articulation.
"""
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile
import sys
import numpy as np
from pxr import Gf, Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt


def smooth(a, b, v):
    t = np.clip((v-a)/(b-a), 0, 1)
    return t*t*(3-2*t)


# Cross sections in millimetres. Calf dimensions come from Tomas and Ilan,
# sampled between ankle and knee and scaled to Raul's shin length. Carry
# most of the added volume behind the tibia and retain Raul's patella.
_LEG_PROFILE = np.array([
    # height, half width, front, back
    [190,30,36,-26], [225,36,37,-41], [250,42,38,-51],
    [275,48,39,-61], [295,53,41,-71], [316,57,42,-77],
    [338,60,43,-83], [360,62,45,-88], [381,62,47,-89],
    [402,61,47,-90], [423,60,46,-89], [445,57,50,-88],
    [466,56,53,-82], [488,53,59,-72], [509,52,68,-59],
    [523,53,78,-47], [541,54,77,-46], [562,56,76,-53],
    [600,64,80,-65], [650,72,86,-78], [700,76,88,-85], [755,78,90,-90],
],dtype=float)/1000
_LEG_HEIGHTS = _LEG_PROFILE[:,0]
_LEG_SLOPES = np.gradient(_LEG_PROFILE[:,1:], _LEG_HEIGHTS, axis=0)


def leg_section(height):
    i = np.clip(np.searchsorted(_LEG_HEIGHTS,height)-1,0,len(_LEG_HEIGHTS)-2)
    h = _LEG_HEIGHTS[i+1]-_LEG_HEIGHTS[i]
    t = np.clip((height-_LEG_HEIGHTS[i])/h,0,1)
    return (_LEG_PROFILE[i,1:]*(1-t)**2*(1+2*t) + _LEG_PROFILE[i+1,1:]*t*t*(3-2*t)
            + h*t*(1-t)*((1-t)*_LEG_SLOPES[i]-t*_LEG_SLOPES[i+1]))


def finish(mesh, name):
    points = np.array(mesh.GetPointsAttr().Get(), dtype=float)
    skin = UsdSkel.BindingAPI(mesh.GetPrim())
    if name == "Legs":
        # Give each shin the same clean strip of skin grain, following the
        # leg rather than projecting the source photo's cast shadow.
        st = mesh.GetPrim().GetAttribute("primvars:st")
        uv = np.array(st.Get()).reshape(-1,36,2)
        assert len(uv) == 98
        for tex, ring in zip(uv,points.reshape(-1,36,3)):
            dx = ring[:,0]-ring[:,0].mean()
            row = (1-tex[:,1])*3584
            tex[:,0] = (372-.075*(row-3075) + 19*dx/np.max(abs(dx)))/1536
        st.Set(Vt.Vec2fArray.FromNumpy(uv.reshape(-1,2)))
        # Fit the tour calf measurements to Raul's bind joints.
        for ring in points.reshape(-1, 36, 3):
            x, y, z = ring.mean(0)
            if y <= _LEG_HEIGHTS[0] or y >= .81:
                continue
            side = 1 if x>0 else -1
            ankle, knee, hip = (.2044,.152,.0733) if side>0 else (-.1945,-.139,-.1087)
            axis = np.interp(y,[.09,.52,.93],[ankle,knee,hip])
            # Ease over the joint and into the existing thigh below the hem.
            centre = axis + side*.0035*smooth(.45,.52,y)*(1-smooth(.52,.59,y))
            centre += (x-centre)*smooth(.54,.69,y)
            width, front, back = leg_section(y)
            dx = (ring[:,0]-x)/np.max(abs(ring[:,0]-x))
            dz = (ring[:,2]-z)/np.max(abs(ring[:,2]-z))
            # A shallow tibial crest runs down from the kneecap. The
            # inner calf and outer quad sit at different heights.
            crest = np.exp(-((dx+side*.16)/.35)**2)*np.maximum(dz,0)
            relief = .0044*crest*smooth(.265,.355,y)*(1-smooth(.455,.51,y))
            relief += .0055*np.exp(-((y-.52)/.028)**2)*np.maximum(dz,0)**4
            relief += .006*np.exp(-((y-.592)/.052)**2)*np.maximum(dz,0)*np.maximum(-side*dx,0)
            # Keep muscle along the back and inner edge of the upper calf.
            relief -= .004*np.exp(-((y-.403)/.070)**2)*np.maximum(-dz,0)*np.maximum(-side*dx,0)
            mix = smooth(.19,.24,y)*(1-smooth(.655,.718,y))
            ring[:,0] += mix*(centre+width*dx-ring[:,0])
            ring[:,2] += mix*((front+back+(front-back)*dz)/2+relief-ring[:,2])
            ease = smooth(.63, .72, y)*(1-smooth(.76, .81, y))
            ring[:, 0] -= (ring[:, 0]-x)*.095*ease
            ring[:, 2] -= (ring[:, 2]-z)*.065*ease
    elif name in {"Socks", "SockStripe"}:
        # Fit a continuous sock tube to the ankle and shin. Fade the foot
        # weight out over the ankle so the cuff follows the calf when it bends.
        indices = np.array(skin.GetJointIndicesPrimvar().Get()).reshape(-1,4)
        weights = np.array(skin.GetJointWeightsPrimvar().Get()).reshape(-1,4)
        for i, ring in enumerate(points.reshape(-1,36,3)):
            x, y, z = ring.mean(0)
            ankle, knee, foot_joint = (.2044,.152,20) if x>0 else (-.1945,-.139,12)
            along = max(0,y-.09)/.43
            centre = ankle+(knee-ankle)*along
            cuff = smooth(.205,.237,y)
            margin = .0055 if name == "Socks" else .0070
            width, front, back = leg_section(y)
            dx = ring[:,0]-x
            dz = ring[:,2]-z
            ankle_x = dx*(.93-.035*np.exp(-((y-.118)/.044)**2))
            ankle_z = .010-.011*smooth(.09,.265,y)+dz*.93
            cuff_x = dx/np.max(abs(dx))*(width+margin)
            cuff_z = (front+back)/2 + dz/np.max(abs(dz))*((front-back)/2+margin)
            ring[:,0] = centre+ankle_x*(1-cuff)+cuff_x*cuff
            ring[:,2] = ankle_z*(1-cuff)+cuff_z*cuff
            band = slice(i*36,(i+1)*36)
            shin_weight = smooth(.080,.148,y)
            indices[band] = [foot_joint,foot_joint-1,0,0]
            weights[band] = [1-shin_weight,shin_weight,0,0]
        skin.GetJointIndicesPrimvar().Set(Vt.IntArray.FromNumpy(indices.flatten()))
        skin.GetJointWeightsPrimvar().Set(Vt.FloatArray.FromNumpy(weights.flatten()))
    elif name in {"Jersey", "Crew", "ShoulderPiping"}:
        # A curved crew neckline follows the shoulders. Keep all three
        # layers on one surface as the chest moves.
        x,y,z = points.T
        y -= .008*smooth(1.47,1.53,y)*(1-smooth(.006,.114,abs(x)))*smooth(-.012,.060,z)
    elif name == "Head":
        # Round the mandibular angle into the neck without moving the
        # front of the chin, mouth or upper face.
        x,y,z = points.T
        lower = (1-smooth(1.615,1.66,y))*(1-smooth(.046,.102,z))
        x *= 1-.075*lower
        y -= .005*lower
    elif name == "Neck":
        # Broaden the base over the trapezius and carry the side of the
        # neck up behind the jaw, with the throat just below the chin.
        for ring in points.reshape(-1, 72, 3):
            x, y, z = ring.mean(0)
            base = 1-smooth(1.502,1.564,y)
            jaw = smooth(1.563,1.621,y)
            radius = .057 + .039*base + .005*jaw
            mix = smooth(1.49,1.527,y)
            ring[:,0] *= 1+mix*(radius/np.max(abs(ring[:,0]))-1)
            ring[:,2] += mix*(.006*smooth(1.531,1.56,y) + .009*jaw)
            ring[:,2] += .004*mix*(1-jaw)*np.exp(-((abs(ring[:,0])-.033)/.012)**2)*smooth(.01,.038,ring[:,2])
    else:
        x, y, z = points.T
        indices = np.array(skin.GetJointIndicesPrimvar().Get()).reshape(-1, 4)
        weights = np.array(skin.GetJointWeightsPrimvar().Get()).reshape(-1, 4)
        side = np.where(indices[:, 1] == 22, -1, 1)
        # Match the fabric's leg blend to the skinned thigh under it.
        # The old saddle jumped from 100% hip to 100% thigh at the inseam.
        swing = 1-smooth(.735, .965, y)
        mix = 1-smooth(.79, .946, y)
        weights[:, 1] += mix*(swing-weights[:, 1])
        weights[:, 0] = 1-weights[:, 1]
        skin.GetJointWeightsPrimvar().Set(Vt.FloatArray.FromNumpy(weights.flatten()))
        if name == "ShortsTrim":
            x -= side*.013*smooth(.135, .214, abs(x+.012))*mix
        if name == "Shorts":
            inner = 1-smooth(.018, .105, abs(x+.012))
            x -= side*.010*inner*(1-smooth(.80, .88, y))
            # Recess the outer flare and soften the pinched fold at the crotch.
            x -= side*.013*smooth(.135, .214, abs(x+.012))*mix
            z += .006*inner*np.tanh(z/.036)*(1-smooth(.82, .91, y))
            z *= 1+.035*inner*mix
        # Taper both the piping and the cloth around the moving thigh.
        # A shallow turn-under gives the leg opening a visible finished edge.
        center = np.where(side < 0,-.119,.096)
        ease = 1-smooth(.716,.835,y)
        x -= .14*(x-center)*ease*smooth(.035,.130,abs(x+.012))
        z -= .153*(z-.004)*ease
        if name == "Shorts":
            assert len(points) == 2*36*64
            for tube in points.reshape(2,36,64,3):
                # The first six courses used to collapse onto one plane.
                # Keep their spacing ordered even at the inside seam.
                # Carry the inside facing under the thigh. This closes the
                # crescent of visible background at full knee lift.
                for r,(height,turn) in enumerate([(.728,.36),(.722,.21),(.713,.073),
                                                   (.709,.030),(.708,.006),(.710,0),(.713,0)]):
                    band = tube[r]
                    band[:,1] = height + .10*(band[:,1]-band[:,1].mean())
                    band[:,0] -= (band[:,0]-band[:,0].mean())*turn
                    band[:,2] -= (band[:,2]-band[:,2].mean())*turn
        else:
            y[:] = np.maximum(.711,y)
    faces = np.array(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)
    a, b, c = points[faces].transpose(1, 0, 2)
    normals = np.zeros_like(points)
    face = np.cross(b-a, c-a)
    for col in faces.T:
        np.add.at(normals, col, face)
    old = np.array(mesh.GetNormalsAttr().Get())
    lengths = np.linalg.norm(normals, axis=1)
    valid = lengths > 1e-10
    normals[valid] /= lengths[valid, None]
    normals[~valid] = old[~valid]
    normals[(normals*old).sum(axis=1) < 0] *= -1
    assert np.isfinite(points).all() and np.isfinite(normals).all()
    mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(points.astype('f')))
    mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normals.astype('f')))
    mesh.GetExtentAttr().Set([Gf.Vec3f(*points.min(0)), Gf.Vec3f(*points.max(0))])


def support_hand(stage):
    """Bind three knuckles per finger and a separate opposing thumb.
    All joints are in the rig root frame, like the existing wrist bones.
    """
    rig = next(UsdSkel.Skeleton(p) for p in stage.Traverse() if p.IsA(UsdSkel.Skeleton))
    joints = list(rig.GetJointsAttr().Get())
    assert len(joints) == 25 and joints[17] == 'root/handL'
    extra = []
    for prim in stage.Traverse():
        part = prim.GetName().split('_')[0]
        if not prim.IsA(UsdGeom.Mesh) or part not in ('Fingers', 'Thumbs'):
            continue
        mesh = UsdGeom.Mesh(prim)
        skin = UsdSkel.BindingAPI(prim)
        points = np.array(mesh.GetPointsAttr().Get())
        idx = np.array(skin.GetJointIndicesPrimvar().Get()).reshape(-1, 4)
        weights = np.array(skin.GetJointWeightsPrimvar().Get()).reshape(-1, 4)
        assert (idx[len(points)//2:, 0] == 17).all()
        if part == 'Fingers':
            for digit, rings in enumerate(points[680:].reshape(4,17,10,3)):
                # Seat the proximal knuckles under the palm surface. The original
                # outer two finger roots ended outside the palm on a relaxed hand.
                base = rings[0].mean(0)
                ease = 1-smooth(0,8,np.arange(len(rings)))
                rings[:, :, 0] += ease[:,None]*(.276-base[0])*.40
                rings[:, :, 2] += ease[:,None]*(.052-base[2])*.26
                previous = 17
                for joint, (start,end) in enumerate([(0,5), (5,10), (10,17)]):
                    current = len(joints)
                    joints.append(f'root/curl{digit}{joint}')
                    extra.append(rings[start].mean(0))
                    for ring in range(start,end):
                        offset = 680 + digit*170 + ring*10
                        span = slice(offset,offset+10)
                        amount = min(1., .5+.35*(ring-start))
                        idx[span] = [current,previous,0,0]
                        weights[span] = [amount,1-amount,0,0]
                    previous = current
        else:
            joints.append('root/opposition')
            extra.append(points[252:264].mean(0))
            idx[252:] = [len(joints)-1,17,0,0]
            t = smooth(0,6,np.arange(252)//12)
            weights[252:,0], weights[252:,1] = t,1-t
        if part == 'Fingers':
            mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(points))
        skin.GetJointIndicesPrimvar().Set(Vt.IntArray.FromNumpy(idx.flatten()))
        skin.GetJointWeightsPrimvar().Set(Vt.FloatArray.FromNumpy(weights.flatten()))
    assert len(extra) == 13
    rig.GetJointsAttr().Set(Vt.TokenArray(joints))
    transforms = np.tile(np.eye(4),(len(extra),1,1))
    transforms[:,3,:3] = extra
    for attr in (rig.GetBindTransformsAttr(),rig.GetRestTransformsAttr()):
        attr.Set(Vt.Matrix4dArray.FromNumpy(np.concatenate([np.array(attr.Get()),transforms])))


def bake(source, target):
    with TemporaryDirectory() as folder:
        with ZipFile(source) as package:
            package.extractall(folder)
        layer = Path(folder)/'SportsCast.usdc'
        stage = Usd.Stage.Open(str(layer))
        changed = set()
        for prim in stage.Traverse():
            name = prim.GetName().split('_')[0]
            if prim.IsA(UsdGeom.Mesh) and name in {'Legs','Shorts','ShortsTrim','Neck','Head','Socks','SockStripe','Jersey','Crew','ShoulderPiping'}:
                finish(UsdGeom.Mesh(prim), name)
                changed.add(name)
        assert len(changed) == 10
        support_hand(stage)
        stage.GetRootLayer().Save()
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(layer)), str(target)):
            raise RuntimeError('Could not package Raul')
        with ZipFile(target) as package:
            assert 'FaceAtlas.png' in package.namelist() and package.testzip() is None


if __name__ == '__main__':
    bake(*sys.argv[1:])
