"""Render the score bank with Kokoro-82M v1.0 ONNX and bm_george.

Run python3 Tools/render_score_voice.py MODEL_DIR from apple with numpy and
onnxruntime. MODEL_DIR contains model.onnx, vocab.json and george.bin.
"""
import sys
import json
from pathlib import Path
import wave

import numpy as np
from onnxruntime import InferenceSession, SessionOptions

root = Path(sys.argv[1])
out = Path(__file__).resolve().parents[1] / 'SwipeTennis' / 'Audio'
out.mkdir(exist_ok=True)
vocab = json.loads((root / 'vocab.json').read_text())['vocab']
voice = np.fromfile(root / 'george.bin', dtype=np.float32).reshape(-1, 1, 256)
options = SessionOptions()
options.intra_op_num_threads = 2
session = InferenceSession(str(root / 'model.onnx'), sess_options=options, providers=['CPUExecutionProvider'])
sample_rate = 24000
# British English phonemes, with the same voice and gain as the opening call.
numbers = {
    'zero': 'zˈɪəɹQ', 'one': 'wˈʌn', 'two': 'tˈuː', 'three': 'θɹˈiː',
    'four': 'fˈɔː', 'five': 'fˈIv', 'six': 'sˈɪks', 'seven': 'sˈɛvᵊn',
    'eight': 'ˈAt', 'nine': 'nˈIn', 'ten': 'tˈɛn', '11': 'ɪlˈɛvᵊn',
    '12': 'twˈɛlv', '13': 'θɜːtˈiːn', '14': 'fɔːtˈiːn', '15': 'fɪftˈiːn',
    '16': 'sɪkstˈiːn', '17': 'sɛvəntˈiːn', '18': 'Atˈiːn', '19': 'nIntˈiːn',
    '20': 'twˈɛnti', '30': 'θˈɜːti', '40': 'fˈɔːti', '50': 'fˈɪfti',
    '60': 'sˈɪksti', '70': 'sˈɛvənti', '80': 'ˈAti', '90': 'nˈInti',
    'hundred': 'hˈʌndɹəd', 'thousand': 'θˈWzənd', 'million': 'mˈɪljən',
    'billion': 'bˈɪljən', 'trillion': 'tɹˈɪljən', 'quadrillion': 'kwɒdɹˈɪljən',
    'quintillion': 'kwɪntˈɪljən',
}
calls = {'Count-' + key: (value + '.', 1.0) for key, value in numbers.items()}
calls.update({
    'umpire-love-all': ('lˈʌv ˈɔːl.', 1.0),
    'umpire-one-love': ('wˈʌn lˈʌv.', 1.0),
    'umpire-love': ('lˈʌv.', .91), 'umpire-all': ('ˈɔːl.', .93),
    'umpire-games': ('ɡˈAmz.', 1.0), 'umpire-deuce': ('djˈuːs.', 1.0),
    'umpire-advantage': ('ɐdvˈɑːntɪʤ.', 1.0),
    'umpire-advantage-server': ('ɐdvˈɑːntɪʤ, sˈɜːvə.', 1.0),
    'umpire-advantage-receiver': ('ɐdvˈɑːntɪʤ, ɹɪsˈiːvə.', 1.0),
})
# Whole point calls retain the natural lift and fall between the two scores.
points = {'love': 'lˈʌv', 'fifteen': numbers['15'], 'thirty': numbers['30'], 'forty': numbers['40']}
for first, a in points.items():
    for second, b in points.items():
        if first == second:
            if first in ('love', 'forty'):
                continue
            second, b = 'all', 'ˈɔːl'
        calls[f'umpire-{first}-{second}'] = (f'{a}, {b}.', 1.0)

situations = {
    'player-one': 'plˈAə wˈʌn', 'player-two': 'plˈAə tˈuː',
    'match-point': 'mˈæʧ pˈɔɪnt', 'set-point': 'sˈɛt pˈɔɪnt',
    'game-point': 'ɡˈAm pˈɔɪnt', 'break-point': 'bɹˈAk pˈɔɪnt',
    'won-match': 'wˈʌn ðə mˈæʧ', 'set': 'sˈɛt',
    'first-serve': 'fˈɜːst sˈɜːv', 'second-serve': 'sˈɛkənd sˈɜːv',
    'match-tiebreak': 'tˈɛn pɔɪnt mˈæʧ tˈIbɹAk, wˈɪn bI tˈuː',
    'set-tiebreak': 'sˈɛt tˈIbɹAk, fˈɜːst tə sˈɛvᵊn, wˈɪn bI tˈuː',
}
calls.update({'umpire-' + key: (value + '.', 1.0) for key, value in situations.items()})

for name, (phonemes, speed) in calls.items():
    ids = [vocab[phoneme] for phoneme in phonemes]
    audio = session.run(None, {
        'input_ids': np.asarray([[0, *ids, 0]], dtype=np.int64),
        'style': voice[len(ids)],
        'speed': np.asarray([speed], dtype=np.float32),
    })[0].flatten()
    assert np.isfinite(audio).all()
    # Remove model padding, retaining low-level consonants and a small guard on both sides.
    active = np.flatnonzero(np.abs(audio) > 0.0015)
    begin = max(0, active[0] - int(sample_rate * 0.025))
    end = min(len(audio), active[-1] + int(sample_rate * 0.035))
    clip = audio[begin:end].copy()
    clip -= clip.mean()
    fade_size = int(sample_rate * 0.007)
    fade = np.linspace(0, 1, fade_size)
    clip[:fade_size] *= fade
    clip[-fade_size:] *= fade[::-1]
    frames = clip[:len(clip) // 240 * 240].reshape(-1, 240)
    frame_rms = np.sqrt(np.mean(frames ** 2, axis=1))
    rms = np.sqrt(np.mean(frame_rms[frame_rms > frame_rms.max() * 0.125] ** 2))
    gain = min(10 ** (-18 / 20) / rms, 10 ** (-2 / 20) / np.max(np.abs(clip)))
    padded = np.pad(clip * gain, (int(sample_rate * 0.025), int(sample_rate * 0.075)))
    pcm = np.round(padded * 32767).astype('<i2')
    with wave.open(str(out / (name + '.wav')), 'wb') as wav:
        wav.setparams((1, 2, sample_rate, 0, 'NONE', 'not compressed'))
        wav.writeframes(pcm.tobytes())
    print(f'{name}: {len(pcm) / sample_rate:.2f}s, {20*np.log10(np.max(np.abs(padded))):.1f} dBFS peak')
