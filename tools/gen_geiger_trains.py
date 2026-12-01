"""The counter's continuous band: the tick, repeated at a rate.

Every rung of the counter is now the *same* click as the single tick the script
plays below fission 100 -- same waveform, same pitch, same body.  Only the rate
changes, and with it how much the clicks pile onto each other.  That was the
complaint about the first version: the trains came from a different voice, so
crossing into the continuous band changed the sound of the counter itself, from
a click to a glass tap.

The engine cannot schedule 400 sounds a second, so the trains are pre-rendered:
eight rungs, each 4.00 s at a fixed rate, rendered periodic and shipped with
loop="true".  The Lua picks the rung; the rate lives in the file.

The ladder is hers, not log-spaced.  A running plant sits between 1 and 4 kF and
there the counter has to read as a counter at rest: 12 to 16 clicks a second,
nearly flat, sitting under the bed.  The scream is the top four rungs (7 kF ->
50 kF), where the clicks stop being countable and close into a rasp.  A
log-spaced ladder spent its middle on the working band, which is exactly what
read as "too fast at 4000".

Every rung is seated at the same RMS (SEAT_RMS) instead of at the tick's peak.
Peak-normalising made the dense rungs 9 dB louder than the sparse ones, so the
counter got louder simply by going faster and the script's gain curve could not
hold the working band down.  Loudness is the gain curve's job now; the file's
job is the rate.

    python tools/gen_geiger_trains.py
"""
import os
import re
import sys
import wave

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import reactor_dsp as dsp  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT_DIR = os.path.join(ROOT, "audio", "waves", "effects_lily")
TICK_WAV = os.path.join(OUT_DIR, "lily_aux_geiger_tick.wav")
PREFIX = "lily_aux_geiger_r"
LUA = os.path.join(ROOT, "data", "scripts_lily", "lily_aux_reactor_audio.lua")

SECONDS = 4.0
# (fission, clicks per second).  The same table lives in the script as
# GEIGER_RUNGS, because the Lua cannot read a file at load time; main() asserts
# the two agree so a retune cannot ship half-done.
RUNGS = (
    (100, 10.0),     # where the single ticks hand over to a train
    (500, 12.0),
    (1500, 14.0),
    (4000, 16.0),    # top of the working band: steady, unobtrusive
    (7000, 24.0),    # the knee -- this is where it starts to complain
    (15000, 60.0),
    (30000, 140.0),
    (50000, 400.0),  # a runaway: the clicks close into a rasp
)
# Same loudness for every rung, so rate is the only thing that changes across
# the working band.  -23 dBFS is what the 10/s train measured at before, i.e. it
# leaves the approved working voice alone and brings the dense rungs down to it.
SEAT_RMS = -23.0
# A sparse click train has a big crest factor: seating it above this needs peaks
# past full scale, so the cap is the real limit at the low end.
PEAK_CAP = 0.891  # -1 dBFS


def read_wav(path):
    with wave.open(path, "rb") as w:
        assert w.getsampwidth() == 2 and w.getnchannels() == 1
        raw = w.readframes(w.getnframes())
        sr = w.getframerate()
    return np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768.0, sr


def build(tick, sr, rate, seed=700):
    rng = np.random.default_rng(seed + int(rate))
    n = int(sr * SECONDS)
    # render past the end by one click's length, then fold the overhang back
    # onto the head: the click tails that run off the end of the cycle belong at
    # the start of the next one, so the seam is continuous by construction
    # rather than by crossfade, which on a dense train is audible as a tick
    # every four seconds
    over = len(tick)
    buf = np.zeros(n + over, dtype=np.float32)

    # A whole number of clicks per cycle on an exact grid.  Positions must not
    # accumulate jitter: `i += step * random()` drifts by a few samples over
    # 400 clicks and the fold then lands the wrong part of the tail on the head,
    # which measured 96-98 % on the seam percentile (an audible tick every four
    # seconds) on three rungs.  Jitter per click, off a fixed grid, keeps the
    # file exactly periodic and still stops it sounding sampled.
    clicks = max(1, int(round(rate * SECONDS)))
    step = n / float(clicks)
    wobble = 0.013 * step
    for k in range(clicks):
        offset = 0.0 if k == 0 else float(rng.normal(0.0, wobble))
        offset = max(-0.35 * step, min(0.35 * step, offset))
        at = int(round(k * step + offset))
        at = max(0, min(n + over - 1, at))
        seg = tick[: max(0, min(len(tick), len(buf) - at))]
        if len(seg):
            buf[at:at + len(seg)] += seg * rng.uniform(0.92, 1.0)

    buf[:over] += buf[n:n + over]
    return seat(buf[:n].copy())


def seat(x):
    """Constant RMS, with the peak capped so nothing clips in the engine."""
    rms = float(np.sqrt(np.mean(x ** 2))) or 1.0
    x = x * (10.0 ** (SEAT_RMS / 20.0) / rms)
    peak = float(np.max(np.abs(x))) or 1.0
    if peak > PEAK_CAP:
        x = x * (PEAK_CAP / peak)
    return x


def lua_rungs():
    """The GEIGER_RUNGS table out of the script, so the two cannot drift."""
    with open(LUA, encoding="utf-8") as f:
        src = f.read()
    body = re.search(r"local GEIGER_RUNGS = \{(.*?)\n\}", src, re.S)
    if not body:
        raise SystemExit("GEIGER_RUNGS not found in %s" % LUA)
    rows = re.findall(r"\{\s*(\d+)\s*,\s*([\d.]+)\s*\}", body.group(1))
    if not rows:
        raise SystemExit("GEIGER_RUNGS parsed empty in %s -- a table layout change "
                         "that silently skips is worse than a failure" % LUA)
    return tuple((float(f), float(r)) for f, r in rows)


def check_lua():
    got = lua_rungs()
    want = tuple((float(f), float(r)) for f, r in RUNGS)
    if got != want:
        raise SystemExit("ladder mismatch: script %r vs generator %r" % (got, want))
    print("ladder: script and generator agree on %d rungs" % len(want))


def main():
    tick, sr = read_wav(TICK_WAV)
    print("tick %.1f ms peak %.3f from %s"
          % (1000.0 * len(tick) / sr, float(np.max(np.abs(tick))),
             os.path.basename(TICK_WAV)))
    os.makedirs(OUT_DIR, exist_ok=True)
    for idx, (fission, rate) in enumerate(RUNGS):
        path = os.path.join(OUT_DIR, "%s%d.wav" % (PREFIX, idx))
        x = build(tick, sr, rate)
        dsp.write_wav(path, x, sr)
        d = np.abs(np.diff(x))
        join = abs(x[0] - x[-1])
        rms = 20.0 * np.log10(np.sqrt(np.mean(x ** 2)) + 1e-9)
        pk = 20.0 * np.log10(np.max(np.abs(x)) + 1e-9)
        print("%s f=%6.0f rate=%5.0f/s dur=%.3fs rms=%6.1f peak=%6.1f "
              "join=%.5f (%.1f%% of internal deltas)"
              % (os.path.basename(path), fission, rate, len(x) / sr, rms, pk,
                 join, 100.0 * (d < join).mean()))
    check_lua()


if __name__ == "__main__":
    main()
