"""Fit fine, overlapping locks to the icon athlete's existing skinned haircut."""

from functools import lru_cache
from math import atan2, cos, floor, pi, sin, tau
import struct
import zlib

from build_athletes import Part, Vertex, combined


def icon_layers(points, influences, bones):
    # Sample the existing groom in horizontal sections. Keeping its skin
    # weights makes the added strands follow the same cheek and nape joints.
    around = 72
    step = 0.010
    center_z = -0.035
    samples = []
    for index,(x,y,z) in enumerate(points):
        samples.append((atan2(x,center_z-z),y,(x*x+(z-center_z)**2)**0.5,index))

    @lru_cache(maxsize=None)
    def section(column, level):
        angle = tau*column/around
        height = 1.29+level*step
        near = []
        for theta,y,radius,index in samples:
            if abs(y-height)>0.023:
                continue
            arc = ((theta-angle+pi)%tau-pi)*0.10
            distance = arc*arc+(y-height)**2
            if distance<0.00080:
                near.append((distance,radius,index))
        if not near:
            return None
        # A few outer neighbours give a continuous surface across the seams
        # between the original hair cards, including at the off-centre part.
        outer = sorted(sorted(near)[:12],key=lambda item:-item[1])[:4]
        terms = [(1/(0.000035+distance),radius,index) for distance,radius,index in outer]
        total = sum(w for w,_,_ in terms)
        return (sum(w*radius for w,radius,_ in terms)/total,
                combined([(w/total,influences[index]) for w,_,index in terms]))

    def surface(angle,height):
        a = (angle%tau)*around/tau
        y = (height-1.29)/step
        terms = []
        for col,wx in [(floor(a),1-a%1),(floor(a)+1,a%1)]:
            for level,wy in [(floor(y),1-y%1),(floor(y)+1,y%1)]:
                sample = section(col%around,level)
                if sample and wx*wy>0:
                    terms.append((wx*wy,*sample))
        if not terms:
            return None
        total = sum(w for w,_,_ in terms)
        return (sum(w*r for w,r,_ in terms)/total,
                combined([(w/total,weights) for w,_,weights in terms]))

    locks = Part("Waves")
    def ribbon(top, bottom, path, half_width, lift, free_tip=0):
        previous = None
        for j in range(25):
            t = j/24
            height = top+(bottom-top)*t
            axis = path(t)
            width = half_width*(0.10+0.90*sin(pi*t)**0.55)*(1-0.44*t)
            vertices = []
            for u in (0,0.5,1):
                angle = axis+(2*u-1)*width
                sample = surface(angle,height)
                if sample is None:
                    break
                radius,weights = sample
                height_at_tip = height-free_tip*t**3
                radius += 0.0013+lift*sin(pi*t)**1.5+0.0013*sin(pi*u)*sin(pi*t)
                x,z = sin(angle)*radius,center_z-cos(angle)*radius
                vertices.append(Vertex((-10*x,10*(height_at_tip-0.88),-10*z),(u,1-t),weights))
            if len(vertices)!=3:
                break
            if previous:
                for i in range(2):
                    locks.add([previous[i],previous[i+1],vertices[i+1],vertices[i]])
            previous = vertices

    # Stagger the lengths around the jaw. Each layer comes away from the
    # heavier underlayer at the bend and narrows to an individual tip.
    for i in range(19):
        end = 1.13+i*(tau-2.26)/18
        turn = 1 if end<pi else -1
        phase = i*1.72
        def path(t):
            return end-turn*0.30*(1-t)+0.103*sin(2.7*pi*t+phase)*t
        ribbon(1.623+0.018*cos(phase),1.387+0.039*sin(phase),path,0.105+0.014*cos(phase),0.0035)
    for i in range(6):
        def fringe(t):
            return -0.36+0.12*i+(0.67-0.057*i)*t+0.085*sin(pi*t)
        ribbon(1.646-0.003*i,1.572+0.003*i,fringe,0.075,0.0026)
    for i in range(26):
        side = -1 if i % 2 else 1
        phase = (i//2)*2.39996
        temple = 0.83+0.39*(0.5+0.5*cos(phase))
        def wisp(t):
            return side*(temple+0.08*sin(phase+4.4*t)-0.18*t)
        ribbon(1.612+0.022*sin(phase),1.40+0.063*cos(phase),wisp,
               0.018+0.009*sin(phase),0.004+0.002*cos(phase),0.013+0.012*sin(phase))
    for i in range(13):
        phase = i*1.73
        def hairline(t):
            return -0.70+0.079*i+(0.37+0.075*sin(phase))*t
        ribbon(1.630+0.013*cos(phase),1.593+0.013*sin(phase),hairline,0.018,0.002,0.007)
    return locks.usd(bones)


def strand_texture(path):
    width,height = 192,384
    pixels = bytearray()
    for row in range(height):
        pixels.append(0)  # PNG scanline filter
        v = row/(height-1)
        for column in range(width):
            u = column/(width-1)
            strand = u+0.030*sin(tau*v+u*4)+0.012*sin(v*12-u*7)
            fiber = 0.5+0.22*sin(tau*44*strand)+0.14*sin(tau*(77*strand+v))+0.08*cos(tau*27*strand)
            fold = 0.78+0.22*cos(tau*(2.5*strand-0.1*sin(v*8)))
            edge = min(1,7*min(u,1-u))**0.75
            tip = max(0,min(1,(1-v)*8 + 0.32*sin(41*strand+2*v)))
            opacity = edge*(0.55+0.39*fiber)*tip
            pixels.extend((int((36+48*fiber)*fold),int((25+38*fiber)*fold),int((23+30*fiber)*fold),int(255*opacity)))
    def chunk(kind,data):
        return struct.pack(">I",len(data))+kind+data+struct.pack(">I",zlib.crc32(kind+data))
    header = struct.pack(">2I5B",width,height,8,6,0,0,0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",header)+chunk(b"IDAT",zlib.compress(pixels,9))+chunk(b"IEND",b""))
