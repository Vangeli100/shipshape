"""Original score for the Shipshape tour, synthesized from scratch (no samples, no outside audio).

Writes assets/score.wav: 57 s, 48 kHz stereo. 120 BPM, chords Fmaj7 - Am7 - Cmaj7 - G6, one bar each.
Music sits under the edit: quiet intro for the hook, drums in at the install steps, full groove for the demo,
a breakdown for "is it safe", a last chord for the logo. Sound effects land on the cuts and clicks.

Run: python3 tools/score.py   (needs numpy)
"""
import wave
from pathlib import Path

import numpy as np

SR = 48000
LENGTH = 57.0
BPM = 120.0
BEAT = 60.0 / BPM
BAR = 4 * BEAT
N = int(SR * LENGTH)
rng = np.random.default_rng(7)  # fixed seed: the same file every time

# Scene cuts in the video (seconds) and the moments on screen that get a sound.
CUTS = [6, 17, 29, 37, 45, 52]
CLICKS = [6 + 9.0, 29 + 2.75]  # Shipshape button in the toolbar, Fix all in the preview
POP = 29 + 3.2  # result appears
HIT = 17 + 5.25  # "Not safe to launch yet."

def t_axis(n):
    return np.arange(n) / SR

def env_adsr(n, a, d, s, r):
    e = np.ones(n) * s
    na, nd, nr = int(a * SR), int(d * SR), int(r * SR)
    na = min(na, n)
    e[:na] = np.linspace(0, 1, na, endpoint=False)
    nd = min(nd, n - na)
    e[na:na + nd] = np.linspace(1, s, nd, endpoint=False)
    if nr > 0 and nr < n:
        e[-nr:] *= np.linspace(1, 0, nr)
    return e

def note_hz(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)

def lowpass_fast(x, cutoff):
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1 / SR)
    H = 1 / np.sqrt(1 + (f / cutoff) ** 4)  # 2nd-order-like magnitude response
    return np.fft.irfft(X * H, len(x))

def highpass_fast(x, cutoff):
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1 / SR)
    H = 1 / np.sqrt(1 + (cutoff / np.maximum(f, 1e-3)) ** 4)
    return np.fft.irfft(X * H, len(x))

def place(buf, sig, start):
    i = int(start * SR)
    if i >= len(buf):
        return
    j = min(len(buf), i + len(sig))
    buf[i:j] += sig[: j - i]

# --- instruments --------------------------------------------------------------
def pad_voice(hz, dur):
    n = int(dur * SR)
    t = t_axis(n)
    x = np.zeros(n)
    for det in (-0.07, 0.0, 0.07):  # three detuned saws, softened
        f = hz * 2 ** (det / 12)
        ph = (f * t) % 1.0
        x += 2 * ph - 1
    x = lowpass_fast(x / 3, 1400)
    return x * env_adsr(n, 0.6, 0.4, 0.8, 0.8)

def pluck(hz, dur=0.5):
    n = int(dur * SR)
    t = t_axis(n)
    x = np.sin(2 * np.pi * hz * t) + 0.35 * np.sin(2 * np.pi * 2 * hz * t) * np.exp(-t * 18)
    return x * np.exp(-t * 7) * env_adsr(n, 0.004, 0.0, 1.0, 0.05)

def bass_note(hz, dur):
    n = int(dur * SR)
    t = t_axis(n)
    x = np.sin(2 * np.pi * hz * t) + 0.25 * np.tanh(3 * np.sin(2 * np.pi * hz * t))
    return x * env_adsr(n, 0.01, 0.15, 0.7, 0.08)

def kick():
    n = int(0.45 * SR)
    t = t_axis(n)
    f = 46 + 110 * np.exp(-t * 32)
    ph = 2 * np.pi * np.cumsum(f) / SR
    x = np.sin(ph) * np.exp(-t * 7.5)
    x += 0.25 * lowpass_fast(rng.standard_normal(n), 2500) * np.exp(-t * 160)  # beater, soft
    return np.tanh(1.6 * x)

def hat(open_=False):
    n = int((0.22 if open_ else 0.06) * SR)
    t = t_axis(n)
    x = highpass_fast(rng.standard_normal(n), 7000)
    return x * np.exp(-t * (14 if open_ else 70))

def clap():
    n = int(0.3 * SR)
    t = t_axis(n)
    x = highpass_fast(lowpass_fast(rng.standard_normal(n), 5000), 900)
    e = np.zeros(n)
    for off in (0.0, 0.011, 0.023):
        k = int(off * SR)
        e[k:] += np.exp(-t[: n - k] * 38)
    e += 0.4 * np.exp(-t * 9)
    return x * e * 0.5

def whoosh(dur=0.55):
    n = int(dur * SR)
    t = t_axis(n)
    x = rng.standard_normal(n)
    # rising band: low-pass cutoff sweeps up, then a fast fall-off at the cut
    out = np.zeros(n)
    steps = 12
    seg = n // steps
    for k in range(steps):
        cut = 300 * (14 ** (k / steps))
        piece = lowpass_fast(x, cut)[k * seg:(k + 1) * seg]
        out[k * seg:(k + 1) * seg] = piece
    e = (t / dur) ** 2.2
    return highpass_fast(out, 150) * e

def click():
    n = int(0.05 * SR)
    t = t_axis(n)
    return (np.sin(2 * np.pi * 2400 * t) * 0.6 + rng.standard_normal(n) * 0.3) * np.exp(-t * 160)

def pop():
    n = int(0.25 * SR)
    t = t_axis(n)
    f = 520 + 380 * np.exp(-t * 30)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 16)

def boom():
    n = int(1.6 * SR)
    t = t_axis(n)
    f = 38 + 60 * np.exp(-t * 6)
    x = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 2.4)
    return np.tanh(1.4 * x)

# --- arrangement --------------------------------------------------------------
# Fmaj7, Am7, Cmaj7, G6 (midi), one chord per bar.
CHORDS = [[53, 57, 60, 64], [57, 60, 64, 67], [48, 52, 55, 59], [55, 59, 62, 64]]
ROOTS = [41, 45, 36, 43]

pad = np.zeros(N)
arp = np.zeros(N)
bass = np.zeros(N)
drums = np.zeros(N)
sfx = np.zeros(N)

bars = int(np.ceil(LENGTH / BAR))
for b in range(bars):
    start = b * BAR
    if start >= 53.0:
        break
    ch = CHORDS[b % 4]
    for m in ch:
        place(pad, pad_voice(note_hz(m), BAR + 0.6) * 0.16, start)
    # arpeggio: sixteenth-note pattern over the chord an octave up, from the hook on
    pattern = [0, 2, 1, 3, 2, 1, 3, 2]
    for k in range(8):
        tt = start + k * BEAT / 2
        if tt >= 52.0:
            break
        m = ch[pattern[k]] + 12
        vel = 0.10 if tt < 6 else 0.13
        place(arp, pluck(note_hz(m)) * vel, tt)
    # bass from the install steps, off during the safe breakdown
    if 6 <= start < 45:
        root = ROOTS[b % 4]
        for k, (off, length) in enumerate([(0, 0.9), (1.5 * BEAT, 0.4), (2 * BEAT, 0.9), (3.5 * BEAT, 0.35)]):
            place(bass, bass_note(note_hz(root), length) * 0.32, start + off)

beats = int(LENGTH / BEAT)
kick_times = []
for i in range(beats):
    tt = i * BEAT
    if 6 <= tt < 45 or 48.5 <= tt < 52:  # drums out for the breakdown, back for the build into the logo
        place(drums, kick() * 0.55, tt)
        kick_times.append(tt)
        if 17 <= tt < 45 and i % 2 == 1:
            place(drums, clap() * 0.5, tt)
    if 6 <= tt < 45:
        place(drums, hat() * 0.07, tt + BEAT / 2)
        if 17 <= tt:
            place(drums, hat() * 0.045, tt + BEAT / 4)
            place(drums, hat() * 0.045, tt + 3 * BEAT / 4)

# last chord on the logo, rings out
for m in CHORDS[0] + [65]:
    place(pad, pad_voice(note_hz(m), 4.8) * 0.18, 52.0)
place(arp, pluck(note_hz(72), 2.0) * 0.18, 52.0)
place(bass, bass_note(note_hz(41), 3.5) * 0.36, 52.0)

for c in CUTS:
    place(sfx, whoosh() * 0.12, c - 0.55)
for c in CLICKS:
    place(sfx, click() * 0.35, c)
place(sfx, pop() * 0.3, POP)
place(sfx, boom() * 0.55, HIT)
place(sfx, boom() * 0.5, 52.0)

# sidechain: pad and bass duck under each kick
duck = np.ones(N)
dn = int(0.32 * SR)
curve = 1 - 0.55 * np.exp(-np.linspace(0, 5, dn))
for kt in kick_times:
    i = int(kt * SR)
    j = min(N, i + dn)
    duck[i:j] = np.minimum(duck[i:j], curve[: j - i])

music_mono = (pad + bass) * duck + arp
# small room: convolve with a short decaying noise tail, mixed in stereo with different seeds
def reverb(x, seed):
    r = np.random.default_rng(seed)
    n = int(1.8 * SR)
    t = t_axis(n)
    ir = r.standard_normal(n) * np.exp(-t * 3.2)
    ir = lowpass_fast(ir, 6000)
    size = 1 << int(np.ceil(np.log2(len(x) + n)))
    y = np.fft.irfft(np.fft.rfft(x, size) * np.fft.rfft(ir, size), size)[: len(x)]
    return y / np.max(np.abs(ir)) * 0.012

wetL = reverb(arp + pad * 0.6, 11)
wetR = reverb(arp + pad * 0.6, 12)
L = music_mono + drums + sfx + wetL
R = music_mono + drums + sfx + wetR
# arp slightly wider
L += 0.15 * np.roll(arp, int(0.011 * SR))
R -= 0.05 * arp

stereo = np.stack([L, R], axis=1)
# fades and loudness
fade_in = int(0.4 * SR)
stereo[:fade_in] *= np.linspace(0, 1, fade_in)[:, None]
fade_out = int(3.0 * SR)
stereo[-fade_out:] *= np.linspace(1, 0, fade_out)[:, None] ** 1.5
stereo = np.tanh(stereo * 1.1)
stereo *= 0.6 / np.max(np.abs(stereo))  # peak about -4.4 dBFS; music sits under a silent edit

out = Path(__file__).resolve().parent.parent / "assets" / "score.wav"
pcm = (stereo * 32767).astype(np.int16)
with wave.open(str(out), "wb") as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(SR)
    w.writeframes(pcm.tobytes())
print("wrote", out, f"{LENGTH:.0f}s")
