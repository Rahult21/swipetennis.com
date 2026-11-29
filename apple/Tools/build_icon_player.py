"""Fit the icon player's swept layered hair and sculpt her game-ready face."""
import argparse
import ast
from math import exp
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from build_athletes import Athlete, sculpt_mesh

PLAYERS = Path(__file__).resolve().parents[1] / "SwipeTennis/Players"


def face_shape(point):
    x,y,z = point
    if y < 1.44 or z > -0.05:
        return point
    def region(h, v, width, height):
        return exp(-((abs(x)-h)/width)**2-((y-v)/height)**2)
    # Shape the soft jawline, cheek volume, outer eye tilt and nose bridge
    # in rest space. The original facial weights still drive lids and smiles.
    jaw = region(0.045,1.482,0.041,0.027)
    cheek = region(0.045,1.517,0.030,0.027)
    eye = region(0.041,1.548,0.014,0.014)
    nose = region(0,1.522,0.017,0.027)
    return (x*(1-0.105*jaw+0.060*cheek+0.033*eye),
            y+0.0028*eye, z+0.0035*nose-0.0038*cheek)


def build(fitting_source, assets):
    with TemporaryDirectory() as work:
        tmp = Path(work)
        source = tmp/"portrait.usda"
        subprocess.run(["usdcat",str(PLAYERS/"CourtWoman.usdz"),"-o",str(source)],check=True)
        text = source.read_text()
        joints = ast.literal_eval(re.search(r"token\[\] joints = (.*)",text)[1])
        bones = [name.split("/")[-1] for name in joints]
        with ZipFile(assets) as archive:
            fitted = Athlete(fitting_source,archive,"female")
            hair = fitted.fitted_hair("bob01",bones,PLAYERS/"IconPlayerHair.png")
        # usdcat prints top-level mesh closing braces at this indentation.
        def restyle(match):
            mesh = match[0]
            if match[1] == "Hair":
                return hair
            if match[1] in ("Skin","CrewSkin","TankSkin","Eyes","Brows","Lashes","Teeth"):
                return sculpt_mesh(mesh,face_shape)
            return mesh
        text = re.sub(r'    def Mesh "(\w+)" .*?\n    }',restyle,text,flags=re.S)
        source.write_text(text)
        subprocess.run(["usdcat","portrait.usda","-o","portrait.usdc"],cwd=tmp,check=True)
        subprocess.run(["usdzip","CourtIconPlayer.usdz","portrait.usdc"],cwd=tmp,check=True)
        (PLAYERS/"CourtIconPlayer.usdz").write_bytes((tmp/"CourtIconPlayer.usdz").read_bytes())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source",type=Path)
    parser.add_argument("assets",type=Path)
    args = parser.parse_args()
    build(args.source,args.assets)
