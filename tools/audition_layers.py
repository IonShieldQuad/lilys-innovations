#!/usr/bin/env python3
"""Layered reactor bed: five stems, mixed per reactor state.

Design (one stem, one job -- nothing is duplicated between stems):

  core      deep rumble, pitch follows fission on a *logarithmic* ladder
            0.01x -> 100x of the safe limit spans a fifth, ~0.7 semitone/decade
  mains     saturated 50 Hz transformer stack = electricity leaving the reactor
  flow      band-limited coolant noise, level = coolant in the loop
  pump      turbine whine, only while power is going *into* the pump
  geiger    clicks, cadence logarithmic in fission (7 s at 0.01x, 0.11 s at 100x)

Every stem is 4.00 s and phase-locked to that period (partials on a 0.25 Hz
grid, circular noise), so the ship loop can retrigger each stem independently
at its own gain and the restart is phase-continuous: no seam, no click, and a
layer can appear or vanish without touching the others.

    python tools/audition_layers.py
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
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "audition_layers")
FFMPEG = shutil.which("ffmpeg") or r"C:\Users\Lily\AppData\Local\hermes\tools\ffmpeg-9.0.1-win32-x64\bin\ffmpeg.exe"

GRID = 1.0 / DUR
F0 = 55.0


def q(f):
    return max(round(f / GRID) * GRID, GRID)


def tone(f, amp=1.0, phase=0.0):
    return amp * np.sin(2 * np.pi * q(f) * T + phase)


def lfo(rate, depth, base=1.0, phase=0.0):
    return base + depth * np.sin(2 * np.pi * q(rate) * T + phase)


def shaped_noise(lo, hi, tilt=0.0, seed=0):
    rng = np.random.default_rng(seed)
    x = rng.normal(0.0, 1.0, N)
    f = np.fft.rfftfreq(N, 1.0 / SR)
    f[0] = 1e-6
    mask = ((f >= lo) & (f <= hi)).astype(float)
    for edge in (lo, hi):
        soft = np.abs(f - edge) < edge * 0.3
        mask[soft] = np.maximum(mask[soft], 0.5)
    if tilt:
        mask *= (f / max(lo, 1.0)) ** tilt
    mask[f < lo * 0.5] = 0.0
    y = np.fft.irfft(np.fft.rfft(x) * mask, n=N)
    return y / (np.max(np.abs(y)) or 1.0)


def unit(x):
    return x / (np.max(np.abs(x)) or 1.0)


def db(v):
    return 10 ** (v / 20.0)


# --------------------------------------------------------------- the stems
# Each returns a unit-peak mono buffer; the mix decides loudness.

def stem_core(fission_ratio):
    """Rumble whose pitch is log-mapped: 0.01x .. 100x -> a fifth."""
    x = float(np.clip(np.log10(max(fission_ratio, 1e-6)), -2.0, 2.0))
    base = F0 * 2.0 ** ((x / 2.0) * 7.0 / 12.0)      # -7/2 .. +7/2 semitones
    body = shaped_noise(base * 0.45, base * 2.4, tilt=-0.6, seed=4)
    return unit(body + tone(base, 0.30) + tone(base * 1.5, 0.10))


def stem_mains():
    base = tone(50, 1.0) + tone(100, 0.55) + tone(150, 0.30) + tone(200, 0.18)
    return unit(np.tanh(base * 1.6) * 0.8 + tone(300, 0.04))


def stem_flow(coolant, pump_rpm=0.0):
    """Coolant noise; band creeps up with pump speed so speed is audible."""
    lo = 260.0 + 220.0 * pump_rpm
    hi = 1400.0 + 900.0 * pump_rpm
    flow = shaped_noise(lo, hi, tilt=-0.3, seed=5)
    return unit(flow * lfo(0.5, 0.22))


def stem_pump(rpm):
    """A reciprocating pump: it *strikes*, the mains hum just sits there.

    Pitch was the wrong separator (41 Hz vs 50 Hz is a hair).  Rhythm is the
    right one: a pulse train locked to rotation speed, 2.5 Hz at idle up to
    5.5 Hz at full, each pulse a low chug.  Nothing above ~900 Hz.
    """
    r = float(np.clip(rpm, 0.0, 1.0))
    rate = q(2.5 + 3.0 * r)
    pulse = (0.5 + 0.5 * np.cos(2 * np.pi * rate * T)) ** 10
    body = tone(41.25 * (1.0 + 0.12 * r), 0.45)                 # idling pressure
    chug = tone(45.0 * (1.0 + 0.10 * r), 1.0) * pulse            # the strike
    knock = shaped_noise(60, 300, tilt=-0.5, seed=11) * pulse * 0.55
    clack = shaped_noise(260, 700, tilt=-0.4, seed=13) * pulse * 0.30
    blade = tone(165.0 + 55.0 * r, 0.14) * lfo(0.75 + 0.5 * r, 0.18)
    return unit(np.tanh((body + chug + knock + clack + blade) * 0.9))


def stem_strain(stability):
    """Low stability = the core will not hold pitch.

    Two things scale with instability: how far the detuned twin drifts (so the
    beat gets faster and uglier) and how often the low creaks arrive.
    """
    s = float(np.clip(stability / 100.0, 0.0, 1.0))
    beat = 0.25 + 2.75 * (1.0 - s)
    out = tone(55, 1.0) + tone(55 + beat, 0.85) + tone(110, 0.15)
    out = out * lfo(0.5 + 0.5 * (1.0 - s), 0.10)
    rng = np.random.default_rng(21)
    rate = 0.5 + 5.5 * (1.0 - s)          # creaks per 4 s
    for _ in range(int(rng.poisson(rate))):
        start = int(rng.uniform(0, N - int(SR * 0.10)))
        length = int(SR * rng.uniform(0.03, 0.09))
        env = np.exp(-np.linspace(0, 5, length))
        burst = rng.normal(0.0, 1.0, length) * env
        out[start:start + length] += burst * rng.uniform(0.15, 0.45)
    return unit(out)


# ------------------------------------------------------------------ gains
# level curves, in dB relative to a -20 dBFS reference stem.
def g_core(heat, load):
    h = float(np.clip(heat, 0.0, 1.6))
    return -30.0 + 10.0 * min(h, 1.0) + 6.0 * max(h - 1.0, 0.0) / 0.6 + 4.0 * load


def g_mains(load):
    return -34.0 + 20.0 * float(np.clip(load, 0.0, 1.0))


def g_flow(coolant):
    c = float(np.clip(coolant, 0.0, 1.0))
    return -60.0 if c <= 0.02 else -34.0 + 18.0 * c


def g_pump(rpm):
    return -60.0 if rpm <= 0.02 else -30.0 + 12.0 * float(np.clip(rpm, 0.0, 1.0))


def g_strain(stability):
    """Silent at a healthy core; it owns the room once stability is gone."""
    s = float(np.clip(stability / 100.0, 0.0, 1.0))
    if s >= 0.80:
        return -60.0
    return -14.0 - 46.0 * (s / 0.80) ** 1.5


def geiger_interval(fission_ratio):
    x = float(np.clip(np.log10(max(fission_ratio, 1e-6)), -2.0, 2.0))
    return 0.7 * 10.0 ** (-0.45 * x)          # 5.6 s .. 0.09 s


def _biquad_bp(x, f0, sr, q=3.0):
    """RBJ bandpass, transposed direct form II. Short buffers only."""
    w0 = 2 * np.pi * f0 / sr
    alpha = np.sin(w0) / (2 * q)
    b0, b1, b2 = alpha, 0.0, -alpha
    a0, a1, a2 = 1 + alpha, -2 * np.cos(w0), 1 - alpha
    y = np.zeros_like(x)
    x1 = x2 = y1 = y2 = 0.0
    for i, v in enumerate(x):
        yv = (b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2) / a0
        y[i] = yv
        x2, x1 = x1, v
        y2, y1 = y1, yv
    return y


def _onepole_lp(x, fc, sr):
    a = np.exp(-2 * np.pi * fc / sr)
    y = np.zeros_like(x)
    acc = 0.0
    for i, v in enumerate(x):
        acc = (1 - a) * v + a * acc
        y[i] = acc
    return y


def _lp(x, fc, sr=None, poles=2):
    y = x
    for _ in range(poles):
        y = _onepole_lp(y, fc, sr or SR)
    return y


def _hp(x, fc, sr=None, poles=2):
    y = x
    for _ in range(poles):
        y = y - _onepole_lp(y, fc, sr or SR)
    return y


def _reverb(x, sr=None, t60=0.40, damp=750, predelay=0.006, seed=5):
    """Diffuse tail from a damped noise impulse, not a handful of taps.

    Early reflections read as a small hard room (and, with a resonant click,
    as wood).  A cloud of damped noise reads as mass between you and the
    source, which is what "behind a wall / through water" actually is.
    """
    sr = sr or SR
    n = int(t60 * sr)
    rng = np.random.default_rng(seed)
    ir = rng.normal(0.0, 1.0, n) * np.exp(-np.linspace(0.0, 6.9, n))
    ir = _lp(ir, damp, sr, poles=2)
    ir[: int(predelay * sr)] = 0.0
    ir /= np.sqrt((ir ** 2).sum()) or 1.0
    return np.convolve(x, ir)


# Muffled click voices.  The burst is band-limited (broad, no formant): a
# narrow resonance is what made the earlier version creak like a floorboard,
# while a band-limited burst through a diffuse tail just sounds distant.
CLICK_VOICES = {
    "wall":  dict(hp_burst=300, lp_burst=1800, thump_amp=0.12, t60=0.45, damp=900,
                  wet=0.70, attack=0.006, hp_hz=160),
    "water": dict(hp_burst=250, lp_burst=1100, thump_amp=0.16, t60=0.60, damp=650,
                  wet=0.78, attack=0.010, hp_hz=180),
    "air":   dict(hp_burst=350, lp_burst=2600, thump_amp=0.08, t60=0.30, damp=1300,
                  wet=0.55, attack=0.003, hp_hz=140),
}


def _one_click(rng, voice="wall"):
    """A click heard through something: soft onset, muted top, diffuse tail."""
    p = CLICK_VOICES[voice]
    sr = SR
    n = int(sr * 0.030)
    env = np.exp(-np.linspace(0.0, 5.0, n))
    k = int(sr * p["attack"])
    if k:
        env[:k] *= np.linspace(0.0, 1.0, k)          # distance softens the attack
    burst = rng.normal(0.0, 1.0, n) * env
    burst = _lp(_hp(burst, p["hp_burst"], sr), p["lp_burst"], sr)
    burst /= np.max(np.abs(burst)) or 1.0
    tn = int(sr * 0.060)
    thump = np.sin(2 * np.pi * 85.0 * np.arange(tn) / sr) * np.exp(-np.linspace(0, 9, tn))
    click = np.zeros(max(len(burst), tn))
    click[:len(burst)] += burst
    click[:tn] += thump * p["thump_amp"]
    click /= np.max(np.abs(click)) or 1.0
    click = _hp(click, p["hp_hz"], sr)               # keep it out of the rumble
    tail = _reverb(click, sr, t60=p["t60"], damp=p["damp"])
    tail /= np.max(np.abs(tail)) or 1.0
    out = np.zeros(len(tail))
    out[:len(click)] += click * (1.0 - p["wet"])
    out += tail * p["wet"] * 1.6
    return out / (np.max(np.abs(out)) or 1.0)


def geiger(seconds, fission_ratio, seed=0, gain_db=-11.0, voice="wall"):
    n = int(SR * seconds)
    buf = np.zeros(n)
    rng = np.random.default_rng(seed)
    interval = geiger_interval(fission_ratio)
    bank = [_one_click(rng, voice) for _ in range(4)]  # four timbres, so it varies
    t = rng.uniform(0.0, min(0.5, interval))
    while t < seconds:
        clicks = [bank[int(rng.integers(0, len(bank)))]]
        if interval < 0.5 and rng.random() < 0.30:   # burst when busy
            clicks += [bank[int(rng.integers(0, len(bank)))]
                       for _ in range(2)]
        offset = 0.0
        for c in clicks:
            i = int((t + offset) * SR)
            seg = c[: max(0, min(len(c), n - i))]
            buf[i:i + len(seg)] += seg * (0.55 + 0.45 * rng.random())
            offset += rng.uniform(0.008, 0.030)
        t += interval * rng.uniform(0.7, 1.3)
    return unit(buf) * db(gain_db)


def mix(stems):
    total = np.zeros(N)
    for buf, gain in stems:
        total += buf * db(gain)
    return total


def stereo(mono, wobble_seed=77):
    rng = np.random.default_rng(wobble_seed)
    right = mono * (1.0 + 0.002 * rng.normal(0.0, 1.0, len(mono)))
    return np.stack([mono, right], axis=1)


def write_wav(path, stereo_buf, sr=SR):
    pcm = (np.clip(stereo_buf, -1.0, 1.0) * 32767.0).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(sr)
        w.writeframes(pcm.tobytes())


def to_mp3(wav_path):
    mp3 = wav_path[:-4] + ".mp3"
    subprocess.run([FFMPEG, "-y", "-loglevel", "error", "-i", wav_path,
                    "-codec:a", "libmp3lame", "-b:a", "160k", mp3], check=False)
    return mp3


def master(x, peak_db=-8.0):
    peak = np.max(np.abs(x)) or 1.0
    return x * db(peak_db) / peak


def rms_db(x):
    return 20 * np.log10(max(np.sqrt(np.mean(x ** 2)), 1e-9))


# ------------------------------------------------------------- the states
STATES = [
    # name,          fission x, heat, coolant, pump rpm, load, stability
    ("s1_idle",        0.01, 0.10, 0.00, 0.0, 0.15, 100.0),
    ("s2_cruise",      1.00, 0.25, 0.45, 0.0, 0.45,  85.0),
    ("s3_working",     8.00, 0.60, 0.85, 0.7, 0.80,  45.0),
    ("s4_emergency",  70.00, 0.98, 1.00, 1.0, 1.00,  15.0),
]

STEM_NAMES = ["core", "mains", "flow", "pump", "strain"]


def build_state(name, fission, heat, coolant, rpm, load, stability):
    layers = [
        (stem_core(fission), g_core(heat, load)),
        (stem_mains(), g_mains(load)),
        (stem_flow(coolant, rpm), g_flow(coolant)),
        (stem_pump(rpm), g_pump(rpm)),
        (stem_strain(stability), g_strain(stability)),
    ]
    two = np.concatenate([mix(layers)] * 2)          # two loop passes, so a
    geig = geiger(2 * DUR, fission, seed=hash(name) % 999)   # 4 s cycle is audible
    full = two + geig[:len(two)]
    return name, full, [(n, g) for n, (_, g) in zip(STEM_NAMES, layers)], geiger_interval(fission)


def build_stems():
    """Each stem alone at a mid setting, so a layer can be judged on its own."""
    out = []
    for name, buf, gain in [
        ("d_core_danger", stem_core(1.0), -18.0),
        ("d_mains", stem_mains(), -20.0),
        ("d_flow", stem_flow(0.8, 0.6), -20.0),
        ("d_pump", stem_pump(0.8), -20.0),
        ("d_strain_mid", stem_strain(30.0), -20.0),
        ("d_strain_dead", stem_strain(0.0), -18.0),
    ]:
        two = np.concatenate([buf * db(gain)] * 2)
        path = os.path.join(OUT, name + ".wav")
        write_wav(path, stereo(master(two)))
        out.append(name)
    for tag, ratio in [("safe", 0.05), ("hot", 10.0), ("runaway", 100.0)]:
        g = geiger(20.0, ratio, seed=7)
        path = os.path.join(OUT, "d_geiger_" + tag + ".wav")
        write_wav(path, stereo(master(g, -6.0)))
        out.append("d_geiger_" + tag)
    # same fission level, three muffle depths: pick the distance by ear
    for voice in CLICK_VOICES:
        g = geiger(14.0, 10.0, seed=11, voice=voice)
        path = os.path.join(OUT, "d_geiger_ab_" + voice + ".wav")
        write_wav(path, stereo(master(g, -6.0)))
        out.append("d_geiger_ab_" + voice)
    return out


def main():
    os.makedirs(OUT, exist_ok=True)
    made = []
    built = []
    for state in STATES:
        name, full, layers, interval = build_state(*state)
        built.append((name, full, layers, interval))
    # one shared gain for every state: the point of the audition is that an
    # idle reactor is *quieter* than a screaming one
    scale = db(-8.0) / max(np.max(np.abs(b)) for _, b, _, _ in built)
    for name, full, layers, interval in built:
        full = full * scale
        write_wav(os.path.join(OUT, name + ".wav"), stereo(full))
        print(f"{name:14s} rms {rms_db(full):6.1f} dB  geiger every {interval:5.2f} s  "
              + "  ".join(f"{n} {g:+.0f}dB" for n, g in layers))
        made.append(name)
    made += build_stems()
    for name in made:
        to_mp3(os.path.join(OUT, name + ".wav"))
    print("wrote", len(made), "clips to", OUT)


if __name__ == "__main__":
    main()
