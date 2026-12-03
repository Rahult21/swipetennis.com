"""Print original forearm motifs into the fitted adult players' full-body skin maps."""
import argparse
from pathlib import Path
import numpy as np
from PIL import Image
from pxr import Usd, UsdSkel

from bake_tour_complexions import pad_islands, raster_skin
from refine_tour_fit import joint_positions, smooth
from sculpt_tour_roster import LEFT
from tour_hair import unit

# Lines are in millimetres on the outer forearm. Use the same UV skin for a
# sleeveless kit and short sleeves so the ink turns and deforms with the arm.
MOTIFS = {
    'ridge': [[(-16,-12),(-6,6),(-2,0),(5,13),(17,-8)],
              [(1,6),(5,2),(8,6)], [(-12,-17),(12,-17)]],
    'compass': [[(0,18),(8,-7),(0,-2),(-8,-7),(0,18)], [(0,-2),(0,-16)]],
    'wave': [[(-15,y),(-10,y+3),(-4,y+4),(3,y-2),(9,y-3),(15,y+1)] for y in (-9,0,9)],
}
INK = {'Man':'ridge','Ilan':'wave','Nico':'compass','Luca':'compass','Finn':'ridge','Remy':'wave'}


def print_ink(models, output, name, motif):
    stage = Usd.Stage.Open(str(models/f'Court{name}.usdz'))
    joints = joint_positions(UsdSkel.Skeleton.Get(stage,'/Athlete/Rig'))
    side = 'L' if name in LEFT else 'R'
    elbow, wrist = joints['forearm'+side], joints['hand'+side]
    axis = unit(wrist-elbow)
    outward = np.array([-0.62 if side=='L' else 0.62,0.,-.78])
    outward = unit(outward-axis*(axis@outward))
    across = np.cross(axis,outward)
    origin = elbow+(wrist-elbow)*.41
    image = Image.open(models/f'Court{name}Skin.jpg').convert('RGB')
    size = image.width
    pos = raster_skin(stage,size,lambda tri: np.linalg.norm(tri.mean(0)-origin)<.128)
    valid = np.isfinite(pos[:,:,0])
    rel = pos[valid]-origin
    angle = np.arctan2(rel@across,rel@outward)
    flat = np.column_stack([angle*39,(rel@axis)*1000])
    distance = np.full(len(flat),np.inf)
    for path in MOTIFS[motif]:
        for a,b in zip(np.asarray(path[:-1]),np.asarray(path[1:])):
            segment = b-a
            t = np.clip(((flat-a)@segment)/(segment@segment),0,1)
            distance = np.minimum(distance,np.linalg.norm(flat-a-t[:,None]*segment,axis=1))
    ink = 1-smooth(.85,1.9,distance)
    assert np.count_nonzero(ink>.5)>20, f'{name}: empty ink island'
    mask = np.zeros((size,size),dtype='f')
    mask[valid] = ink
    pad_islands(mask,valid,2)
    skin = np.array(image,dtype='f')
    skin *= 1-mask[:,:,None]*[.72,.65,.59]
    Image.fromarray(skin.astype('uint8')).save(output/f'Court{name}Skin.jpg',quality=96,subsampling=0)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('models',type=Path)
    parser.add_argument('output',type=Path)
    args = parser.parse_args()
    if args.models.resolve()==args.output.resolve():
        parser.error('Use separate directories to keep the unprinted maps.')
    args.output.mkdir(parents=True,exist_ok=True)
    for name,motif in INK.items():
        print_ink(args.models,args.output,name,motif)
