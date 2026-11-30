"""DSP shared by the reactor's shipped sound set.

This is the code behind the voices that were picked by ear, moved out of the
scratch labs so the approved sound can be re-rendered instead of re-derived:

  * the geiger click  - "veiled", measured against a real KCl counter
                        (3.4 kHz tick, 13 ms, no body, no room)
  * grit              - four 1.5-6 kHz grains over the first 10 ms of a click,
                        heavy setting, *fixed* density (she chose the blanket)
  * the damage chain  - soft clip, bit crush + sample hold, stutters,
                        dropouts, 50 Hz arcing buzz, fizz; one 0..1 knob
  * loop hygiene      - degraded buffers are no longer periodic, so the tail
                        is crossfaded into the head before it ships

Sample rates: stems ship at 22050 Hz mono (everything above 8 kHz is gone
anyway); clicks and alarms at 44100 Hz, where the transient lives.
"""
import os
import wave

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
SR = 44100


# ------------------------------------------------------------------ io
def write_wav(path, mono, sr=SR):
    """16-bit mono.  Mono because these are layers of one bed, not a scene:
    stereo doubles the file size for a 0.2% width nobody can hear."""
    if mono.ndim == 2:
        mono = mono.mean(axis=1)
    pcm = (np.clip(mono, -1.0, 1.0) * 32767.0).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(sr)
        w.writeframes(pcm.tobytes())


def resample(x, sr_from, sr_to):
    """FFT resample; the buffers are periodic or short, so this is clean."""
    if sr_from == sr_to:
        return x
    n_to = int(round(len(x) * sr_to / sr_from))
    spec = np.fft.rfft(x)
    out = np.fft.irfft(spec[: n_to // 2 + 1], n=n_to)
    return out * (len(out) / max(len(x), 1))


def db(v):
    return 10.0 ** (v / 20.0)


def level_db(x):
    peak = np.max(np.abs(x)) or 1.0
    return x / peak


def seat(x, target_db):
    """Scale a buffer so its peak sits at target_db."""
    peak = np.max(np.abs(x)) or 1.0
    return x / peak * db(target_db)


# ------------------------------------------------------------- filters
def _onepole_lp(x, fc, sr=SR):
    a = np.exp(-2.0 * np.pi * fc / sr)
    y = np.empty_like(x)
    acc = 0.0
    for i, v in enumerate(x):
        acc = (1.0 - a) * v + a * acc
        y[i] = acc
    return y


def _lp(x, fc, sr=SR, poles=2):
    y = x
    for _ in range(poles):
        y = _onepole_lp(y, fc, sr)
    return y


def _hp(x, fc, sr=SR, poles=2):
    y = x
    for _ in range(poles):
        y = y - _onepole_lp(y, fc, sr)
    return y


def reverb(x, sr=SR, t60=0.40, damp=750, predelay=0.006, seed=5):
    """Diffuse tail from damped noise, not early-reflection taps.

    Discrete taps read as a small hard room; a damped noise cloud reads as
    mass between the listener and the source.
    """
    n = int(t60 * sr)
    rng = np.random.default_rng(seed)
    ir = rng.normal(0.0, 1.0, n) * np.exp(-np.linspace(0.0, 6.9, n))
    ir = _lp(ir, damp, sr, poles=2)
    ir[: int(predelay * sr)] = 0.0
    ir /= np.sqrt((ir ** 2).sum()) or 1.0
    return np.convolve(x, ir)


# --------------------------------------------------------------- clicks
def damped_sine(f, ms, sr=SR, phase=0.0):
    n = max(2, int(sr * ms / 1000))
    t = np.arange(n) / sr
    return np.sin(2 * np.pi * f * t + phase) * np.exp(-np.linspace(0, 5.5, n))


def noise_burst(ms, rng, lo, hi, sr=SR):
    n = max(2, int(sr * ms / 1000))
    x = rng.normal(0.0, 1.0, n) * np.exp(-np.linspace(0, 5.0, n))
    x = _lp(_hp(x, lo, sr), hi, sr)
    return x / (np.max(np.abs(x)) or 1.0)


def build_click(rng, *, tick_f=3400, tick_ms=13.0, tick_amp=1.0,
                noise_ms=2.0, noise_lo=900, noise_hi=6000, noise_amp=0.35,
                body_f=550, body_amp=0.0, body_ms=12.0,
                lp=3000, hp=220, tail_t60=0.0, tail_db=-60.0, attack_ms=0.4):
    parts = [damped_sine(tick_f, tick_ms) * tick_amp,
             noise_burst(noise_ms, rng, noise_lo, noise_hi) * noise_amp]
    if body_amp > 0:
        parts.append(damped_sine(body_f, body_ms) * body_amp)
    n = max(len(p) for p in parts)
    c = np.zeros(n)
    for p in parts:
        c[:len(p)] += p
    if attack_ms > 0:
        k = int(SR * attack_ms / 1000)
        c[:k] *= np.linspace(0.0, 1.0, k)
    c = _lp(_hp(c, hp), lp)
    c /= np.max(np.abs(c)) or 1.0
    if tail_t60 > 0:
        tail = reverb(c, t60=tail_t60, damp=min(lp * 1.5, 3000))
        tail /= np.max(np.abs(tail)) or 1.0
        out = np.zeros(len(tail))
        out[:len(c)] += c
        out += tail * db(tail_db)
        return out / (np.max(np.abs(out)) or 1.0)
    return c


# The voice she picked, measured 1876 Hz centroid / 38% mid / 46% 2-8k / 16 ms.
VEILED = dict(body_amp=0.18, lp=2100, noise_hi=4000, tick_amp=1.0,
              tail_t60=0.10, tail_db=-14.0)

# The external meter on a leak: drier and brighter, so it is a different
# instrument from the ship's own counter.
HARSH = dict(body_amp=0.10, lp=6000, noise_hi=6000, tick_amp=1.0,
             tail_t60=0.05, tail_db=-22.0)


def grain(rng, ms=1.6, lo=1500, hi=6000):
    n = max(2, int(SR * ms / 1000))
    x = rng.normal(0.0, 1.0, n) * np.exp(-np.linspace(0, 6, n))
    x = _lp(_hp(x, lo), hi)
    return x / (np.max(np.abs(x)) or 1.0)


def click_with_grit(rng, grains=4, gain=0.30, spread_ms=10.0, **kw):
    """The picked click, dusted: four grains over its first 10 ms.

    Equal grains per click at every cadence is deliberate -- at runaway rate
    the grit merges into a hiss blanket, which she chose over the legible but
    tamer rate-scaled version.
    """
    base = build_click(rng, **kw)
    out = np.concatenate([base, np.zeros(int(SR * 0.02))])
    for _ in range(grains):
        g = grain(rng) * gain * (0.4 + 0.6 * rng.random())
        d = int(SR * rng.uniform(0.0, spread_ms) / 1000)
        out[d:d + len(g)] += g
    return out / (np.max(np.abs(out)) or 1.0)


def click_bank(voice=VEILED, grit=True, gains=(0.30,), count=5, seed0=100):
    """One timbre family, cycled for a couple of percent of spread.

    A different timbre per hit is what turns a click train into rain.
    """
    out = []
    for i in range(count):
        rng = np.random.default_rng(seed0 + i)
        g = gains[i % len(gains)]
        out.append(click_with_grit(rng, grains=4, gain=g, **voice)
                   if grit else build_click(rng, **voice))
    return out


def click_train(seconds, interval, bank, seed=11):
    rng = np.random.default_rng(seed)
    n = int(SR * seconds)
    buf = np.zeros(n)
    t = interval * rng.uniform(0.85, 1.15)
    k = 0
    while t < seconds:
        c = bank[k % len(bank)]
        i = int(t * SR)
        seg = c[: max(0, min(len(c), n - i))]
        buf[i:i + len(seg)] += seg * (0.7 + 0.3 * rng.random())
        k += 1
        t += interval * rng.uniform(0.9, 1.1)
    return buf / (np.max(np.abs(buf)) or 1.0)


# --------------------------------------------------------------- damage
DAMAGE_TIERS = (0.35, 0.65, 1.0)


def damage_params(t):
    """One knob, every stage interpolated together.

    t = 1 is pinned to the render she approved (drive 4.5, 8 bits, hold 4,
    1.4 stutters/s, 14 dropouts/s, buzz -22, fizz -28); the floor is already
    clearly damaged because she treats even minor damage as important.
    """
    a = float(np.clip(t, 0.0, 1.0))

    def lerp(p, q):
        return p + (q - p) * a
    return dict(drive=lerp(2.4, 4.5), bits=int(round(lerp(12, 8))),
                hold=2 if a < 0.55 else 3 if a < 0.85 else 4,
                grains=lerp(0.7, 1.4), drops=lerp(6.0, 14.0),
                hum=lerp(-30.0, -22.0), fizz=lerp(-38.0, -28.0),
                grain_len=(lerp(18, 55), lerp(34, 90)))


def crossfade_loop(x, ms=25, sr=SR, stretch=True):
    """Wrap the tail into the head, so the buffer loops without a step.

    After the wrap the last sample and the first are consecutive samples of the
    original, which is as continuous as the material itself.  `stretch` puts the
    lost `ms` back, which a retrigger clock needs (a file that is short leaves a
    hole) -- but the stretch is an FFT resample, and a circular resample smears
    that join back out.  Anything that ships with loop="true" in sounds.xml loops
    at its own length, so it passes stretch=False and keeps the clean join.
    """
    k = int(sr * ms / 1000)
    if k * 2 >= len(x):
        return x
    y = x.copy()
    ramp = np.linspace(0.0, 1.0, k)
    y[:k] = x[:k] * ramp + x[-k:] * (1.0 - ramp)
    z = y[:-k]
    return resample(z, len(z), len(x)) if stretch else z


def degrade(x, t, seed=1, sr=SR):
    p = damage_params(t)
    y = np.tanh(x * p["drive"]) / np.tanh(p["drive"])
    q = 2.0 ** (p["bits"] - 1)
    y = np.round(y * q) / q
    if p["hold"] > 1:
        y = np.repeat(y[::p["hold"]], p["hold"])[: len(y)]
    n = len(y)
    rng = np.random.default_rng(seed + 1)
    for _ in range(int(p["grains"] * n / sr)):
        lo, hi = p["grain_len"]
        ln = int(sr * rng.uniform(lo, hi) / 1000)
        i = int(rng.integers(0, max(1, n - ln * 2)))
        reps = int(rng.integers(2, 4))
        blk = y[i:i + ln * reps]
        src = x[i:i + ln]
        y[i:i + ln * reps] = np.tile(src, reps)[: len(blk)]
    rng = np.random.default_rng(seed + 2)
    for _ in range(int(p["drops"] * n / sr)):
        ln = int(sr * rng.uniform(4, 14) / 1000)
        i = int(rng.integers(0, max(1, n - ln - 1)))
        y[i:i + ln] *= 0.85 * (1.0 - rng.random())
    tt = np.arange(n) / sr
    b = np.zeros(n)
    for h, amp in ((1, 1.0), (2, 0.55), (3, 0.35), (5, 0.2), (7, 0.12)):
        b += amp * np.sin(2 * np.pi * 50.0 * h * tt + h)
    b *= 1.0 + 0.35 * np.sin(2 * np.pi * 7.3 * tt)
    y = y + b / (np.max(np.abs(b)) or 1.0) * db(p["hum"])
    y = y + _lp(np.random.default_rng(seed + 3).normal(0, 1, n), 5200) * db(p["fizz"])
    return level_db(crossfade_loop(y, sr=sr))


# ----------------------------------------------------------------- stats
def stats(x, sr=SR):
    P = np.abs(np.fft.rfft(x)) ** 2
    f = np.fft.rfftfreq(len(x), 1 / sr)
    tot = P.sum() or 1.0
    band = lambda lo, hi: P[(f >= lo) & (f < hi)].sum() / tot
    return dict(centroid=(f * P).sum() / tot, lo=band(20, 500),
                mid=band(500, 2000), hi=band(2000, 8000),
                rms=20 * np.log10(max(np.sqrt(np.mean(x ** 2)), 1e-9)))
