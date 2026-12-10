"""Render the match voice bank with Kokoro-82M v1.0 ONNX.

Use Python with numpy, onnxruntime, misaki[en] and spaCy's en_core_web_sm.
MODEL_DIR contains model.onnx, vocab.json (the Kokoro config), and the
voice .bin files listed in apple/AudioSources/README.md.
"""
import argparse
import json
from pathlib import Path
import wave

from misaki import en, espeak
from num2words import num2words
import numpy as np
from onnxruntime import InferenceSession, SessionOptions


APPLE = Path(__file__).resolve().parents[1]
APP = APPLE / "SwipeTennis"
RATE = 24000
UMPIRE = "af_heart"
PLAYER_A = "af_bella"
PLAYER_B = "af_nova"
MALE_UMPIRE = "am_michael"
MALE_PLAYER_A = "am_liam"
MALE_PLAYER_B = "am_fenrir"
MAX_WHOLE_SCORE = 12
UNITS = ("zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten")

OPENING = {
    "toss-question": ("Heads or tails?", 0.99),
    "toss-heads": ("Heads!", 1.01),
    "toss-tails": ("Tails!", 1.01),
    "out-call": ("Out!", 1.08),
}
CALLS = {
    "love-all": ("Love all.", 1.00),
    "one-love": ("One, love.", 1.01),
    "love": ("Love.", 1.04),
    "all": ("All.", 1.04),
    "games": ("Games.", 1.05),
    "deuce": ("Deuce.", 0.98),
    "advantage": ("Advantage.", 1.02),
    "advantage-server": ("Advantage, server.", 1.02),
    "advantage-receiver": ("Advantage, receiver.", 1.02),
    "player-one": ("Player one.", 1.03),
    "player-two": ("Player two.", 1.03),
    "match-point": ("Match point.", 1.00),
    "set-point": ("Set point.", 1.00),
    "game-point": ("Game point.", 1.00),
    "break-point": ("Break point.", 1.00),
    "won-match": ("Won the match!", 1.00),
    "set": ("Set.", 1.06),
    "first-serve": ("First serve.", 1.03),
    "second-serve": ("Second serve.", 1.03),
    "match-tiebreak": ("Ten point match tie-break. Win by two.", 1.02),
    "set-tiebreak": ("Set tie-break. First to seven, win by two.", 1.02),
    "double-fault": ("Double fault.", 1.04),
    "good-luck-both": ("Good luck to you both!", 1.04),
    "network-restart": ("Net. Restarting point. First serve.", 1.04),
    "match-set": ("Game, set, and match!", 0.98),
    "match-game": ("Game and match!", 0.98),
    "match-tiebreak-end": ("Tie-break and match!", 0.98),
}
GREETINGS = {
    "good-match-female": ("Great match!", PLAYER_A, 1.00),
    "well-played-female": ("Thanks. Well played!", PLAYER_B, 1.04),
}
MALE_CLIPS = (
    (APP / "Audio/toss-question-male.wav", "Heads or tails?", 1.00, MALE_UMPIRE),
    (APP / "Audio/toss-heads-male.wav", "Heads!", 1.03, MALE_UMPIRE),
    (APP / "Audio/toss-tails-male.wav", "Tails!", 1.03, MALE_UMPIRE),
    (APP / "Audio/umpire-good-luck-both-male.wav", "Good luck to you both!", 1.05, MALE_UMPIRE),
    (APP / "Audio/good-match-male.wav", "Great match!", 1.00, MALE_PLAYER_A),
    (APP / "Audio/well-played-male.wav", "Thanks. Well played!", 1.05, MALE_PLAYER_B),
)
AUDITION = (
    (APP / "toss-question.wav", *OPENING["toss-question"], UMPIRE),
    (APP / "toss-heads.wav", *OPENING["toss-heads"], UMPIRE),
    (APP / "Audio/umpire-good-luck-both.wav", *CALLS["good-luck-both"], UMPIRE),
    (APP / "Audio/umpire-thirty-fifteen.wav", "Thirty, fifteen.", 1.02, UMPIRE),
    (APP / "Audio/umpire-deuce.wav", *CALLS["deuce"], UMPIRE),
    (APP / "Audio/NumericScores/score-7-6.wav", "Seven, six.", 1.02, UMPIRE),
    (APP / "out-call.wav", *OPENING["out-call"], UMPIRE),
    (APP / "Audio/umpire-match-set.wav", *CALLS["match-set"], UMPIRE),
    (APP / "Audio/good-match-female.wav", "Great match!", 1.00, PLAYER_A),
    (APP / "Audio/well-played-female.wav", "Thanks. Well played!", 1.04, PLAYER_B),
)


class Renderer:
    def __init__(self, assets):
        self.vocab = json.loads((assets / "vocab.json").read_text())["vocab"]
        self.voices = {
            voice: np.fromfile(assets / (voice + ".bin"), dtype=np.float32).reshape(-1, 1, 256)
            for voice in (UMPIRE, PLAYER_A, PLAYER_B, MALE_UMPIRE, MALE_PLAYER_A, MALE_PLAYER_B)
        }
        self.phonemes = en.G2P(trf=False, british=False, fallback=espeak.EspeakFallback(british=False))
        options = SessionOptions()
        options.intra_op_num_threads = 2
        self.model = InferenceSession(str(assets / "model.onnx"), sess_options=options, providers=["CPUExecutionProvider"])

    def speech(self, text, speed, voice):
        phonemes, _ = self.phonemes(text)
        ids = [self.vocab[symbol] for symbol in phonemes]
        samples = self.model.run(None, {
            "input_ids": np.asarray([[0, *ids, 0]], dtype=np.int64),
            "style": self.voices[voice][len(ids)],
            "speed": np.asarray([speed], dtype=np.float32),
        })[0].flatten()
        assert np.isfinite(samples).all(), text
        active = np.flatnonzero(np.abs(samples) > 0.0015)
        clip = samples[max(0, active[0]-600):active[-1]+840].copy()
        clip -= clip.mean()
        fade = np.linspace(0, 1, 144)
        clip[:len(fade)] *= fade
        clip[-len(fade):] *= fade[::-1]
        frames = clip[:len(clip)//240*240].reshape(-1, 240)
        levels = np.sqrt(np.mean(frames**2, axis=1))
        rms = np.sqrt(np.mean(levels[levels > levels.max()*0.125]**2))
        gain = min(10**(-18/20)/rms, 10**(-2/20)/np.max(np.abs(clip)))
        return np.pad(clip*gain, (360, 1200))


def write(path, clip):
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as wav:
        wav.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        wav.writeframes(np.round(clip*32767).astype("<i2").tobytes())


LOBBY_QUOTES = (
    "I will control the controllable, which is giving one hundred percent, having the right attitude, fighting for every ball.",
    "Tennis is a sport that can change in just one point. One point can change the match completely, turn around everything.",
    "Freed from the thoughts of winning, I instantly play better. I stop thinking, start feeling. My shots become a half-second quicker, my decisions become the product of instinct rather than logic.",
    "Just being steady, playing every point like it really matters, I think has been working.",
    "It almost switches the mind off, so that I can play more instinctive tennis.",
    "I just locked in and told myself no ball was getting past me!",
    "I got back on my toes, stayed light on my feet, and started targeting the open court!",
)


def lobby_bank():
    for role, voice, speed in (("male", MALE_PLAYER_A, 1.00), ("female", PLAYER_A, 1.07)):
        for index, text in enumerate(LOBBY_QUOTES, 1):
            yield APP / "Audio" / f"lobby-{role}-{index}.wav", text, speed, voice


MATCH_OPENERS = (
    "One point at a time. Let’s play the first one.",
    "Fresh balls, fresh start. Enjoy the hit.",
    "Here’s to good rallies and kind net cords.",
    "Take a breath. The first ball can wait.",
    "Ready when you are. Play your game.",
    "Trust your swing. Let’s see where it takes you.",
    "The lines are there if you fancy them.",
    "Settle in and make each other run.",
    "Feet light, eyes up. Let’s get going.",
    "You’ve got the whole court. Enjoy it.",
)
HANDSHAKE_WINNERS = (
    "That was fun. Thanks for the hit!",
    "Good match! I had to earn that one.",
    "Well played! I’d happily play that one again.",
    "Good match! I’m glad we got to play.",
    "Thanks for the hit! I needed the run.",
    "That was good tennis. Let’s do it again sometime.",
    "Well played! I think the ball’s earned a break.",
    "Good match! My strings can take five now.",
    "Good to see you across the net. Well played!",
    "Thanks for the match. I’d book that court again.",
)
HANDSHAKE_REPLIES = (
    "Thanks. Well played.",
    "You earned it. See you next time.",
    "I’d be up for a rematch. Well played.",
    "Glad we got to play.",
    "Good match. Thanks for playing.",
    "Nicely done. See you out here again.",
    "Congratulations. I enjoyed the hit.",
    "You played well today. All the best.",
    "Nice work today. Take care.",
    "Well played. The next one starts at love all.",
)


def render_match_bank(renderer, audio, manifest):
    def line(name, words, speed, voice):
        clip = renderer.speech(words, speed, voice)
        write(audio / f"{name}.wav", clip)
        print(f"{name}: {len(clip)/RATE:.2f}s")
        return len(clip)

    opening_frames = max(line(f"match-open-{number}", words, 1.05, MALE_UMPIRE)
                         for number, words in enumerate(MATCH_OPENERS, 1))
    line("match-open-love-all", "Love all.", 1.00, MALE_UMPIRE)

    rows = ["// Generated by Tools/render_score_voice.py.", "enum MatchVoiceLines {",
            f"  static let openingCount = {len(MATCH_OPENERS)}",
            f"  static let openingDuration = {opening_frames}.0 / {RATE}.0"]
    for role, lines, male_voice, female_voice, male_speed, female_speed in (
        ("winner", HANDSHAKE_WINNERS, MALE_PLAYER_A, PLAYER_A, 1.06, 1.11),
        ("reply", HANDSHAKE_REPLIES, MALE_PLAYER_B, PLAYER_B, 0.98, 1.04),
    ):
        rows.append(f"  static let {role}: [HandshakeLine] = [")
        for number, words in enumerate(lines, 1):
            name = f"handshake-{role}-{number}"
            male = line(f"{name}-male", words, male_speed, male_voice)
            female = line(f"{name}-female", words, female_speed, female_voice)
            quoted = json.dumps(words, ensure_ascii=False)
            rows.append(f'    .init(words: {quoted}, name: "{name}", maleFrames: {male}, femaleFrames: {female}),')
        rows.append("  ]")
    manifest.write_text("\n".join([*rows, "}", ""]), encoding="utf-8")


def bank():
    yield from lobby_bank()
    for name, (text, speed) in OPENING.items():
        yield APP / (name + ".wav"), text, speed, UMPIRE
    for name, (text, speed) in CALLS.items():
        yield APP / "Audio" / ("umpire-" + name + ".wav"), text, speed, UMPIRE
    for name, (text, voice, speed) in GREETINGS.items():
        yield APP / "Audio" / (name + ".wav"), text, speed, voice
    yield from MALE_CLIPS

    for count in (*range(1, 20), *range(20, 100, 10)):
        name = UNITS[count] if count < len(UNITS) else str(count)
        yield APP / "Audio" / ("Count-" + name + ".wav"), num2words(count) + ".", 1.05, UMPIRE
    for word in ("zero", "hundred", "thousand", "million", "billion", "trillion", "quadrillion", "quintillion"):
        yield APP / "Audio" / ("Count-" + word + ".wav"), word.capitalize() + ".", 1.05, UMPIRE

    points = ("love", "fifteen", "thirty", "forty")
    for first in points:
        for second in points:
            if first == second and first in ("love", "forty"):
                continue
            second = "all" if first == second else second
            name = f"umpire-{first}-{second}.wav"
            text = f"{first} all." if second == "all" else f"{first}, {second}."
            yield APP / "Audio" / name, text.capitalize(), 1.02, UMPIRE

    for first in range(MAX_WHOLE_SCORE + 1):
        for second in range(MAX_WHOLE_SCORE + 1):
            a = "love" if first == 0 else num2words(first)
            b = "love" if second == 0 else num2words(second)
            text = f"{a} all." if a == b else f"{a}, {b}."
            yield APP / "Audio/NumericScores" / f"score-{first}-{second}.wav", text.capitalize(), 1.02, UMPIRE


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model_dir", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--audition", type=Path, help="Render example calls to one WAV without changing the app")
    mode.add_argument("--lobby-only", action="store_true")
    mode.add_argument("--match-only", type=Path, metavar="DIRECTORY", help="Render match dialogue and Swift timing data into DIRECTORY")
    args = parser.parse_args()
    render = Renderer(args.model_dir)
    if args.audition:
        lines = [render.speech(text, speed, voice) for _, text, speed, voice in AUDITION]
        rest = np.zeros(int(RATE*0.38))
        write(args.audition, np.concatenate([np.concatenate((line, rest)) for line in lines]))
    elif args.match_only:
        render_match_bank(render, args.match_only / "MatchVoices", args.match_only / "MatchVoiceLines.swift")
    else:
        for path, text, speed, voice in (lobby_bank() if args.lobby_only else bank()):
            clip = render.speech(text, speed, voice)
            write(path, clip)
            print(f"{path.name}: {len(clip)/RATE:.2f}s")
        if not args.lobby_only:
            render_match_bank(render, APP / "Audio/MatchVoices", APP / "Core/MatchVoiceLines.swift")
