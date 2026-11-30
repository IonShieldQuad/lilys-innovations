#!/usr/bin/env python3
"""Render the aux reactor's effect animations.

Two sheets come out of here:

  lily_aux_reactor_vent   the existing blue supercritical burst at half size --
                          the radiation vent is a ring effect, not a 9-tile blast
  lily_aux_reactor_flash  the same burst in orange at half size, for the moment
                          the core is ejected as the nuke
  lily_aux_reactor_steam  a rising vapour column, built by recolouring the
                          burst's own puff frames to grey and stacking them, so
                          the steam is the same artist's shapes, not new ones
  lily_aux_reactor_arc    a four-way electric discharge, drawn here: chunky
                          pixels, cyan/white, different bolt layout per frame

    python tools/gen_reactor_anim.py            # everything
    python tools/gen_reactor_anim.py steam arc  # only these

Flat colours and hard alpha only: the game's own effects are pixel art with no
gradients, and a soft gradient next to them reads as a foreign object.
"""
import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "img", "misc")

OUT_FX = os.path.join(ROOT, "img", "effects_lily")

FRAME = 315
FRAMES = 11

# the steam plume is recoloured from the vendored blue burst's own puff frames
BLUE = os.path.join(SRC, "lily_compact_reactor_supercritical_explosion_blue.png")


def grey_puffs():
    """The burst's own puff frames (4 and 5), cut to their box and desaturated."""
    im = Image.open(BLUE).convert("RGBA")
    out = []
    for idx in (4, 5):
        f = im.crop((FRAME * idx, 0, FRAME * (idx + 1), FRAME))
        f = f.crop(f.getbbox())
        a = np.array(f).astype(np.float32)
        rgb = a[..., :3]
        lum = 0.30 * rgb[..., 0] + 0.55 * rgb[..., 1] + 0.15 * rgb[..., 2]
        # map the flat tones onto a cool grey ramp (vapour, not smoke)
        ramp = np.zeros_like(rgb)
        for ch, lo, hi in ((0, 96, 246), (1, 104, 250), (2, 112, 252)):
            ramp[..., ch] = lo + (hi - lo) * np.clip(lum / 255.0, 0, 1) ** 0.85
        a[..., :3] = ramp
        out.append(Image.fromarray(np.clip(a, 0, 255).astype(np.uint8)))
    return out


def steam():
    """8 frames of 96x128: a continuous plume.

    Three puffs are in the air at any time, each born at the emitter and living
    for the whole loop, so one is always leaving while another is at full size.
    The lifespan has to equal the frame count: with a shorter one (6 frames over
    8) the spawn spacing lands on 2 frames and the plume visibly alternates
    between two shapes instead of moving.
    """
    puffs = grey_puffs()
    W, H = 96, 128
    n = 8
    life = float(n)
    slots = 3
    base_y = H - 22       # the emitter, at the bottom of the reactor slot
    frames = []
    for k in range(n):
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        # oldest first so the freshest puff is drawn on top
        order = []
        for s in range(slots):
            age = ((k - s * life / slots) % life) / life
            order.append((age, s))
        for age, s in sorted(order, reverse=True):
            size = int(32 + 34 * age)
            alpha = (1.0 - age ** 1.8) * 0.9
            if alpha <= 0.03:
                continue
            p = puffs[s % len(puffs)]
            if (k // 2 + s) % 2:
                p = p.transpose(Image.FLIP_LEFT_RIGHT)
            p = p.resize((size, size), Image.LANCZOS)
            p.putalpha(p.getchannel("A").point(lambda v: int(v * alpha)))
            x = W // 2 - size // 2 + int(4 * math.sin(2 * math.pi * (age + s * 0.3)))
            y = int(base_y - 74 * age - size * 0.5)
            canvas.alpha_composite(p, (x, y))
        frames.append(canvas)
    strip = Image.new("RGBA", (W * n, H), (0, 0, 0, 0))
    for i, f in enumerate(frames):
        strip.alpha_composite(f, (W * i, 0))
    strip.save(os.path.join(OUT_FX, "aux_reactor_steam.png"))
    print("%-46s %dx%d  %d frames" % ("aux_reactor_steam.png", strip.width, strip.height, n))


def _draw_bolt(draw, cx, cy, pts_spec, wide_col, mid_col, core_col):
    pts = [(cx + x, cy + y) for x, y in pts_spec]
    draw.line(pts, fill=wide_col, width=3, joint="curve")
    draw.line(pts, fill=mid_col, width=2, joint="curve")
    draw.line(pts, fill=core_col, width=1, joint="curve")


def _bolt_spec(rng, ang, length, jag, steps):
    """Geometry of one jagged radial bolt, relative to the emitter."""
    spec = []
    for s in range(1, steps + 1):
        r = length * s / steps
        if s == steps:
            spec.append((math.cos(ang) * length, math.sin(ang) * length))
        else:
            a = ang + rng.normal(0, 0.06)
            spec.append((math.cos(a) * r + rng.normal(0, jag),
                         math.sin(a) * r + rng.normal(0, jag)))
    return spec


def arc():
    """6 frames of 128x128: one discharge flickering, with sparks.

    The bolt geometry is generated ONCE and only perturbed by a fraction of a
    pixel per frame -- regenerating it per frame (the first attempt) gave six
    different starbursts that jumped when looped, and walked the bright core
    around the tile.  What changes per frame is the brightness, the forks and the
    flying sparks, which is what a discharge actually does.

    Drawn at half size and upscaled nearest, so the pixels stay chunky like the
    game's own effects.
    """
    N = 128          # final size
    S = 64           # drawn at half size, upscaled nearest for chunky pixels
    n = 6
    WHITE = (255, 255, 255, 255)
    CYAN = (150, 236, 255, 255)
    DEEP = (58, 150, 208, 255)
    DIM = (28, 74, 108, 210)

    # fixed skeleton: four main bolts and one fork each, generated once
    sg = np.random.default_rng(4242)
    mains = []
    forks = []
    for b in range(4):
        ang = b * math.pi / 2 + 0.35
        mains.append(_bolt_spec(sg, ang, sg.uniform(23, 28), 1.8, 5))
        fa = ang + sg.choice([-1, 1]) * sg.uniform(0.5, 0.85)
        forks.append(_bolt_spec(sg, fa, sg.uniform(12, 17), 1.3, 4))

    frames = []
    for k in range(n):
        rng = np.random.default_rng(1000 + k * 17)
        canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        d = ImageDraw.Draw(canvas)
        cx = cy = S / 2
        # brightness palette rolls so the discharge pulses instead of blinking
        hot = k % 3 in (0, 1)
        mid = CYAN if hot else DEEP
        core = WHITE if hot else CYAN
        for b in range(4):
            jitter = [(x + rng.normal(0, 0.55), y + rng.normal(0, 0.55)) for x, y in mains[b]]
            _draw_bolt(d, cx, cy, jitter, DIM, mid, core)
            if (k + b) % 3:                      # forks come and go
                fj = [(x + rng.normal(0, 0.45), y + rng.normal(0, 0.45)) for x, y in forks[b]]
                _draw_bolt(d, cx, cy, fj, DIM, DEEP, mid)
        # the emitter: a small diamond that never moves off the centre
        r = 3
        d.polygon([(cx, cy - r), (cx + r, cy), (cx, cy + r), (cx - r, cy)], fill=core)
        # detached sparks flying outward
        for _ in range(7):
            sa = rng.uniform(0, 2 * math.pi)
            sr = rng.uniform(15, 30)
            sx, sy = cx + math.cos(sa) * sr, cy + math.sin(sa) * sr
            col = WHITE if rng.random() < 0.4 else CYAN
            d.point((sx, sy), fill=col)
            if rng.random() < 0.35:
                d.point((sx, sy + 1), fill=col)
        frames.append(canvas.resize((N, N), Image.NEAREST))
    strip = Image.new("RGBA", (N * n, N), (0, 0, 0, 0))
    for i, f in enumerate(frames):
        strip.alpha_composite(f, (N * i, 0))
    strip.save(os.path.join(OUT_FX, "aux_reactor_arc.png"))
    print("%-46s %dx%d  %d frames" % ("aux_reactor_arc.png", strip.width, strip.height, n))


def main(argv):
    jobs = argv[1:]
    # vent and flash used to be half-size re-renders of the vendored bursts; they
    # were dropped -- LANCZOS downscaling blurs the frames, and the shipped blue
    # and orange sheets are already the right pixel scale to use as-is
    if not jobs or "steam" in jobs:
        steam()
    if not jobs or "arc" in jobs:
        arc()


if __name__ == "__main__":
    main(sys.argv)
