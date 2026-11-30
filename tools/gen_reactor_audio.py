#!/usr/bin/env python3
"""Render the aux reactor's sound set.

Every reactor sound is a one-shot: the ship loop retriggers them on a cadence,
nothing loops in the engine, so a paused game or a dead system can never leave
a sound running.  That is why the "bed" is a short machine pulse (a thump plus
a metallic tick) rather than a hum loop -- a loop would need a reliable stop.

    python tools/gen_reactor_audio.py            # write every file
    python tools/gen_reactor_audio.py idle vent  # only these

Output: audio/waves/effects_lily/aux_reactor_*.wav, 44100 Hz 16-bit stereo.

Levels are set per file (PEAK), not normalised to full scale: the bed has to sit
under the music while the alarm has to cut through it.  Retune PEAK, the pitch
constants or the decay times -- nothing else in the mod knows these numbers.
"""
import os
import sys
import wave

import numpy as np

SR = 44100
OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   "audio", "waves", "effects_lily")


# ------------------------------------------------------------------ helpers

def t_axis(dur):
    return np.arange(int(SR * dur)) / SR


def noise(n, seed=0):
    return np.random.default_rng(seed).normal(0.0, 1.0, n)


def lowpass(x, cutoff):
    """One-pole lowpass; cutoff in Hz."""
    a = np.exp(-2.0 * np.pi * cutoff / SR)
    y = np.empty_like(x)
    acc = 0.0
    for i in range(len(x)):
        acc = (1 - a) * x[i] + a * acc
        y[i] = acc
    return y


def highpass(x, cutoff):
    return x - lowpass(x, cutoff)


def bandpass(x, lo, hi):
    return lowpass(highpass(x, lo), hi)


def fft_band(x, lo, hi, slope=0.15):
    """Smooth FFT mask -- cheaper than a filter cascade for sweeps."""
    n = len(x)
    spec = np.fft.rfft(x)
    f = np.fft.rfftfreq(n, 1.0 / SR)
    mask = np.ones_like(f)
    if lo > 0:
        mask *= np.clip((f - lo * (1 - slope)) / (lo * slope + 1e-9), 0, 1)
    if hi > 0:
        mask *= np.clip((hi * (1 + slope) - f) / (hi * slope + 1e-9), 0, 1)
    return np.fft.irfft(spec * mask, n)


def env(n, attack, decay, hold=0.0):
    """Linear attack, exponential decay, expressed in seconds."""
    a = max(1, int(attack * SR))
    h = int(hold * SR)
    e = np.zeros(n)
    e[:a] = np.linspace(0, 1, a)
    tail = n - a - h
    if tail > 0:
        e[a + h:] = np.exp(-np.arange(tail) / (decay * SR))
    if h:
        e[a:a + h] = 1.0
    return e


def thump(dur, f0, f1, decay, click=0.0):
    """Pitch-dropping sine body plus optional noise click."""
    t = t_axis(dur)
    f = np.linspace(f0, f1, len(t))
    phase = 2 * np.pi * np.cumsum(f) / SR
    body = np.sin(phase) * env(len(t), 0.004, decay)
    if click > 0:
        body += fft_band(noise(len(t), 7), 900, 7000) * env(len(t), 0.0005, 0.02) * click
    return body


def ring(dur, f0, decay, amp=1.0):
    t = t_axis(dur)
    return amp * np.sin(2 * np.pi * f0 * t) * env(len(t), 0.002, decay)


def place(buf, sig, at):
    i = int(at * SR)
    j = min(len(buf), i + len(sig))
    if j > i:
        buf[i:j] += sig[:j - i]
    return buf


def stereo(mono, spread=0.0, seed=3):
    """Duplicate to stereo, optionally decorrelate with a tiny delay."""
    if spread <= 0:
        return np.stack([mono, mono], axis=1)
    d = int(spread * SR)
    right = np.concatenate([np.zeros(d), mono[:len(mono) - d]]) if d else mono
    return np.stack([mono, 0.92 * right], axis=1)


def write(name, mono_or_stereo, peak_db):
    data = mono_or_stereo
    if data.ndim == 1:
        data = stereo(data)
    peak = np.max(np.abs(data)) or 1.0
    target = 10 ** (peak_db / 20.0)
    data = data / peak * target
    # 20 ms fade out so a truncated retrigger never clicks
    fade = int(0.02 * SR)
    data[-fade:] *= np.linspace(1, 0, fade)[:, None]
    ints = np.clip(data * 32767, -32768, 32767).astype("<i2")
    path = os.path.join(OUT, "aux_reactor_%s.wav" % name)
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(ints.tobytes())
    print("%-52s %5.2f s  %4.0f dBFS" % (os.path.basename(path), len(data) / SR, peak_db))


# ------------------------------------------------------------------ sounds

def s_idle():
    """Nominal bed: one soft machine pulse, played every ~4 s by the loop."""
    dur = 0.80
    n = int(SR * dur)
    buf = np.zeros(n)
    place(buf, thump(0.40, 66, 52, 0.10, click=0.05), 0.0)
    place(buf, ring(0.30, 786, 0.06, amp=0.10), 0.012)          # metallic tick
    place(buf, ring(0.25, 1176, 0.04, amp=0.05), 0.016)
    place(buf, fft_band(noise(int(0.30 * SR), 11), 1800, 6500) * env(int(0.30 * SR), 0.02, 0.10) * 0.05, 0.01)
    return stereo(buf, spread=0.0007)


def s_idle_hot():
    """Heating band: same pulse, tighter and with coolant hiss on it."""
    dur = 0.62
    n = int(SR * dur)
    buf = np.zeros(n)
    place(buf, thump(0.30, 82, 64, 0.07, click=0.07), 0.0)
    place(buf, ring(0.24, 1046, 0.045, amp=0.12), 0.008)
    place(buf, ring(0.20, 1568, 0.03, amp=0.06), 0.012)
    hiss = fft_band(noise(int(0.55 * SR), 19), 2400, 9000) * env(int(0.55 * SR), 0.05, 0.18) * 0.10
    place(buf, hiss, 0.0)
    return stereo(buf, spread=0.0009)


def s_alarm():
    """Warning band chime: two descending beeps, cut through the music."""
    dur = 0.86
    n = int(SR * dur)
    buf = np.zeros(n)

    def beep(at, f0, f1, length, amp):
        t = t_axis(length)
        f = np.linspace(f0, f1, len(t))
        tone = np.sin(2 * np.pi * np.cumsum(f) / SR)
        tone += 0.35 * np.sin(4 * np.pi * np.cumsum(f) / SR)
        e = env(len(t), 0.006, length * 0.7, hold=length * 0.45)
        place(buf, tone * e * amp, at)

    beep(0.00, 784, 740, 0.26, 1.0)
    beep(0.34, 622, 588, 0.30, 0.9)
    return stereo(buf)


def s_water():
    """Water dump: slosh, then a steam burst that fades."""
    dur = 1.70
    n = int(SR * dur)
    buf = np.zeros(n)
    slosh = fft_band(noise(int(0.45 * SR), 23), 180, 900) * env(int(0.45 * SR), 0.01, 0.12)
    place(buf, slosh * 0.9, 0.0)
    hiss = fft_band(noise(int(1.6 * SR), 29), 1400, 9500)
    e = env(len(hiss), 0.05, 0.55, hold=0.25)
    place(buf, hiss * e * 0.55, 0.05)
    # bubbles: a few short low blips riding on the burst
    rng = np.random.default_rng(31)
    for at, f in zip(rng.uniform(0.15, 1.15, 7), rng.uniform(240, 520, 7)):
        place(buf, ring(0.09, f, 0.02, amp=0.18), at)
    return stereo(buf, spread=0.0011)


def s_vent():
    """Radiation vent: sub thump and a pressure-release sweep."""
    dur = 1.60
    n = int(SR * dur)
    buf = np.zeros(n)
    place(buf, thump(0.55, 52, 30, 0.22, click=0.25), 0.0)
    sweep_n = int(1.35 * SR)
    src = noise(sweep_n, 37)
    lo = np.linspace(2600, 320, sweep_n)
    out = np.zeros(sweep_n)
    # crude time-varying bandpass: split into 8 slices, filter each
    for k in range(8):
        a, b = k * sweep_n // 8, (k + 1) * sweep_n // 8
        c = lo[a]
        out[a:b] = fft_band(src[a:b], c * 0.55, c * 2.2)
    place(buf, out * env(sweep_n, 0.008, 0.42) * 0.85, 0.02)
    place(buf, ring(0.7, 198, 0.16, amp=0.12), 0.03)
    return stereo(buf, spread=0.0015)


def s_surge():
    """Surge: charging whine, three crackles, a hard transient."""
    dur = 1.45
    n = int(SR * dur)
    buf = np.zeros(n)
    t = t_axis(1.0)
    f = np.linspace(180, 1500, len(t)) ** 1.15 / (1500 ** 0.15)
    whine = np.sin(2 * np.pi * np.cumsum(f) / SR) * 0.5
    whine += 0.25 * np.sign(np.sin(2 * np.pi * np.cumsum(f * 2) / SR))
    place(buf, whine * env(len(t), 0.25, 0.35) * 0.7, 0.0)
    for at in (0.62, 0.78, 0.93):
        burst = fft_band(noise(int(0.08 * SR), int(at * 100)), 1200, 12000)
        place(buf, burst * env(len(burst), 0.001, 0.015) * 0.9, at)
    place(buf, thump(0.45, 120, 60, 0.12, click=0.35), 0.98)
    return stereo(buf, spread=0.0008)


def s_rod():
    """Rod drive: a short servo whirr, played while the rod travels."""
    dur = 0.34
    n = int(SR * dur)
    src = noise(n, 41)
    body = fft_band(src, 1300, 2600)
    t = t_axis(dur)
    trem = 0.6 + 0.4 * np.sin(2 * np.pi * 48 * t)
    buf = body * trem * env(n, 0.02, 0.12) * 0.55
    place(buf, ring(dur, 380, 0.10, amp=0.12), 0.0)
    return stereo(buf)


def s_scram():
    """Scram: heavy thunk, then the whine of the rods driving in."""
    dur = 1.15
    n = int(SR * dur)
    buf = np.zeros(n)
    place(buf, thump(0.5, 58, 34, 0.16, click=0.5), 0.0)
    whine_n = int(0.85 * SR)
    t = np.arange(whine_n) / SR
    f = np.linspace(880, 260, whine_n)
    whine = np.sin(2 * np.pi * np.cumsum(f) / SR)
    whine += 0.2 * np.sin(2 * np.pi * np.cumsum(f * 3) / SR)
    place(buf, whine * env(whine_n, 0.01, 0.30) * 0.45, 0.05)
    return stereo(buf, spread=0.0012)


def s_surge_down():
    """Surge ending: the discharge, then the feed dying away."""
    dur = 1.25
    n = int(SR * dur)
    buf = np.zeros(n)
    for at in (0.0, 0.13, 0.30):
        burst = fft_band(noise(int(0.09 * SR), int(at * 90)), 900, 11000)
        place(buf, burst * env(len(burst), 0.001, 0.02) * 0.85, at)
    place(buf, thump(0.40, 140, 48, 0.13, click=0.3), 0.0)
    whine_n = int(0.8 * SR)
    t = np.arange(whine_n) / SR
    f = np.linspace(1250, 120, whine_n)
    whine = np.sin(2 * np.pi * np.cumsum(f) / SR) * 0.55
    whine += 0.2 * np.sin(2 * np.pi * np.cumsum(f * 2.5) / SR)
    place(buf, whine * env(whine_n, 0.005, 0.22) * 0.6, 0.06)
    return stereo(buf, spread=0.001)


SOUNDS = {
    "idle": (s_idle, -20.0),
    "idle_hot": (s_idle_hot, -18.0),
    "alarm": (s_alarm, -8.0),
    "water": (s_water, -12.0),
    "vent": (s_vent, -5.0),
    "surge": (s_surge, -8.0),
    "surge_down": (s_surge_down, -7.0),
    "rod": (s_rod, -20.0),
    "scram": (s_scram, -6.0),
}


def main(argv):
    os.makedirs(OUT, exist_ok=True)
    want = argv[1:] or list(SOUNDS)
    for name in want:
        fn, peak = SOUNDS[name]
        write(name, fn(), peak)


if __name__ == "__main__":
    main(sys.argv)
