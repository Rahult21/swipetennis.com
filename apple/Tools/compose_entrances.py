"""Render four original eight-bar, 128 BPM entrance cues with macOS afconvert."""
from array import array
from functools import lru_cache
from math import exp, pi, sin, tanh
from pathlib import Path
import random
import subprocess
import tempfile
import wave

RATE = 44100
STEP = 60 / 128 / 4
OUT = Path(__file__).resolve().parents[1] / 'SwipeTennis' / 'Audio'
# MIDI bass notes, minor chord indices, lead motif relative to the tonic, kick pattern
SCORES = [
    ([38, 34, 41, 36], [0], [12, 19, 17, 15, 12, 10, 15, 17], [0, 4, 8, 12]),
    ([33, 40, 41, 38], [0, 1, 3], [19, 15, 12, 10, 12, 15, 19, 22], [0, 3, 7, 10, 14]),
    ([41, 36, 38, 34], [2], [16, 19, 24, 19, 21, 19, 16, 14], [0, 6, 8, 11]),
    ([35, 31, 38, 33], [0], [24, 19, 22, 17, 19, 15, 14, 12], [0, 4, 6, 10, 12]),
]


@lru_cache(None)
def sample(kind, note, length):
    rng = random.Random(49)
    hz = 440 * 2 ** ((note - 69) / 12)
    duration = length * STEP
    result = array('f')
    last = 0
    for i in range(round(duration * RATE)):
        t = i / RATE
        x = 2 * pi * hz * t
        noise = rng.uniform(-1, 1)
        bright = noise - last
        last = noise
        if kind == 'kick':
            v = sin(2*pi*(49*t + 3.5*(1-exp(-42*t)))) * exp(-9*t) + .14*noise*exp(-190*t)
        elif kind == 'clap':
            v = (.55*noise + .22*sin(1190*t)) * exp(-19*t) * (1 + .45*sin(360*t))
        elif kind == 'hat':
            v = bright * exp(-8*t/duration)
        elif kind == 'bass':
            v = tanh(1.4*sin(x) + .47*sin(2*x) + .2*sin(3*x)) * exp(-2*t)
        elif kind == 'pad':
            v = (sin(x*.997)+sin(x*1.003)+.45*sin(2*x)) * min(1, t*13) * exp(-1.1*t)
        else:
            v = (sin(x + 1.7*exp(-11*t)*sin(2*x)) + .35*sin(x*2.002)) * exp(-5*t)
        result.append(v * min(1, i/80, (duration-t)*40))
    return result


def render(index, roots, minor, motif, kicks):
    mix = array('f', [0]) * (RATE * 15)

    def play(step, kind, gain, note=0, length=3):
        start = round(step * STEP * RATE)
        for i, v in enumerate(sample(kind, note, length), start):
            if i >= len(mix):
                break
            mix[i] += gain * v

    for bar in range(8):
        start = bar * 16
        chord = bar % 4 if bar != 7 else 0
        root = roots[chord]
        for interval in [0, 3 if chord in minor else 4, 7, 14]:
            play(start, 'pad', .077, root + 24 + interval, 16)
        for k in kicks:
            if bar < 7 or k <= 8:
                play(start + k, 'kick', .8)
                play(start + k + .18, 'bass', .39, root, 2.75)
        for k in ([4, 12] if index != 2 else [8]):
            play(start + k, 'clap', .48)
        for k in range(0, 16, 1 if bar in [3, 6] else 2):
            play(start + k, 'hat', .09 if k % 4 == 2 else .045, length=1.8 if k % 4 == 2 else .55)
        for j, k in enumerate([[0, 3, 6, 10, 12], [2, 5, 7, 10, 14], [0, 4, 6, 11], [0, 2, 6, 8, 11, 14]][index]):
            if bar == 7 and k > 7:
                break
            note = roots[0] + 12 + motif[(j + bar*3) % 8]
            play(start + k, 'lead', .22, note, 5)
            play(start + k + 3, 'lead', .065, note, 4)
            if 4 <= bar < 7:
                play(start + k, 'lead', .078, note + 12, 3)
    play(120, 'lead', .32, roots[0]+36, 8)
    pcm = array('h', (int(29800*tanh(v*1.35)*min(1, (len(mix)-i)/RATE/.78)) for i,v in enumerate(mix)))
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / 'score.wav'
        with wave.open(str(src), 'wb') as f:
            f.setparams((1, 2, RATE, 0, 'NONE', ''))
            f.writeframes(pcm.tobytes())
        subprocess.run(['afconvert', '-f', 'm4af', '-d', 'aac ', '-b', '128000', src,
                        OUT / f'entrance-{index+1}.m4a'], check=True)


if __name__ == '__main__':
    for i, score in enumerate(SCORES):
        render(i, *score)
