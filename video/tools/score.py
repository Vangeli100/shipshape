"""Original score for the Shipshape tour, synthesized from scratch (no samples, no outside audio).

Calm and warm, to sit under a tutorial: soft electric-piano notes, a slow pad, a round bass and light brushed
hats. 84 BPM, chords Fmaj7 - Am7 - Cmaj7 - G6, one bar each. Mixed quiet on purpose.
Writes assets/score.wav (48 kHz stereo). Run: python3 tools/score.py   (needs numpy)
"""
import wave
from pathlib import Path

import numpy as np

SR = 48000
LENGTH = 87.0
BPM = 84.0
BEAT = 60.0 / BPM
BAR = 4 * BEAT
N = int(SR * LENGTH)
rng = np.random.default_rng(7)  # fixed seed: the same file every time

# Scene starts in the video, and on-screen moments that get a soft sound.
CUTS = [7, 12, 25, 35, 43, 53, 60, 68, 74, 81]
CLICKS = [12 + 10.6, 43 + 4.3]  # Shipshape button in the toolbar, Fix all in the preview
POP = 43 + 4.7  # the result appears
GROOVE = (12.0, 74.0)  # bass and hats play here; the hook, the safety scene and the end stay open


def t_axis(n):
    return np.arange(n) / SR


def fade_env(n, attack, release):
    e = np.ones(n)
    na, nr = min(int(attack * SR), n), min(int(release * SR), n)
    e[:na] = np.linspace(0, 1, na, endpoint=False)
    if nr:
        e[-nr:] *= np.linspace(1, 0, nr)
    return e


def note_hz(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


def lowpass(x, cutoff):
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1 / SR)
    return np.fft.irfft(X / np.sqrt(1 + (f / cutoff) ** 4), len(x))


def highpass(x, cutoff):
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1 / SR)
    return np.fft.irfft(X / np.sqrt(1 + (cutoff / np.maximum(f, 1e-3)) ** 4), len(x))


def place(buf, sig, start):
    i = int(start * SR)
    if i >= len(buf):
        return
    j = min(len(buf), i + len(sig))
    buf[i:j] += sig[: j - i]


def pad_voice(hz, dur):
    n = int(dur * SR)
    t = t_axis(n)
    x = np.zeros(n)
    for det in (-0.05, 0.0, 0.05):  # detuned triangles: softer than saws
        ph = (hz * 2 ** (det / 12) * t) % 1.0
        x += 2 * np.abs(2 * ph - 1) - 1
    return lowpass(x / 3, 900) * fade_env(n, 1.2, 1.4)


def epiano(hz, dur=1.6, vel=1.0):
    """Soft electric piano: sine plus a quick bell partial, gentle attack, long decay."""
    n = int(dur * SR)
    t = t_axis(n)
    x = np.sin(2 * np.pi * hz * t) + 0.18 * np.sin(2 * np.pi * 3 * hz * t) * np.exp(-t * 9)
    x *= 1 + 0.05 * np.sin(2 * np.pi * 5 * t)
    return x * np.exp(-t * 2.2) * fade_env(n, 0.008, 0.25) * vel


def bass_note(hz, dur):
    n = int(dur * SR)
    return np.sin(2 * np.pi * hz * t_axis(n)) * fade_env(n, 0.03, 0.2)


def soft_kick():
    n = int(0.35 * SR)
    t = t_axis(n)
    f = 50 + 60 * np.exp(-t * 28)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 10)


def brush():
    n = int(0.12 * SR)
    t = t_axis(n)
    return highpass(rng.standard_normal(n), 6000) * np.exp(-t * 35) * fade_env(n, 0.01, 0.02)


def whoosh(dur=0.8):
    n = int(dur * SR)
    t = t_axis(n)
    return lowpass(highpass(rng.standard_normal(n), 400), 2500) * np.sin(np.pi * t / dur) ** 2


def click():
    n = int(0.04 * SR)
    t = t_axis(n)
    return np.sin(2 * np.pi * 1800 * t) * np.exp(-t * 180)


def chime():
    return epiano(note_hz(84), 1.2, 0.6) + epiano(note_hz(91), 1.2, 0.35)


CHORDS = [[53, 57, 60, 64], [57, 60, 64, 67], [48, 52, 55, 59], [55, 59, 62, 64]]
ROOTS = [41, 45, 36, 43]
MELODY = [[0, None, 2, None, 3, None, 2, 1], [0, None, 1, None, 3, 2, None, None]]  # chord-tone index per eighth

pad, keys, bass, drums, sfx = (np.zeros(N) for _ in range(5))
END_MUSIC = 81.0

b = 0
while b * BAR < END_MUSIC:
    start = b * BAR
    ch = CHORDS[b % 4]
    for m in ch:
        place(pad, pad_voice(note_hz(m), BAR + 1.4) * 0.11, start)
    for k, idx in enumerate(MELODY[(b // 2) % 2]):
        tt = start + k * BEAT / 2
        if idx is None or tt >= END_MUSIC:
            continue
        place(keys, epiano(note_hz(ch[idx] + 12), vel=0.10 if tt < 7 else 0.13), tt)
    if GROOVE[0] <= start < GROOVE[1]:
        root = ROOTS[b % 4]
        place(bass, bass_note(note_hz(root), 2 * BEAT) * 0.22, start)
        place(bass, bass_note(note_hz(root), 1.5 * BEAT) * 0.16, start + 2.5 * BEAT)
    b += 1

kick_times = []
for i in range(int(LENGTH / BEAT)):
    tt = i * BEAT
    if GROOVE[0] <= tt < GROOVE[1]:
        if i % 4 in (0, 2):
            place(drums, soft_kick() * 0.28, tt)
            kick_times.append(tt)
        place(drums, brush() * 0.035, tt + BEAT / 2)

# a resolving chord for the logo
for m in CHORDS[0] + [65, 72]:
    place(pad, pad_voice(note_hz(m), 5.5) * 0.12, 81.0)
place(keys, epiano(note_hz(77), 3.0, 0.16), 81.2)
place(bass, bass_note(note_hz(41), 4.0) * 0.2, 81.0)

for c in CUTS:
    place(sfx, whoosh() * 0.035, c - 0.5)
for c in CLICKS:
    place(sfx, click() * 0.12, c)
place(sfx, chime() * 0.12, POP)

duck = np.ones(N)  # gentle sidechain so the pad breathes with the kick
dn = int(0.4 * SR)
curve = 1 - 0.3 * np.exp(-np.linspace(0, 5, dn))
for kt in kick_times:
    i = int(kt * SR)
    j = min(N, i + dn)
    duck[i:j] = np.minimum(duck[i:j], curve[: j - i])


def reverb(x, seed):
    r = np.random.default_rng(seed)
    n = int(2.4 * SR)
    ir = lowpass(r.standard_normal(n) * np.exp(-t_axis(n) * 2.4), 5000)
    size = 1 << int(np.ceil(np.log2(len(x) + n)))
    y = np.fft.irfft(np.fft.rfft(x, size) * np.fft.rfft(ir, size), size)[: len(x)]
    return y / np.max(np.abs(ir)) * 0.02


dry = pad * duck + bass + keys + drums + sfx
wet_src = keys + pad * 0.5
L = dry + reverb(wet_src, 11) + 0.12 * np.roll(keys, int(0.009 * SR))
R = dry + reverb(wet_src, 12) - 0.04 * keys
stereo = np.stack([L, R], axis=1)
fi, fo = int(1.0 * SR), int(4.0 * SR)
stereo[:fi] *= np.linspace(0, 1, fi)[:, None]
stereo[-fo:] *= np.linspace(1, 0, fo)[:, None] ** 1.5
stereo *= 0.35 / np.max(np.abs(stereo))  # quiet: a bed under the video, not a track

out = Path(__file__).resolve().parent.parent / "assets" / "score.wav"
with wave.open(str(out), "wb") as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(SR)
    w.writeframes((stereo * 32767).astype(np.int16).tobytes())
print("wrote", out, f"{LENGTH:.0f}s")
