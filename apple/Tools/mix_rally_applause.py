"""Mix a long-point response from SwipeTennis's credited CC0 audience stems."""
from pathlib import Path
import wave
import numpy as np

assets = Path(__file__).resolve().parents[1]/"SwipeTennis"
rate = 32000

def read(name):
    with wave.open(str(assets/(name+".wav"))) as source:
        assert source.getparams()[:3] == (2,2,rate)
        return np.frombuffer(source.readframes(source.getnframes()),dtype="<i2").reshape(-1,2)/32768

def ramp(time, start, end):
    u = np.clip((time-start)/(end-start),0,1)
    return u*u*(3-2*u)

t = np.arange(round(4.65*rate))/rate
near = read("point-applause")
stands = read("match-ovation")
mix = np.zeros((len(t),2))
# First hands come from one block. The broader cheer enters behind them
# and hangs after the nearby claps have subsided.
start = round(0.11*rate)
near_time = t[:len(near)]
mix[start:start+len(near)] = near*(.62*ramp(near_time,0,.23)*(1-ramp(near_time,1.30,2.29)))[:,None]*[1,.80]
for offset, delay, gain, pan in [(1.82,.23,.78,[.80,1]),(4.94,.38,.38,[1,.72])]:
    first = round(delay*rate)
    samples = len(t)-first
    layer = stands[round(offset*rate):round(offset*rate)+samples]
    envelope = ramp(t[first:],delay,delay+.57)*(1-ramp(t[first:],3.19,4.65))
    mix[first:] += layer*gain*pan*envelope[:,None]
mix *= .88/max(1e-5,np.abs(mix).max())
with wave.open(str(assets/"rally-applause.wav"),"wb") as out:
    out.setparams((2,2,rate,0,"NONE","not compressed"))
    out.writeframes((mix*32767).round().astype("<i2").tobytes())
