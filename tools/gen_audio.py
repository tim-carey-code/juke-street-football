#!/usr/bin/env python3
"""Synthesises every sound and the music loop into assets/audio/. Re-run any time:
    python tools/gen_audio.py
Needs numpy. All output is original, generated here; no samples are used."""
import wave
from pathlib import Path

import numpy as np

OUT = Path(__file__).resolve().parent.parent / "assets" / "audio"
SR = 22050
rng = np.random.default_rng(11)


def t(sec):
    return np.arange(int(SR * sec)) / SR


def noise(n):
    return rng.uniform(-1, 1, n)


def lowpass(x, cutoff):
    a = 1 - np.exp(-2 * np.pi * cutoff / SR)
    y = np.empty_like(x)
    acc = 0.0
    for i, v in enumerate(x):
        acc += a * (v - acc)
        y[i] = acc
    return y


def sweep(f0, f1, sec, shape="sine"):
    f = np.geomspace(f0, f1, len(t(sec)))
    ph = np.cumsum(f) / SR
    if shape == "square":
        return np.where(ph % 1 < .5, 1.0, -1.0)
    if shape == "tri":
        return 4 * np.abs(ph % 1 - .5) - 1
    return np.sin(2 * np.pi * ph)


def env(x, attack=.002, decay=1.0):
    n = len(x)
    e = np.exp(-np.arange(n) / SR * decay)
    a = max(1, int(SR * attack))
    e[:a] *= np.linspace(0, 1, a)
    e[-64:] *= np.linspace(1, 0, 64)
    return x * e


def mix(*parts):
    """parts: (start_sec, samples, gain)"""
    n = max(int(s * SR) + len(x) for s, x, _ in parts)
    out = np.zeros(n)
    for s, x, g in parts:
        i = int(s * SR)
        out[i:i + len(x)] += x * g
    return out


def save(name, x, peak=.9):
    x = x / max(1e-9, np.abs(x).max()) * peak
    with wave.open(str(OUT / f"{name}.wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((x * 32767).astype("<i2").tobytes())


def sfx():
    save("juke", env(lowpass(noise(len(t(.16))), 2500) * np.sin(np.pi * t(.16) / .16), .01, 6)
         + .25 * env(sweep(280, 620, .16, "tri"), .01, 14), .55)
    save("hurdle", env(sweep(220, 660, .22, "square"), .005, 9), .35)
    save("stiff", mix((0, env(lowpass(noise(len(t(.14))), 3500), .001, 32), 1),
                      (0, env(sweep(200, 70, .18), .001, 20), 1)), .85)
    save("crunch", mix((0, env(sweep(130, 34, .55), .001, 7), 1.0),
                       (0, env(lowpass(noise(len(t(.3))), 1400), .001, 13), 1.1),
                       (.015, env(noise(len(t(.05))), .001, 70), .8),
                       (.05, env(noise(len(t(.04))), .001, 90), .6),
                       (.095, env(lowpass(noise(len(t(.09))), 3000), .001, 45), .6)), 1.0)
    save("bump", mix((0, env(sweep(170, 60, .16), .001, 18), 1),
                     (0, env(lowpass(noise(len(t(.08))), 900), .001, 40), .8)), .75)
    save("combo", mix((0, env(sweep(660, 660, .07, "square"), .002, 25), 1),
                      (.055, env(sweep(990, 990, .12, "square"), .002, 22), 1)), .3)
    save("tick", env(sweep(1200, 1200, .05, "square"), .001, 50), .25)

    def blow(sec):
        x = sweep(2300, 2300, sec) * (.6 + .4 * np.sin(2 * np.pi * 32 * t(sec))) + .08 * noise(len(t(sec)))
        return env(x, .01, .8)
    save("whistle", mix((0, blow(.18), 1), (.25, blow(.55), 1)), .45)

    def cheer(sec):
        n = len(t(sec))
        body = lowpass(noise(n), 1800) - lowpass(noise(n), 300)
        swell = np.minimum(t(sec) / .18, 1) * np.exp(-np.maximum(t(sec) - sec * .45, 0) * 3)
        wob = 1 + .3 * np.sin(2 * np.pi * 7 * t(sec)) * lowpass(noise(n), 12) * 8
        voices = sum(env(sweep(f, f * 1.25, sec, "tri"), .15, 2) for f in (410, 523, 640)) * .06
        return (body * wob + voices) * swell
    save("cheer", cheer(1.0), .45)
    notes = (523, 659, 784, 1047)
    fan = [(i * .11, env(sweep(f, f, .16 if i < 3 else .5, "square"), .003, 6), .35) for i, f in enumerate(notes)]
    save("touchdown", mix(*fan, (0, cheer(1.8), 1.2)), .75)


def music():
    """8 bars, 128 BPM, A minor block-party loop: kick, clap, hats, square bass, pluck."""
    beat = 60 / 128
    total = int(SR * beat * 32)
    out = np.zeros(total + SR)

    def put(at, x, g):
        i = int(at * beat * SR)
        out[i:i + len(x)] += x * g

    kick = env(sweep(150, 45, .16), .001, 22)
    clap = mix((0, env(noise(len(t(.03))), .001, 80), 1), (.012, env(noise(len(t(.12))), .001, 30), 1))
    clap = clap - lowpass(clap, 900)
    hat = noise(len(t(.04)))
    hat = env(hat - lowpass(hat, 6000), .001, 90)

    def midi(n):
        return 440 * 2 ** ((n - 69) / 12)

    roots = [45, 45, 41, 43, 45, 45, 41, 40]
    bass_pat = [(0, 0), (.75, 0), (1.5, 12), (2, 0), (2.75, 7), (3.5, 10)]
    lead = [[(0, 69), (.5, 72), (1.5, 76), (2.5, 74), (3, 72)], [(0, 69), (1, 67), (1.5, 69)],
            [(0, 65), (.5, 69), (1.5, 72), (2.5, 69)], [(0, 67), (.5, 71), (1.5, 74), (3, 76), (3.5, 74)]]
    for bar, root in enumerate(roots):
        b = bar * 4
        for k in (0, 1.75, 2.5):
            put(b + k, kick, .9)
        for c in (1, 3):
            put(b + c, clap, .35)
        for h in range(8):
            put(b + h * .5 + (.04 if h % 2 else 0), hat, .16 if h % 2 else .09)
        for at, iv in bass_pat:
            f = midi(root + iv)
            put(b + at, env(lowpass(sweep(f, f, beat * .45, "square"), 700), .004, 7), .42)
        for at, n in lead[bar % 4]:
            f = midi(n)
            put(b + at, env(sweep(f, f, beat * .6, "tri"), .004, 9), .22 if bar >= 2 else .0)
    out[:len(out) - total] += out[total:]   # wrap tails so the loop is seamless
    save("music", out[:total], .7)


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    sfx()
    music()
    files = sorted(OUT.glob("*.wav"))
    print(len(files), "files,", round(sum(f.stat().st_size for f in files) / 1024), "KB of source WAV")
