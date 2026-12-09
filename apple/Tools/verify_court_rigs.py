"""Check court USDZ geometry, skin bindings and supporting textures with usd-core and NumPy."""
from collections import Counter
from pathlib import Path
from zipfile import ZipFile

import numpy as np
from pxr import Usd, UsdGeom, UsdSkel

from fit_mens_roster import SOURCES, arm_seam_pairs


def verify_raul_legs(mesh, points):
    # Compare equivalent cross sections in bind space, before posing.
    legs = points.reshape(2,49,36,3)
    uv = np.array(mesh.GetPrim().GetAttribute("primvars:st").Get()).reshape(2,49,36,2)
    height = legs[:,:,:,1].mean(axis=2)
    widths = np.ptp(legs[:,:,:,0], axis=2)
    for side in range(2):
        shin = (height[side] > .26) & (height[side] < .49)
        calf = shin & (height[side] < .46)
        peak = np.argmax(widths[side,calf])
        assert .35 < height[side,calf][peak] < .45, "Calf volume must sit above mid-shin"
        assert widths[side,shin][0] < .78*widths[side,calf].max(), "Calf bulges at the cuff"
        assert np.max(np.abs(np.diff(widths[side,shin]))) < .018, "Abrupt change in shin width"
    # Neither leg should pick up the shadow baked into the other photo panel.
    assert np.max(abs(uv[0,:35,:,0].mean(axis=1)-uv[1,:35,:,0].mean(axis=1))) < .003
    rows = (1-uv[:,:,:,1])*3584
    assert rows.min() > 2980 and rows.max() < 3300, "Legs outside Raul's skin shader region"


def verify_court_proportions(players):
    # Slice triangles, not rows of vertices. Nico and Raul use different
    # topologies, face opposite directions and have different bind heights.
    def meshes(name, include_joints=False):
        stage = Usd.Stage.Open(str(players/f'Court{name}.usdz'))
        parts = {}
        for prim in stage.Traverse():
            if prim.IsA(UsdGeom.Mesh):
                mesh = UsdGeom.Mesh(prim)
                part = prim.GetName().split('_')[0]
                if part in {'Legs', 'Skin', 'Jersey', 'Shorts', 'Sleeves', 'Arms', 'Shirt', 'Tank'}:
                    assert set(mesh.GetFaceVertexCountsAttr().Get()) == {3}
                    faces = np.array(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
                    parts[part] = np.array(mesh.GetPointsAttr().Get())[faces]
        if include_joints:
            rig, = [UsdSkel.Skeleton(p) for p in stage.Traverse() if p.IsA(UsdSkel.Skeleton)]
            heights = {str(path).split('/')[-1]: t[3,1] for path, t in zip(
                rig.GetJointsAttr().Get(), np.array(rig.GetBindTransformsAttr().Get()))}
            return parts, heights
        return parts

    def slice_points(triangles, y, side):
        a = triangles.reshape(-1,3)
        b = np.roll(triangles,1,axis=1).reshape(-1,3)
        cut = (a[:,1] < y) != (b[:,1] < y)
        a, b = a[cut], b[cut]
        hits = a+(b-a)*((y-a[:,1])/(b[:,1]-a[:,1]))[:,None]
        if side:
            hits = hits[side*hits[:,0] > 0]
        return hits

    def section(triangles, y, side):
        return np.ptp(slice_points(triangles,y,side)[:,[0,2]],axis=0)

    raul, nico = meshes('Raul'), meshes('Nico')
    for y, reference in [(.273,.280), (.375,.385), (.520,.533), (.620,.636), (.680,.697)]:
        for side in (-1,1):
            actual = section(raul['Legs'],y,side)
            target = section(nico['Skin'],reference,-side)
            assert np.allclose(actual,target,atol=.010,rtol=0), (y,side,actual,target)
    for y, reference in [(.725,.743), (.900,.923)]:
        actual = section(raul['Shorts'],y,0)
        size = section(nico['Shorts'],reference,0)
        assert np.allclose(actual,size,atol=.015,rtol=0), (y,actual,size)

    # Evaluate the same bind-space fit as CourtAvatarFit before slicing.
    # The neckline scoop is above the measured torso and arm sections.
    def falloff(x, centre, radius):
        t = np.clip(1-abs(x-centre)/radius,0,1)
        return t*t*(3-2*t)

    def snug_top(points):
        x, y, z = points.transpose(2,0,1)
        waist = falloff(y,1.13,.20)*falloff(abs(x),.10,.13)
        x *= 1-.075*waist
        z *= 1-.060*waist
        return points

    def fitted(part):
        points = raul[part].copy()
        x, y, z = points.transpose(2,0,1)
        side = abs(x)
        cap = falloff(y,1.454,.119)*falloff(side,.235,.135)
        slope = falloff(y,1.520,.123)*falloff(side,.224,.163)
        drape = falloff(y,1.425,.124)*falloff(z,.132,.103)*falloff(side,.048,.156)
        x *= 1-.030*cap-.068*falloff(y,1.163,.139)
        y -= .017*slope
        z -= .010*drape
        if part != 'Arms':
            # The lower fabric folds affect only Z below the chest band.
            return snug_top(points)
        return points

    # Build 210 had a 289 mm waist, 169 mm front projection and
    # 143 × 116 mm upper arms. Check the extrema, not a single row.
    jersey = fitted('Jersey')
    waist = min(section(jersey,h/1000,0)[0] for h in range(1110,1191))
    chest = max(slice_points(jersey,h/1000,0)[:,2].max() for h in range(1300,1451))
    assert abs(waist-.347) < .002, ('waist',waist)
    assert abs(chest-.135) < .002, ('front chest',chest)
    arms = fitted('Arms')
    for side in (-1,1):
        peak = np.max([section(arms,h/1000,side) for h in range(1280,1381)],axis=0)
        assert np.allclose(peak,[.1145,.093],atol=.002,rtol=0), (side,peak)

    sleeves = fitted('Sleeves')
    spans = np.array([section(sleeves,h/1000,0)[0] for h in range(1370,1481,10)])
    assert abs(spans[0]-.624) < .003, spans
    assert np.all(np.diff(spans) < 0) and np.max(abs(np.diff(spans,2))) < .009, spans

    # Standard men's rigs use different hip and knee heights, plus two
    # distinct tank cuts. Check both selectable tops after runtime fitting.
    for name in ('Man', 'Ilan', 'Nico', 'Emil', 'Anton', 'Luca', 'Finn',
                 'Remy', 'Tomas', 'Ellis', 'MidnightBlue'):
        parts, heights = meshes(name, include_joints=True)
        for part in ('Shirt', 'Tank'):
            cloth = snug_top(parts[part].copy())
            belt = min(section(cloth,h/1000,0)[0] for h in range(1100,1241,2))
            chest_width, depth = section(cloth,1.37,0)
            # The three box-cut tanks have a wider original waist.
            if part == 'Shirt':
                limits = (.241, .263)
            elif name in {'Finn', 'Remy', 'Ellis'}:
                limits = (.300, .344)
            else:
                limits = (.225, .245)
            assert limits[0] < belt < limits[1], (name,part,'waist',belt)
            assert chest_width > belt+.025, (name,part,'chest',chest_width)
            if part == 'Shirt':
                assert .395 < chest_width < .437 and .250 < depth < .266, (name,chest_width,depth)
            else:
                assert .222 < depth < .247, (name,part,'tank depth',depth)
        caps = [section(parts['Sleeves'],y,0)[0] for y in (1.37,1.42,1.46)]
        assert caps[0] > caps[1] > caps[2], (name,'sleeve',caps)
        knee = heights['shinR']
        for side in (-1,1):
            calf = section(parts['Skin'],knee*.72,side)
            quad = section(parts['Skin'],knee+.125,side)
            assert np.allclose(calf,[.139,.146],atol=.006,rtol=0), (name,side,calf)
            assert np.allclose(quad,[.160,.190],atol=.008,rtol=0), (name,side,quad)
        cuff = section(parts['Shorts'],heights['thighR']-.18,0)
        assert np.allclose(cuff,[.460,.247],atol=.012,rtol=0), (name,'shorts',cuff)


def verify_raul_socks(points, indices, weights):
    rings = points.reshape(-1,36,3).mean(axis=1)
    for right in (True,False):
        mask = rings[:,0] < 0 if right else rings[:,0] > 0
        centres = rings[mask]
        ankle, knee = (-.1945,-.139) if right else (.2044,.152)
        along = np.maximum(centres[:,1]-.09,0)/.43
        assert np.allclose(centres[:,0],ankle+(knee-ankle)*along,atol=.001), "Sock drifts off ankle-to-knee axis"
        bands = np.repeat(mask,36)
        assert np.all(indices[bands,0] == (12 if right else 20)), "Sock paired with the wrong shoe"
        assert np.all(indices[bands,1] == (11 if right else 19)), "Sock paired with the wrong shin"
        cuff = bands & (points[:,1] > .15)
        assert np.allclose(weights[cuff,1],1), "Ankle rotation pulls on the cuff"


def verify_mens_arm_seams(stage):
    # Every exposed biceps edge must meet an edge on the lower arm.
    # Include skinning data so the weld holds after posing, even at UV splits.
    def arm_edges(part):
        mesh = UsdGeom.Mesh.Get(stage, '/Athlete/'+part)
        points = np.array(mesh.GetPointsAttr().Get())
        binding = UsdSkel.BindingAPI(mesh.GetPrim())
        indices = np.array(binding.GetJointIndicesPrimvar().Get()).reshape(len(points),-1)
        weights = np.array(binding.GetJointWeightsPrimvar().Get()).reshape(len(points),-1)
        faces = np.array(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
        edges = np.concatenate([faces[:,cols] for cols in ([0,1],[1,2],[2,0])])
        x,y,_ = points.T
        arm = (abs(x) > .31) & (abs(x) < .38) & (y > 1.16) & (y < 1.36)
        keys = np.column_stack([points,indices,weights.round(5)])
        counts = Counter(tuple(sorted((tuple(keys[i]),tuple(keys[j]))))
                         for i,j in edges[arm[edges].all(axis=1)])
        return {edge for edge,count in counts.items() if count == 1}

    skin = UsdGeom.Mesh.Get(stage, '/Athlete/Skin')
    lower = arm_edges('Skin')
    assert len(lower) >= 68, len(lower)
    for part in ('TankSkin','CrewSkin'):
        upper_arm = UsdGeom.Mesh.Get(stage, '/Athlete/'+part)
        upper, body = arm_seam_pairs(skin, upper_arm)
        assert np.array_equal(np.array(upper_arm.GetPointsAttr().Get())[upper],
                              np.array(skin.GetPointsAttr().Get())[body]), part
        assert lower <= arm_edges(part), (part, len(lower-arm_edges(part)))


def verify(path):
    with ZipFile(path) as archive:
        assert archive.testzip() is None, path
        if path.stem in {"CourtRaul", "CourtSara"}:
            name = "FaceAtlas.png" if path.stem == "CourtRaul" else "SaraAtlas.png"
            assert [Path(item).name for item in archive.namelist()].count(name) == 1, path
    stage = Usd.Stage.Open(str(path))
    if path.stem.removeprefix('Court') in SOURCES:
        verify_mens_arm_seams(stage)
    skeleton, = [UsdSkel.Skeleton(p) for p in stage.Traverse() if p.IsA(UsdSkel.Skeleton)]
    joints = list(skeleton.GetJointsAttr().Get())
    assert len(joints) == len(set(joints)), path
    for attr in (skeleton.GetBindTransformsAttr(), skeleton.GetRestTransformsAttr()):
        transforms = np.array(attr.Get())
        assert len(joints) == len(transforms) and np.isfinite(transforms).all(), path
    if path.stem == 'CourtRaul':
        assert len(joints) == 38 and joints[37] == 'root/opposition', path
        assert [str(k) for k in joints[25:37]] == [
            f'root/curl{finger}{part}' for finger in range(4) for part in range(3)
        ], path
    else:
        names = {str(j).split('/')[-1] for j in joints}
        assert all(f'digit{finger}{part}{side}' in names for side in 'LR'
                   for finger in range(1, 6) for part in range(1, 4)), path
    count = 0
    for prim in stage.Traverse():
        if not prim.IsA(UsdGeom.Mesh):
            continue
        mesh = UsdGeom.Mesh(prim)
        points = np.array(mesh.GetPointsAttr().Get())
        normals = np.array(mesh.GetNormalsAttr().Get())
        assert np.isfinite(points).all() and np.isfinite(normals).all(), prim
        assert np.abs(points).max() < 3, prim
        if path.stem == 'CourtRaul' and prim.GetName().startswith('Legs_'):
            verify_raul_legs(mesh, points)
        faces = np.array(mesh.GetFaceVertexIndicesAttr().Get())
        assert faces.min() >= 0 and faces.max() < len(points), prim
        assert sum(mesh.GetFaceVertexCountsAttr().Get()) == len(faces), prim
        skin = UsdSkel.BindingAPI(prim)
        indices = np.array(skin.GetJointIndicesPrimvar().Get()).reshape(len(points), -1)
        weights = np.array(skin.GetJointWeightsPrimvar().Get()).reshape(len(points), -1)
        assert indices.shape == weights.shape, prim
        assert indices.min() >= 0 and indices.max() < len(joints), prim
        assert np.allclose(weights.sum(axis=1), 1, atol=1e-4), prim
        if path.stem == 'CourtRaul' and prim.GetName().startswith(('Socks_', 'SockStripe_')):
            verify_raul_socks(points,indices,weights)
        count += len(points)
    assert count > 0, path
    print(f'{path.name}: {len(joints)} joints, {count} vertices')


if __name__ == '__main__':
    players = Path(__file__).resolve().parents[1]/'SwipeTennis'/'Players'
    roster = sorted(players.glob('Court*.usdz'))
    assert len(roster) == 23, 'Update the expected roster size when adding a new model'
    for asset in roster:
        verify(asset)
    verify_court_proportions(players)
