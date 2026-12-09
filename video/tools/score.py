"""Original score for the Shipshape tour, synthesized from scratch (no samples, no outside audio).

Bright and clean, in the spirit of a product film: plucked arpeggios, a warm pad, a round sub bass,
a tight kick, soft claps and a shaker. 108 BPM, chords Cmaj9 - Am9 - Fmaj7 - G6, one bar each.
The open and the end are just pluck and pad; the beat comes in when the plugin appears.
Writes assets/score.wav (48 kHz stereo). Run: python3 tools/score.py   (needs numpy), then bring it to about -17 LUFS:
  ffmpeg -i assets/score.wav -af "volume=6dB,alimiter=limit=0.89:level=false" out.wav
"""
import wave
from pathlib import Path

import numpy as np

SR = 48000
LENGTH = 56.0
BPM = 108.0
BEAT = 60.0 / BPM
BAR = 4 * BEAT
N = int(SR * LENGTH)
rng = np.random.default_rng(11)  # fixed seed: the same file every time

CUTS = [5, 10, 18, 23, 29, 37, 42, 47, 51]  # scene starts
CLICK = 29 + 3.9                             # the fixed result appears
BEAT_IN, BEAT_OUT = 10.0, 51.0               # drums play here
CLAPS_IN = 18.0
CHORDS = [  # (bass, chord tones) as MIDI notes
    (36, [60, 64, 67, 71, 74]),   # Cmaj9
    (33, [57, 60, 64, 67, 71]),   # Am9
    (29, [57, 60, 64, 65, 69]),   # Fmaj7
    (31, [55, 59, 62, 64, 67]),   # G6
]


def hz(m):
    return 440.0 * 2 ** ((m - 69) / 12)


def add(buf, start, sig, gain=1.0):
    i = int(start * SR)
    if i >= len(buf):
        return
    j = min(len(buf), i + len(sig))
    buf[i:j] += gain * sig[: j - i]


def lowpass(x, cutoff):
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1 / SR)
    X *= 1 / np.sqrt(1 + (f / cutoff) ** 4)
    return np.fft.irfft(X, len(x))


def highpass(x, cutoff):
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1 / SR)
    X *= 1 / np.sqrt(1 + (cutoff / np.maximum(f, 1)) ** 4)
    return np.fft.irfft(X, len(x))


def pluck(f, dur=0.9):
    n = int(dur * SR)
    t = np.arange(n) / SR
    s = np.zeros(n)
    for k, a in [(1, 1.0), (2, 0.45), (3, 0.22), (4, 0.1), (6, 0.04)]:
        s += a * np.sin(2 * np.pi * f * k * t) * np.exp(-t * (4.5 + 3.5 * k))
    s *= np.minimum(1, t / 0.003)
    return s


def pad(freqs, dur):
    n = int(dur * SR)
    t = np.arange(n) / SR
    s = np.zeros(n)
    for f in freqs:
        for d in (-0.12, 0.0, 0.12):  # light detune for width
            ph = 2 * np.pi * f * (1 + d / 100) * t
            s += np.sin(ph) + 0.3 * np.sin(2 * ph) + 0.12 * np.sin(3 * ph)
    env = np.minimum(1, t / 0.35) * np.minimum(1, (dur - t) / 0.4)
    return s * env / (3 * len(freqs))


def sub(f, dur):
    n = int(dur * SR)
    t = np.arange(n) / SR
    s = np.sin(2 * np.pi * f * t) + 0.18 * np.sin(4 * np.pi * f * t)
    return s * np.minimum(1, t / 0.01) * np.exp(-t * 1.6) * np.minimum(1, (dur - t) / 0.05)


def kick():
    n = int(0.35 * SR)
    t = np.arange(n) / SR
    f = 48 + 90 * np.exp(-t * 32)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 9)


def clap():
    n = int(0.25 * SR)
    t = np.arange(n) / SR
    noise = highpass(rng.standard_normal(n), 900)
    env = np.exp(-t * 22) * (1 + 0.6 * (np.sin(2 * np.pi * 90 * t) > 0) * (t < 0.03))
    return noise * env


def shaker():
    n = int(0.08 * SR)
    t = np.arange(n) / SR
    return highpass(rng.standard_normal(n), 6000) * np.exp(-t * 60) * np.minimum(1, t / 0.008)


def swell(dur, up=True):
    n = int(dur * SR)
    t = np.arange(n) / SR
    noise = lowpass(highpass(rng.standard_normal(n), 400), 5000)
    env = (t / dur) ** 2 if up else np.exp(-t * 4)
    return noise * env


L = np.zeros(N)
R = np.zeros(N)
music = np.zeros(N)
drums = np.zeros(N)

bars = int(LENGTH / BAR) + 1
for b in range(bars):
    t0 = b * BAR
    bass, tones = CHORDS[b % 4]
    add(music, t0, pad([hz(m) for m in tones[:4]], BAR + 0.3), 0.32)
    # pluck arpeggio, 8th notes, pattern climbs then turns
    order = [0, 2, 4, 3, 1, 3, 4, 2]
    for i, k in enumerate(order):
        st = t0 + i * BEAT / 2
        add(L if i % 2 else R, st, pluck(hz(tones[k] + 12)), 0.20)
        add(R if i % 2 else L, st + 0.18, pluck(hz(tones[k] + 12)), 0.06)  # soft echo
    if BEAT_IN <= t0 < BEAT_OUT:
        add(music, t0, sub(hz(bass), BEAT * 1.4), 0.55)
        add(music, t0 + 2.5 * BEAT, sub(hz(bass), BEAT * 1.4), 0.4)

# drums
t = 0.0
step = BEAT / 4
i = 0
while t < LENGTH:
    if BEAT_IN <= t < BEAT_OUT:
        if i % 4 == 0:
            add(drums, t, kick(), 0.75)
        if t >= CLAPS_IN and i % 16 in (4, 12):
            add(drums, t, clap(), 0.16)
        add(drums, t, shaker(), 0.05 if i % 2 else 0.028)
    t += step
    i += 1

# sidechain-style ducking of pad and bass under the kick
duck = np.ones(N)
k = 0.0
while k < LENGTH:
    if BEAT_IN <= k < BEAT_OUT:
        i0 = int(k * SR)
        n = int(0.22 * SR)
        seg = 1 - 0.45 * np.exp(-np.arange(n) / SR * 14)
        duck[i0:i0 + n] = np.minimum(duck[i0:i0 + n], seg[: N - i0] if i0 + n > N else seg)
    k += BEAT
music *= duck

# transitions: a short swell into the beat, soft air on cuts, a bright tick on the fixed result
add(music, BEAT_IN - 2.0, swell(2.0), 0.05)
for c in CUTS:
    if c != BEAT_IN:
        add(music, c - 0.6, swell(0.6), 0.018)
tick = pluck(hz(96), 0.5)
add(music, CLICK, tick, 0.18)
add(music, CLICK + 0.09, pluck(hz(100), 0.5), 0.14)

# final chord rings out
add(music, BEAT_OUT, pad([hz(m) for m in [48, 60, 64, 67, 71, 74]], LENGTH - BEAT_OUT), 0.35)

# small room
ir_n = int(1.2 * SR)
ir = rng.standard_normal(ir_n) * np.exp(-np.arange(ir_n) / SR * 4.5)
ir = lowpass(np.concatenate([ir, np.zeros(N - ir_n)]), 4000)[:ir_n]
def verb(x):
    size = 1 << int(np.ceil(np.log2(len(x) + ir_n)))
    return np.fft.irfft(np.fft.rfft(x, size) * np.fft.rfft(ir, size), size)[: len(x)] * 0.012

mono = music + drums
L = L + mono + verb(L + music)
R = R + mono + verb(R + music)

# fade in/out, normalize to a calm peak
env = np.ones(N)
env[: int(0.4 * SR)] = np.linspace(0, 1, int(0.4 * SR))
fo = int(2.5 * SR)
env[-fo:] = np.linspace(1, 0, fo) ** 1.5
L *= env
R *= env
peak = max(np.abs(L).max(), np.abs(R).max())
L, R = L / peak * 0.5, R / peak * 0.5

out = Path(__file__).resolve().parent.parent / "assets" / "score.wav"
data = (np.stack([L, R], 1) * 32767).astype("<i2")
with wave.open(str(out), "wb") as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(SR)
    w.writeframes(data.tobytes())
print("wrote", out)
