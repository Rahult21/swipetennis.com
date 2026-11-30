"""Bake one stride of CMU 07_01 into the court's right/up/back coordinate frame."""
import argparse
import math
from pathlib import Path

from bake_run_capture import markers, midpoint


def subtract(a, b):
    return [x-y for x, y in zip(a, b)]


def local(v):
    return [-v[1], v[2], -v[0]]


def direction(end, start):
    delta = local(subtract(end, start))
    return [x / math.hypot(*delta) for x in delta]


def angles(right, left):
    x, y, z = local(subtract(right, left))
    return [math.atan2(-z, x), math.atan2(y, math.hypot(x, z))]


def remove_drift(samples, center):
    delta = subtract(samples[-1], samples[0])
    rows = [[v-d*i/(len(samples)-1) for v, d in zip(row, delta)]
            for i, row in enumerate(samples)]
    if center:
        mean = [sum(column)/len(rows[:-1]) for column in zip(*rows[:-1])]
        rows = [subtract(row, mean) for row in rows]
    return rows[:-1]


def sole(frame):
    heel, toe = frame['LHEE'], frame['LTOE']
    pitch = math.atan2(heel[2]-toe[2], toe[0]-heel[0])
    # The court also rolls around the lower end of the sole. Express the
    # moving footprint as the heel position of the equivalent flat shoe.
    origin = toe[0]-0.224 if pitch > 0 else heel[0]
    return [origin, min(heel[2],toe[2]), pitch]


def bake(source, output):
    frames = markers(source)
    channels = {key: [] for key in ['pelvis', 'turn', 'tilt', 'upperArm', 'forearm']}
    for i in range(54, 185, 5):
        f = frames[i]
        waists = [midpoint(f[s+'FWT'], f[s+'BWT']) for s in 'RL']
        channels['pelvis'].append(local(midpoint(*waists)))
        hip, chest = angles(*waists), angles(f['RSHO'], f['LSHO'])
        channels['turn'].append([hip[0], chest[0], sole(f)[2]])
        channels['tilt'].append([hip[1], chest[1], 0])
        channels['upperArm'].append(direction(f['LELB'], f['LSHO']))
        channels['forearm'].append(direction(midpoint(f['LWRA'],f['LWRB']), f['LELB']))
    for name, rows in channels.items():
        channels[name] = remove_drift(rows, name in ['pelvis', 'tilt'])
    # The subject crosses a slight floor slope. Use the two contact heights
    # as a local floor plane when extracting the airborne shoe clearance.
    flight = [sole(frames[i]) for i in range(137, 185)]
    start, end = flight[0], flight[-1]
    channels['swing'] = []
    for x, y, _ in flight:
        u = (x-start[0])/(end[0]-start[0])
        height = max(0, y-(start[1]+u*(end[1]-start[1])))
        channels['swing'].append([u, height, 0])
    with output.open('w') as out:
        out.write('import simd\n\n// CMU 07_01. Regenerate with Tools/bake_walk_capture.py.\nenum WalkingCapture {\n')
        for name, rows in channels.items():
            out.write(f'  static let {name}: [SIMD3<Float>] = [\n')
            for row in rows:
                out.write('    ['+', '.join(f'{v:.5f}' for v in row)+'],\n')
            out.write('  ]\n')
        out.write('}\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    bake(args.source, args.output)
