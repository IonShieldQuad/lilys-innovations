"""The counter's continuous voice, rendered once and looped in hardware.

Below fission 100 the geiger layer clicks.  At and above it the rate is a tone,
so the layer becomes one wall of static instead: this file, 4.00 s, rendered
periodic and shipped with loop="true", sits under the bed whenever the core is
running that hot.  Same reason as every other stem -- the engine cannot re-level
or re-pitch a playing sound, so the continuous value becomes a file.

    python tools/gen_geiger_hiss.py
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import reactor_dsp as dsp  # noqa: E402

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   "audio", "waves", "effects_lily", "lily_aux_geiger_hiss.wav")

SECONDS = 4.0


def build(seed=41):
    rng = np.random.default_rng(seed)
    n = int(dsp.SR * SECONDS)
    x = rng.normal(0.0, 1.0, n).astype(np.float32)
    # radiation static: no body, all grit -- everything under 1.2 kHz is gone
    # and the top is rolled off so it reads as a meter, not as tape hiss
    x = dsp._hp(x, 1200.0, poles=2)
    x = dsp._lp(x, 9000.0, poles=2)

    # slow swell, every partial a whole number of cycles per 4 s so the loop
    # closes on itself: the hiss breathes instead of sitting flat
    t = np.arange(n, dtype=np.float32) / dsp.SR
    am = (1.0
          + 0.22 * np.sin(2 * np.pi * 0.50 * t)
          + 0.12 * np.sin(2 * np.pi * 1.00 * t + 1.1)
          + 0.07 * np.sin(2 * np.pi * 1.75 * t + 2.3))
    x = x * am

    # sparse crackle: where the meter is being pinned, real detectors pop.  The
    # grains are laid on a 0.25 s grid so they wrap cleanly with the loop.
    grains = dsp.click_bank(voice=dsp.HARSH, grit=True, count=3, seed0=300)
    for k, pos in enumerate((0.25, 0.75, 1.50, 2.00, 2.75, 3.25)):
        g = grains[k % len(grains)]
        i = int(pos * dsp.SR)
        seg = g[: max(0, min(len(g), n - i))]
        x[i:i + len(seg)] += seg * 0.35

    x = dsp.crossfade_loop(x, ms=40, stretch=False)
    return dsp.seat(x, -13.0)


def main():
    x = build()
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    dsp.write_wav(OUT, x)
    st = dsp.stats(x)
    print("wrote", OUT)
    print(st)
    # seam: the loop point is the only place a periodic bed can click
    edge = np.abs(np.diff(np.concatenate([x[-256:], x[:256]])))
    print("worst seam: %.3f%% of peak" % (100.0 * edge.max() / max(np.abs(x).max(), 1e-9)))


if __name__ == "__main__":
    main()
