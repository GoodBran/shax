#!/usr/bin/env python3
"""Compose the film's soundtrack: 34 seconds at 120 beats a minute, made from scratch with numpy.

    python3 site/film/music.py out.wav

One beat is half a second and one bar two, so film.html can cut on whole numbers.
"""
import sys
import wave

import numpy as np

RATE = 48000
BEAT = 0.5
LENGTH = 34.0
N = int(LENGTH * RATE)
rng = np.random.default_rng(7)
drums, bass, keys, effects = (np.zeros((N, 2)) for _ in range(4))


def hz(note):
    return 440 * 2 ** ((note - 69) / 12)


def span(seconds):
    return np.arange(int(seconds * RATE)) / RATE


def put(bus, sound, at, gain=1.0, pan=0.0):
    start = int(round(at * RATE))
    if sound.ndim == 1:
        sound = np.stack([sound * min(1, 1 - pan), sound * min(1, 1 + pan)], 1)
    end = min(N, start + len(sound))
    if start < N:
        bus[start:end] += sound[: end - start] * gain


def band(x, low=None, high=None):
    """A soft-edged filter over a whole sound."""
    spectrum = np.fft.rfft(x, axis=0)
    f = np.fft.rfftfreq(len(x), 1 / RATE)
    shape = np.ones_like(f)
    if high:
        shape /= np.sqrt(1 + (f / high) ** 8)
    if low:
        shape *= 1 - 1 / np.sqrt(1 + (f / low) ** 8)
    return np.fft.irfft(spectrum * (shape[:, None] if x.ndim == 2 else shape), len(x), axis=0)


def noise(seconds):
    return rng.standard_normal(int(seconds * RATE))


def saw(f, t, voices=5, detune=0.006):
    out = 0
    for i in range(voices):
        ratio = 1 + detune * (i / (voices - 1) * 2 - 1) if voices > 1 else 1
        phase = (f * ratio * t + rng.random()) % 1
        # Round off the jump, so high notes stay clean.
        step = f * ratio / RATE
        jump = np.where(phase < step, (phase / step - 1) ** 2, 0) - np.where(phase > 1 - step, ((phase - 1) / step + 1) ** 2, 0)
        out = out + 2 * phase - 1 + jump
    return out / voices


def fade(x, attack=0.003, release=0.02):
    a, r = int(attack * RATE), int(release * RATE)
    x = x.copy()
    up, down = np.linspace(0, 1, a), np.linspace(1, 0, r)
    x[:a] *= up[:, None] if x.ndim == 2 else up
    x[-r:] *= down[:, None] if x.ndim == 2 else down
    return x


# Sounds
t = span(0.42)
kick = np.sin(2 * np.pi * (47 * t + 150 / 34 * (1 - np.exp(-34 * t)))) * np.exp(-7.5 * t)
kick = np.tanh(2.3 * kick) + 0.35 * band(noise(0.42), 1800, 9000) * np.exp(-230 * t)
kick = fade(kick, 0.0005, 0.05)

t = span(0.3)
clap = sum(np.where(t >= d, np.exp(-(t - d) * r), 0) for d, r in ((0, 170), (0.011, 170), (0.023, 21)))
clap = fade(np.tanh(1.7 * band(noise(0.3), 850, 7800) * clap), 0.0005)
snare = fade(np.tanh(2 * (0.7 * band(noise(0.17), 1200, 9500) + np.sin(2 * np.pi * 195 * span(0.17)))) * np.exp(-26 * span(0.17)), 0.0005)
hat = fade(band(noise(0.06), 7800) * np.exp(-75 * span(0.06)), 0.0005, 0.01)
open_hat = fade(band(noise(0.24), 6900) * np.exp(-14 * span(0.24)), 0.0005)
click = fade(band(noise(0.03), 1700, 7000) * np.exp(-210 * span(0.03)) + 0.5 * np.sin(2 * np.pi * 1850 * span(0.03)) * np.exp(-150 * span(0.03)), 0.0003, 0.005)


def boom(seconds=2.2):
    t = span(seconds)
    body = np.sin(2 * np.pi * (35 * t + 60 / 9 * (1 - np.exp(-9 * t)))) * np.exp(-2.1 * t)
    air = band(noise(seconds), 90, 2600) * np.exp(-5.5 * t) * 0.55
    return fade(np.tanh(1.8 * body + air), 0.001, 0.2)


def crash(seconds=2.4):
    t = span(seconds)
    return fade(np.stack([band(noise(seconds), 4200) * np.exp(-2.6 * t) for _ in range(2)], 1), 0.001, 0.3)


def riser(seconds):
    t = span(seconds)
    p = t / seconds
    x = noise(seconds)
    out = np.zeros_like(x)
    # Move up through a stack of bands.
    for i, low in enumerate((300, 700, 1500, 3100, 6200)):
        out += band(x, low, low * 2.1) * np.exp(-((p * 4.4 - i) ** 2) * 1.1)
    tone = saw(1, np.cumsum(110 * 2 ** (p * 2.6)) / RATE, 1)
    return fade((out * 1.2 + band(tone, 300, 5200) * 0.3) * p**1.7, 0.01, 0.004)


def swoosh(seconds=0.34):
    p = span(seconds) / seconds
    return fade(band(noise(seconds), 700, 6500) * np.sin(np.pi * p**1.8) ** 2, 0.01)


def stab(notes, seconds, bright=3600, decay=7.5):
    t = span(seconds)
    left, right = (sum(saw(hz(n), t, 5, 0.008) for n in notes) / len(notes) for _ in range(2))
    x = np.stack([left, right], 1)
    env = np.exp(-decay * t)[:, None]
    return fade(band(x, 170, bright) * env + band(x, 170, 1100) * 0.7 * np.sqrt(env), 0.002)


def pluck(note, seconds=0.5, bright=1.0):
    t = span(seconds)
    f = hz(note)
    ring = np.sin(2 * np.pi * f * t + 2.6 * bright * np.exp(-13 * t) * np.sin(4 * np.pi * f * t))
    return fade(ring * np.exp(-7.5 * t), 0.001)


def sub(note, seconds):
    t = span(seconds)
    f = hz(note)
    growl = band(saw(f, t, 3, 0.005), 70, 950) * (0.45 + 0.55 * np.exp(-9 * t))
    return fade(np.tanh(1.5 * (np.sin(2 * np.pi * f * t) + 0.95 * growl)), 0.004, 0.03)


# F minor, one chord a bar. Voiced close together, so they hit as one sound.
CHORDS = [
    (29, [56, 60, 63, 67]),  # Fm9
    (25, [56, 60, 61, 65]),  # Dbmaj7
    (32, [55, 60, 63, 65]),  # Ab
    (27, [55, 58, 63, 65]),  # Eb
]
BASS = [(0, 0.7), (0.75, 0.45), (1.5, 0.45), (2.25, 0.45), (2.75, 0.4), (3.5, 0.4)]
STABS = [0, 0.75, 1.5, 2.5, 3.25]
HOOK = [(0, 72), (0.5, 75), (0.75, 77), (1.5, 79), (2, 77), (2.75, 75), (3.25, 72), (3.5, 70)]
kicks = []


def add_kick(at, gain=1.0):
    put(drums, kick, at, 0.95 * gain)
    kicks.append(at)


def groove(start, bars, stabs=True, hook=False, bright=3600, drop_last=0):
    for bar in range(bars):
        at = start + bar * 4 * BEAT
        root, chord = CHORDS[bar % 4]
        for beat in range(4):
            if bar == bars - 1 and beat >= 4 - drop_last:
                continue
            add_kick(at + beat * BEAT)
            if beat % 2:
                put(drums, clap, at + beat * BEAT, 0.62)
            put(drums, open_hat, at + (beat + 0.5) * BEAT, 0.2, 0.12)
            for q in range(4):
                put(drums, hat, at + (beat + q / 4) * BEAT, (0.15, 0.07, 0.11, 0.08)[q], -0.25 if q % 2 else 0.2)
        for offset, length in BASS:
            if offset < 4 - (drop_last if bar == bars - 1 else 0):
                put(bass, sub(root + (12 if offset in (0.75, 2.75) else 0), length * BEAT), at + offset * BEAT, 0.5)
        if stabs:
            for i, offset in enumerate(STABS):
                put(keys, stab(chord, 0.42, bright), at + offset * BEAT, 0.52 if i in (0, 2) else 0.36)
        if hook:
            for offset, note in HOOK:
                note += {0: 0, 1: 0, 2: 0, 3: -2 if note in (72, 77) else 0}[bar % 4]
                put(keys, pluck(note, 0.5), at + offset * BEAT, 0.24, 0.15)
                put(keys, pluck(note + 12, 0.4, 0.5), at + offset * BEAT, 0.09, -0.3)


# 0 to 4: two dots land.
for at, note, pan in ((0, 60, -0.45), (2, 67, 0.45)):
    put(effects, boom(), at, 0.72)
    put(effects, pluck(note, 1.6, 0.6), at, 0.42, pan)
    put(effects, pluck(note + 12, 1.6, 0.5), at + 0.25, 0.16, -pan)
for i in range(16):
    put(drums, hat, 0.25 * i, 0.035 + 0.006 * i, 0.3 if i % 2 else -0.3)
# 4 to 7.5: one word a beat, then the pull together.
for i in range(4):
    put(keys, stab(CHORDS[0][1], 0.4, 2400), 4 + i * BEAT, 0.62)
    put(drums, clap, 4 + i * BEAT, 0.34 + 0.05 * i)
    add_kick(4 + i * BEAT, 0.8)
for i in range(3):
    add_kick(6 + i * BEAT, 0.85)
step, at = 0.25, 6.0
while at < 7.48:
    p = (at - 6) / 1.5
    put(drums, snare, at, 0.13 + 0.36 * p)
    step = 0.25 if at < 6.5 else 0.125 if at < 7.0 else 0.0625
    at += step
put(effects, riser(3.5), 4, 0.5)
# 8 to 16: the drop.
put(effects, boom(2.6), 8, 0.85)
put(effects, crash(), 8, 0.24)
groove(8, 4, drop_last=1)
put(effects, swoosh(), 9.7, 0.3)
for i in range(6):
    put(effects, swoosh(0.2), 11.9 + i * BEAT, 0.16, -0.4 if i % 2 else 0.4)
# 16 to 24: lighter, with the hook.
put(effects, crash(1.8), 16, 0.15)
groove(16, 2, stabs=False, hook=True)
put(effects, click, 18, 0.9)
put(effects, crash(1.8), 20, 0.17)
groove(20, 2, hook=True, bright=2800, drop_last=1)
put(effects, riser(0.9), 23.05, 0.25)
# 24 to 28: the connection drops, and so does everything else.
t = span(1.5)
put(keys, fade(band(saw(1, np.cumsum(hz(56) * 2 ** (-2.6 * t)) / RATE, 3), 60, 1500) * np.exp(-2.2 * t), 0.001), 24, 0.55)
put(effects, boom(2.8), 24, 0.62)
drone = span(3.0)
drone = fade(band(saw(hz(29), drone, 5, 0.01), 40, 260) * 0.55, 0.5, 0.5)
put(effects, drone, 24.4, 0.34)
for i, at in enumerate((24.5, 25, 25.5, 26, 26.5)):
    put(effects, pluck(60 if i % 2 else 61, 0.5, 0.2), at, 0.13, 0.3)
put(effects, click, 27, 1.0)
put(effects, riser(0.72), 27.03, 0.55)
for i in range(6):
    put(drums, snare, 27.1 + i * 0.105, 0.12 + 0.05 * i)
# 28 to 32: back, louder.
put(effects, boom(2.6), 28, 0.9)
put(effects, crash(), 28, 0.27)
groove(28, 2, hook=True, bright=5200)
put(effects, crash(1.6), 30, 0.18)
# 32: the last hit rings out.
add_kick(32)
put(effects, boom(2.0), 32, 0.85)
put(effects, crash(2.0), 32, 0.25)
put(bass, sub(29, 1.0), 32, 0.4)
put(keys, stab([53, 60, 63, 67, 72], 1.9, 3000, 2.4), 32, 0.7)
put(keys, pluck(84, 1.8, 0.4), 32, 0.15)

# Make room for each kick, then add space and glue the mix together.
duck = np.ones(N)
for at in kicks:
    i = int(at * RATE)
    shape = 1 - 0.78 * np.exp(-span(0.45) * 8.5)
    duck[i : i + len(shape)] = np.minimum(duck[i : i + len(shape)], shape[: N - i])
bass *= duck[:, None]
keys *= (0.4 + 0.6 * duck)[:, None]
# Laptop speakers have no low end, so the middle and top carry the beat too.
drums = 0.8 * drums + 1.5 * band(drums, 900)
bass = 0.62 * bass + 1.3 * band(bass, 160)
keys = 2.3 * keys + 1.3 * band(keys, 1400)


def reverb(x, seconds=1.3):
    t = span(seconds)
    size = 2 ** int(np.ceil(np.log2(N + len(t))))
    out = np.zeros_like(x)
    for side in range(2):
        tail = band(noise(seconds), 350, 6200) * np.exp(-5 * t)
        tail /= np.sqrt(np.sum(tail**2))
        out[:, side] = np.fft.irfft(np.fft.rfft(x[:, side], size) * np.fft.rfft(tail, size), size)[:N]
    return out


mix = drums + bass + keys + effects + 0.2 * reverb(keys + 0.45 * effects) + 0.05 * reverb(drums, 0.5)
# Silence just before each drop makes it land.
for start, end in ((7.5, 8.0), (27.76, 28.0)):
    a, b, soft = int(start * RATE), int(end * RATE), int(0.03 * RATE)
    mix[a : a + soft] *= np.linspace(1, 0, soft)[:, None]
    mix[a + soft : b] = 0
mix = band(mix, 26)
mix = np.tanh(mix * 0.72)
mix[-int(0.6 * RATE) :] *= np.linspace(1, 0, int(0.6 * RATE))[:, None] ** 1.5
# Leave headroom: AAC overshoots the original peaks.
mix *= 0.56 / np.max(np.abs(mix))
with wave.open(sys.argv[1], "wb") as out:
    out.setnchannels(2)
    out.setsampwidth(2)
    out.setframerate(RATE)
    out.writeframes((mix * 32767).astype("<i2").tobytes())
