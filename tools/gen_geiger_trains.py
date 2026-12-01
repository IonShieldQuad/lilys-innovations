"""The counter's continuous band: the tick, repeated at a rate.

Every rung of the counter is now the *same* click as the single tick the script
plays below fission 100 -- same waveform, same pitch, same body.  Only the rate
changes, and with it how much the clicks pile onto each other.  That was the
complaint about the first version: the trains came from a different voice, so
crossing into the continuous band changed the sound of the counter itself, from
a click to a glass tap.

The engine cannot schedule 400 sounds a second, so the trains are pre-rendered:
five rungs, each 4.00 s at a fixed rate, rendered periodic and shipped with
loop="true".  The Lua picks the rung; the rate lives in the file.

    python tools/gen_geiger_trains.py
"""
import os
import sys
import wave

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import reactor_dsp as dsp  # noqa: E402

OUT_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                       "audio", "waves", "effects_lily")
TICK_WAV = os.path.join(OUT_DIR, "lily_aux_geiger_tick.wav")
PREFIX = "lily_aux_geiger_r"

SECONDS = 4.0
# clicks per second: 10 at fission 100, 400 at a runaway, log-spaced between
RATES = (10.0, 25.0, 60.0, 150.0, 400.0)
# Rungs are seated at a working level rather than at the tick's own peak: the
# counter has to be able to come up loud at a runaway, and the script's gain
# curve does the quieting at nominal.  The waveform is still the tick's.
PEAK = 0.95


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

    # a fixed grid, plus a couple of percent of jitter and of level: a real
    # counter is stochastic, and an identical click every time reads as a
    # synthesizer rather than as a tube
    step = 1.0 / rate
    i = 0.0
    while i < n + over:
        at = int(i)
        seg = tick[: max(0, min(len(tick), len(buf) - at))]
        if len(seg):
            buf[at:at + len(seg)] += seg * rng.uniform(0.92, 1.0)
        i += step * sr * rng.uniform(0.97, 1.03)

    buf[:over] += buf[n:n + over]
    buf = buf[:n].copy()
    loudest = float(np.max(np.abs(buf))) or 1.0
    return buf * (PEAK / loudest)


def main():
    tick, sr = read_wav(TICK_WAV)
    print("tick %.1f ms peak %.3f from %s"
          % (1000.0 * len(tick) / sr, float(np.max(np.abs(tick))),
             os.path.basename(TICK_WAV)))
    os.makedirs(OUT_DIR, exist_ok=True)
    for idx, rate in enumerate(RATES):
        path = os.path.join(OUT_DIR, "%s%d.wav" % (PREFIX, idx))
        x = build(tick, sr, rate)
        dsp.write_wav(path, x, sr)
        d = np.abs(np.diff(x))
        join = abs(x[0] - x[-1])
        rms = 20.0 * np.log10(np.sqrt(np.mean(x ** 2)) + 1e-9)
        print("%s rate=%5.0f/s dur=%.3fs rms=%6.1f dB join=%.5f (%.1f%% of internal deltas)"
              % (os.path.basename(path), rate, len(x) / sr, rms,
                 join, 100.0 * (d < join).mean()))


if __name__ == "__main__":
    main()
