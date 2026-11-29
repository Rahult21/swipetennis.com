"""Shape three additional tour players from the bundled, licensed MakeHuman rigs."""
import argparse
import ast
from dataclasses import dataclass
from math import exp
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from zipfile import ZipFile

from build_athletes import Athlete, sculpt_mesh

PLAYERS = Path(__file__).resolve().parents[1] / "SwipeTennis/Players"


@dataclass(frozen=True)
class Portrait:
    name: str
    base: str
    jaw: float
    cheek: float
    bridge: float
    brow: float

    def shape(self, point, part):
        x, y, z = point
        eye = 1.683 if self.base == "Man" else 1.548
        h = y - eye
        if part == "Hair":
            # Gather the original ponytail into a higher, fuller tie.
            # The men's hair is fitted directly from a separate source mesh.
            tail = max(0,min(1,(z-0.035)/0.060))*max(0,min(1,(1.56-y)/0.13))
            return (x*(1+0.45*tail), y+0.10*tail, z+0.012*tail)
        if h < -0.15 or abs(x) > 0.13 or z > -0.045:
            return tuple(point)

        def region(cx, cy, width, height):
            return exp(-((abs(x)-cx)/width)**2 - ((h-cy)/height)**2)

        jaw = region(0.045, -0.067, 0.045, 0.029)
        cheek = region(0.042, -0.027, 0.028, 0.024)
        bridge = region(0, -0.019, 0.015, 0.030)
        brow = region(0.032, 0.013, 0.026, 0.013)
        return (x*(1+self.jaw*jaw+self.cheek*cheek),
                y+self.brow*brow, z-self.bridge*bridge-0.045*self.cheek*cheek)


def bake(player, folder, fitting_source, assets):
    source = folder/"athlete.usda"
    subprocess.run(["usdcat", PLAYERS/f"Court{player.base}.usdz", "-o", source], check=True)

    text = source.read_text()
    hair = None
    if player.base == "Man":
        bones = [name.split("/")[-1] for name in ast.literal_eval(re.search(r"token\[\] joints = (.*)",text)[1])]
        with ZipFile(assets) as archive:
            model = Athlete(fitting_source,archive,"male")
            hair = model.fitted_hair("short04" if player.name == "Ilan" else "afro01",
                                     bones,PLAYERS/f"{player.name}Hair.png")

    def mesh(match):
        part = match[1]
        if part == "Hair" and hair is not None:
            return hair
        if part not in {"Skin", "CrewSkin", "TankSkin", "Eyes", "Lashes", "Brows", "Teeth", "Hair"}:
            return match[0]

        return sculpt_mesh(match[0], lambda p: player.shape(p,part))

    source.write_text(re.sub(r'    def Mesh "(\w+)" .*?\n    }', mesh, text, flags=re.S))
    subprocess.run(["usdcat", source, "-o", folder/"athlete.usdc"], check=True)
    subprocess.run(["usdzip", f"{player.name}.usdz", "athlete.usdc"], cwd=folder, check=True)
    (PLAYERS/f"Court{player.name}.usdz").write_bytes((folder/f"{player.name}.usdz").read_bytes())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source",type=Path)
    parser.add_argument("assets",type=Path)
    args = parser.parse_args()
    for portrait in [
        Portrait("Mara", "Woman", 0.16, 0.10, 0.006, -0.002),
        Portrait("Ilan", "Man", -0.15, 0.12, 0.008, 0.003),
        Portrait("Nico", "Man", 0.095, -0.045, -0.005, -0.002),
    ]:
        with TemporaryDirectory() as temporary:
            bake(portrait,Path(temporary),args.source,args.assets)
