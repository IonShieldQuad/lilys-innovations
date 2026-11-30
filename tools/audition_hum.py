#!/usr/bin/env python3
"""Audition beds for the aux reactor: ten steady hums, one base pitch.

Why these are built the way they are:

* Every partial sits on the 0.25 Hz grid (multiples of 1/4 s), and all noise is
  shaped with a circular FFT mask, so each file is *exactly* periodic over its
  four seconds.  The loop seam is therefore silent without any crossfade --
  which is what lets the game retrigger one file forever and hear one steady
  hum instead of a pulse.
* All ten share the same fundamental (55 Hz) and are matched to the same RMS,
  so the only thing that differs between files is timbre.  Pick the voice here;
  the fission ladder re-renders that same voice at ten pitches later.

    python tools/audition_hum.py          # write wav + mp3 into tools/audition
"""

import os
import shutil
import subprocess
import wave

import numpy as np

SR = 44100
DUR = 4.0
N = int(SR * DUR)
T = np.arange(N) / SR
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "audition")

# ffmpeg is only for the chat preview; the wav is the artefact.  Resolve it
# explicitly: this shell hands Python a POSIX PATH that CreateProcess cannot use.
FFMPEG = shutil.which("ffmpeg") or r"C:\Users\Lily\AppData\Local\hermes\tools\ffmpeg-9.0.1-win32-x64\bin\ffmpeg.exe"

# every frequency used lands on this grid -> integer number of cycles in DUR
GRID = 1.0 / DUR


def q(f):
    """Snap a frequency to the loop grid."""
    return round(f / GRID) * GRID


def tone(f, amp=1.0, phase=0.0):
    return amp * np.sin(2 * np.pi * q(f) * T + phase)


def lfo(rate, depth, base=1.0, phase=0.0):
    return base + depth * np.sin(2 * np.pi * q(rate) * T + phase)


def shaped_noise(lo, hi, slope=0.25, seed=0, tilt=0.0):
    """Circular band-limited noise: perfectly periodic, so it loops clean."""
    rng = np.random.default_rng(seed)
    x = rng.normal(0.0, 1.0, N)
    f = np.fft.rfftfreq(N, 1.0 / SR)
    f[0] = 1e-6
    mask = np.zeros_like(f)
    band = (f >= lo) & (f <= hi)
    mask[band] = 1.0
    # soft shoulders so the band edge does not ring
    for edge in (lo, hi):
        soft = np.abs(f - edge) < edge * slope
        mask[soft] = np.maximum(mask[soft], 0.5)
    if tilt:
        mask *= (f / max(lo, 1.0)) ** tilt
    mask[f < lo * 0.5] = 0.0
    y = np.fft.irfft(np.fft.rfft(x) * mask, n=N)
    peak = np.max(np.abs(y)) or 1.0
    return y / peak


def norm(x):
    peak = np.max(np.abs(x)) or 1.0
    return x / peak


# ---------------------------------------------------------------- the voices

def v01_clean_sub():
    return norm(tone(55, 1.0) + tone(110, 0.16) + tone(165, 0.05))


def v02_slow_beat():
    # two tones 0.75 Hz apart: a slow throb, the machine breathing
    return norm(tone(55, 1.0) + tone(55.75, 0.9) + tone(110, 0.12))


def v03_mains():
    # transformer hum: saturated harmonics of 50 Hz
    base = tone(50, 1.0) + tone(100, 0.55) + tone(150, 0.3) + tone(200, 0.18)
    return norm(np.tanh(base * 1.6) * 0.8 + tone(300, 0.04))


def v04_deep_rumble():
    body = shaped_noise(25, 130, tilt=-0.6, seed=4)
    return norm(body * 1.0 + tone(55, 0.30) + tone(82.5, 0.10))


def v05_coolant():
    flow = shaped_noise(280, 1500, tilt=-0.3, seed=5)
    return norm(tone(55, 0.34) + tone(110, 0.10) + flow * 0.45 * lfo(0.5, 0.25))


def v06_motor_whine():
    whine = tone(3300, 0.045) * lfo(0.75, 0.35)
    return norm(tone(55, 1.0) + tone(220, 0.14) + tone(440, 0.05) + whine)


def v07_metallic_pipe():
    # odd harmonics, slightly off-pitch siblings: a struck pipe's ring, held
    return norm(tone(55, 1.0) + tone(165, 0.22) + tone(275, 0.10)
                + tone(385, 0.05) + tone(55.5, 0.35))


def v08_sub_grid():
    return norm(tone(41.25, 1.0) + tone(82.5, 0.35) + tone(123.75, 0.07))


def v09_air_handler():
    air = shaped_noise(80, 900, tilt=-0.4, seed=9)
    return norm(tone(55, 0.45) + air * 0.55 + tone(110, 0.08))


def v10_eerie_drone():
    # minor third + a shimmer: the one that is allowed to sound wrong
    a = tone(55, 1.0) * lfo(0.5, 0.18)
    b = tone(82.5, 0.42) * lfo(0.25, 0.25, phase=1.7)
    c = tone(110, 0.20) * lfo(0.75, 0.12, phase=0.6)
    d = tone(55.25, 0.25) * lfo(0.25, 0.4, phase=3.0)
    return norm(a + b + c + d)


VOICES = [
    ("h01_clean_sub", v01_clean_sub),
    ("h02_slow_beat", v02_slow_beat),
    ("h03_mains", v03_mains),
    ("h04_deep_rumble", v04_deep_rumble),
    ("h05_coolant", v05_coolant),
    ("h06_motor_whine", v06_motor_whine),
    ("h07_metallic_pipe", v07_metallic_pipe),
    ("h08_sub_grid", v08_sub_grid),
    ("h09_air_handler", v09_air_handler),
    ("h10_eerie_drone", v10_eerie_drone),
]

# audition level: matched RMS so the comparison is about timbre, not loudness.
# The in-game bed is mastered ~8 dB below this.
TARGET_RMS_DB = -20.0


def to_stereo(mono):
    """Same tones both sides, independent noise texture: cheap width."""
    left = mono
    rng = np.random.default_rng(77)
    right = mono * (1.0 + 0.002 * rng.normal(0.0, 1.0, N))
    return np.stack([left, right], axis=1)


def write_wav(path, stereo):
    data = np.clip(stereo, -1.0, 1.0)
    pcm = (data * 32767.0).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())


def measure(x):
    rms = np.sqrt(np.mean(x ** 2))
    return 20 * np.log10(max(rms, 1e-9)), 20 * np.log10(max(np.max(np.abs(x)), 1e-9))


def seam_error(x):
    """Biggest sample-to-sample jump at the loop point, in dB rel. peak."""
    jump = abs(x[0] - x[-1])
    peak = max(np.max(np.abs(x)), 1e-9)
    return 20 * np.log10(max(jump, 1e-9) / peak)


def main():
    os.makedirs(OUT, exist_ok=True)
    print(f"{'file':22s} {'rms':>7s} {'peak':>7s} {'seam':>8s}")
    for name, fn in VOICES:
        mono = fn()
        rms, peak = measure(mono)
        mono = mono * (10 ** ((TARGET_RMS_DB - rms) / 20.0))
        st = to_stereo(mono)
        # never let a normalised bed clip
        ceiling = np.max(np.abs(st))
        if ceiling > 10 ** (-6 / 20):
            st *= 10 ** (-6 / 20) / ceiling
        rms, peak = measure(st)
        wav_path = os.path.join(OUT, name + ".wav")
        write_wav(wav_path, st)
        mp3_path = os.path.join(OUT, name + ".mp3")
        subprocess.run(
            [FFMPEG, "-y", "-loglevel", "error", "-i", wav_path,
             "-codec:a", "libmp3lame", "-b:a", "160k", mp3_path],
            check=False,
        )
        print(f"{name:22s} {rms:7.1f} {peak:7.1f} {seam_error(mono):8.1f}")

    # a single file to compare them in sequence, 1.5 s of silence between
    gap = np.zeros((int(SR * 1.5), 2))
    parts = []
    for name, _ in VOICES:
        path = os.path.join(OUT, name + ".wav")
        with wave.open(path, "rb") as w:
            frames = np.frombuffer(w.readframes(w.getnframes()), dtype="<i2")
        parts.append(frames.reshape(-1, 2).astype(np.float64) / 32767.0)
        parts.append(gap)
    montage = np.concatenate(parts, axis=0)
    montage_path = os.path.join(OUT, "h00_all_ten.wav")
    write_wav(montage_path, montage)
    subprocess.run(
        [FFMPEG, "-y", "-loglevel", "error", "-i", montage_path,
         "-codec:a", "libmp3lame", "-b:a", "160k",
         os.path.join(OUT, "h00_all_ten.mp3")],
        check=False,
    )
    print("wrote", OUT)


if __name__ == "__main__":
    main()
