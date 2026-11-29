"""Build the icon player's skinned face and layered haircut from the bundled women's rig."""
import ast
from math import cos, exp, pi, sin
from pathlib import Path
import random
import re
import struct
import subprocess
from tempfile import TemporaryDirectory
import zlib

from build_athletes import Part, Vertex, array, vector

PLAYERS = Path(__file__).resolve().parents[1] / "SwipeTennis/Players"


def haircut(bones):
    hair = Part("Hair")

    def surface(angle, t, layer, length):
        # At the crown the part sits off centre. Locks sweep diagonally over
        # the forehead, then open around the temples and curl at the shoulders.
        front = cos(angle)
        side = min(1, max(0, (0.86 - front) / 0.72))
        side = side * side * (3 - 2 * side)
        edge = 1.573 - 0.016*sin(angle) - side*(0.228 + 0.013*cos(5*angle))
        edge += length
        bend = min(t / 0.54, 1)
        theta = angle + 0.57*(1-bend) + 0.15*sin(pi*t) + side*0.075*sin(3*pi*t+2*angle)*t
        # Sample the same scalp arc for long and short sections; only the
        # loose lengths below ear level flare outward.
        y = 1.670 - (1.670-edge)*t
        drop = (1.670-y)/0.106
        radius = max(0.001, (1-max(0,1-drop)**2)**0.5)
        wave = side*max(0,drop-0.85)
        rx = 0.085 + 0.009*wave + 0.008*min(1,wave)*sin(drop*5+angle*3)
        rz = 0.107 + 0.008*wave + 0.009*min(1,wave)*cos(drop*5+angle*3)
        x = 0.019*(1-min(1,drop)) + (rx+layer)*radius*sin(theta)
        z = -0.045 - (rz+layer)*radius*cos(theta)
        return x, y+layer*(1-radius), z

    def ribbon(start, width, end_shift, outer, cols, rows):
        grid = []
        for j in range(rows+1):
            t = j/rows
            row = []
            for k in range(cols+1):
                u = k/cols
                taper = 1 if not outer else 1-0.87*t**5
                angle = start + width*((u-0.5)*taper+0.5)
                relief = (0.002+0.004*sin(pi*u))*min(1,t*8) if outer else 0
                x,y,z = surface(angle,t,relief,end_shift)
                # Convert court metres back to the source space expected by Part.
                point = (-10*x,10*(y-0.88),-10*z)
                loose = min(0.53,max(0,(1.50-y)*2.9))
                row.append(Vertex(point, (u if outer else 12*u, 1-t),
                                  {"crown":1-loose, "tailBase":loose}))
            grid.append(row)
        for upper, lower in zip(grid,grid[1:]):
            for k in range(cols):
                hair.add([upper[k],upper[k+1],lower[k+1],lower[k]])

    # The continuous underlayer keeps the scalp covered between separated tips.
    ribbon(-pi,2*pi,0.012,False,96,28)
    rng = random.Random(34)
    for i in range(52):
        ribbon(-pi+2*pi*i/52,2*pi/52*1.55,rng.uniform(-0.009,0.010),True,5,25)
    return hair.usd(bones)


def hair_texture():
    # Longitudinal, tileable colour variation. Highlights follow the mesh UVs
    # around each lock rather than a fixed light direction in the portrait.
    size = 256
    rng = random.Random(12)
    strand = [rng.uniform(-3,5) for _ in range(size)]
    data = bytearray()
    for y in range(size):
        data.append(0)
        for x in range(size):
            i = (x+round(2*sin(y/58+2*pi*x/size))) % size
            light = strand[i]+3*sin(2*pi*i/size*9)+5*cos(2*pi*i/size)
            data.extend(round(base+light) for base in (48,37,34))
    def chunk(kind, payload):
        return struct.pack(">I",len(payload))+kind+payload+struct.pack(">I",zlib.crc32(kind+payload))
    return (b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",size,size,8,2,0,0,0))
            +chunk(b"IDAT",zlib.compress(data))+chunk(b"IEND",b""))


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


def build():
    with TemporaryDirectory() as work:
        tmp = Path(work)
        source = tmp/"portrait.usda"
        subprocess.run(["usdcat",str(PLAYERS/"CourtWoman.usdz"),"-o",str(source)],check=True)
        text = source.read_text()
        joints = ast.literal_eval(re.search(r"token\[\] joints = (.*)",text)[1])
        bones = [name.split("/")[-1] for name in joints]
        # usdcat prints top-level mesh closing braces at this indentation.
        def restyle(match):
            mesh = match[0]
            if match[1] == "Hair":
                return haircut(bones)
            if match[1] in ("Skin","Eyes","Brows","Lashes","Teeth"):
                return re.sub(r"point3f\[\] points = (.*)",lambda row:
                    "point3f[] points = "+array(vector(face_shape(p)) for p in ast.literal_eval(row[1])),mesh)
            return mesh
        text = re.sub(r'    def Mesh "(\w+)" .*?\n    }',restyle,text,flags=re.S)
        source.write_text(text)
        subprocess.run(["usdcat","portrait.usda","-o","portrait.usdc"],cwd=tmp,check=True)
        subprocess.run(["usdzip","CourtIconPlayer.usdz","portrait.usdc"],cwd=tmp,check=True)
        (PLAYERS/"CourtIconPlayer.usdz").write_bytes((tmp/"CourtIconPlayer.usdz").read_bytes())
        (PLAYERS/"IconPlayerHair.png").write_bytes(hair_texture())


if __name__ == "__main__":
    build()
