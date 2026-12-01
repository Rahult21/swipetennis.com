"""Bake a linear roughness atlas on the shared MakeHuman face UV island."""
import math
from pathlib import Path
import struct
import zlib


def bake(path, size=512):
    def region(u, v, x, y, width, height):
        return math.exp(-((u-x)/width)**2-((v-y)/height)**2)

    data = bytearray()
    for row in range(size):
        data.append(0)
        for col in range(size):
            u, v = (col+0.5)/size, (row+0.5)/size
            # The face unwrap is rotated. The bridge lies between the eyes along v.
            brow = region(u,v,0.805,0.505,0.055,0.149)
            nose = region(u,v,0.862,0.510,0.031,0.053)
            cheeks = sum(region(u,v,0.837,h,0.079,0.058) for h in (0.397,0.635))
            texture = 0.008*math.sin(col*2.1+row*0.83)*math.cos(row*1.37)
            roughness = 0.64-0.095*brow-0.093*nose-0.043*cheeks+texture
            data.append(round(255*roughness))

    def chunk(kind, contents):
        return struct.pack(">I",len(contents))+kind+contents+struct.pack(">I",zlib.crc32(kind+contents))
    header = struct.pack(">2I5B",size,size,8,0,0,0,0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",header)+chunk(b"IDAT",zlib.compress(data,9))+chunk(b"IEND",b""))


if __name__ == "__main__":
    bake(Path(__file__).resolve().parents[1]/"SwipeTennis/Players/SkinRoughness.png")
