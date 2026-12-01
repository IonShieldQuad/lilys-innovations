"""The counter's continuous band, built out of clicks rather than a hiss.

Her call, and the right one: a hot core is still a Geiger counter, so the top of
the range is a *click train* whose clicks have fused -- 10 a second at fission
100, four hundred a second at a runaway.  A hiss reads as escaping steam; a
fused train reads as radiation.

The engine cannot schedule 400 sounds a second, so the trains are pre-rendered.
Five rungs, log-spaced over the band, each one 4.00 s of a fixed rate, rendered
periodic and shipped with loop="true".  The Lua picks the rung and starts it;
the rate is a property of the file, exactly like every other rung in the bed.

    python tools/gen_geiger_trains.py
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import reactor_dsp as dsp  # noqa: E402

OUT_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                       "audio", "waves", "effects_lily")
PREFIX = "lily_aux_geiger_r"

SECONDS = 4.0
# clicks per second.  Above ~40/s the individual hits stop being separable and
# the train starts reading as a tone; the top rungs are there for the runaway.
RATES = (10.0, 25.0, 60.0, 150.0, 400.0)


def build(rate, seed=500):
    rng = np.random.default_rng(seed + int(rate))
    n = int(dsp.SR * SECONDS)
    buf = np.zeros(n, dtype=np.float32)

    # articulation: a click that outlives its own interval turns the train into
    # mud, so the louder rungs get shorter ticks (0.09 s down to ~2 ms)
    tick_ms = min(0.090, 0.80 / rate) * 1000.0
    voice = dict(dsp.HARSH)
    voice["tick_ms"] = tick_ms
    bank = dsp.click_bank(voice=voice, grit=True, count=4, seed0=600 + int(rate))

    # a fixed grid with a couple of percent of jitter -- the rate is the reading,
    # so it stays true, but a perfectly regular train sounds like a metronome
    step = 1.0 / rate
    k = 0
    i = 0
    while i < n:
        c = bank[k % len(bank)]
        seg = c[: max(0, min(len(c), n - i))]
        buf[i:i + len(seg)] += seg * (0.65 + 0.35 * rng.random())
        k += 1
        i += int(step * dsp.SR * rng.uniform(0.94, 1.06))

    buf = dsp.crossfade_loop(buf, ms=30, stretch=False)
    return dsp.seat(buf, -11.0)


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    for idx, rate in enumerate(RATES):
        path = os.path.join(OUT_DIR, "%s%d.wav" % (PREFIX, idx))
        x = build(rate)
        dsp.write_wav(path, x)
        # the seam is the only place a looped train can hiccup
        d = np.abs(np.diff(x))
        join = abs(x[0] - x[-1])
        print("%s rate=%5.0f/s dur=%.3fs join=%.5f (%.1f%% of internal deltas)"
              % (os.path.basename(path), rate, len(x) / dsp.SR,
                 join, 100.0 * (d < join).mean()))


if __name__ == "__main__":
    main()
