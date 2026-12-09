"""Make four 18-second, beat-aligned entrances from the 16-bar Arena master."""
from array import array
from math import cos, pi
from pathlib import Path
import subprocess
import tempfile
import wave

ROOT = Path(__file__).resolve().parents[1]
RATE = 48000
DURATION = 18
# At 130 BPM the first eight bars last 14.77s. Bring back the downbeat
# of the hook for the final camera move and let it decay into the toss.
CUTS = [(8, 12, 0), (0, 4, 12), (4, 12, 0), (8, 0, 4)]


def frame(bar):
    return round(bar * 4 * 60 * RATE / 130)


def render(source, bars, destination):
    pcm = array('h')
    fade = int(0.032 * RATE)
    for i in range(DURATION * RATE):
        block = 0 if i < frame(4) else 1 if i < frame(8) else 2
        offset = i - frame(4 * block)
        current = frame(bars[block]) + offset
        gain = min(1, i / (RATE * .008))
        remaining = DURATION - i / RATE
        if remaining < 1.38:
            gain *= .5 - .5 * cos(pi * remaining / 1.38)
        # Crossfade just before the next downbeat, keeping its attack intact.
        until = frame(4 * (block + 1)) - i
        for ch in (0, 1):
            value = source[current * 2 + ch]
            if block < 2 and until < fade:
                following = source[((frame(bars[block + 1]) - until) * 2 + ch) % len(source)]
                value += (following - value) * (.5 + .5 * cos(pi * until / fade))
            pcm.append(round(gain * value))
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / 'mix.wav'
        with wave.open(str(path), 'wb') as output:
            output.setparams((2, 2, RATE, 0, 'NONE', ''))
            output.writeframes(pcm.tobytes())
        subprocess.run(['afconvert', '-f', 'm4af', '-d', 'aac ', '-b', '160000', path, destination], check=True)


if __name__ == '__main__':
    with wave.open(str(ROOT / 'AudioSources/arenaLobby.wav')) as master:
        assert master.getparams()[:3] == (2, 2, RATE)
        audio = array('h', master.readframes(master.getnframes()))
    for number, bars in enumerate(CUTS, 1):
        render(audio, bars, ROOT / 'SwipeTennis/Audio' / f'arenaOpening-{number}.m4a')
