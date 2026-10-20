#!/usr/bin/env python
"""Slice `graphics/reactorstuff.png` into named UI parts.

Every box below was measured from the sheet by connected-component / colour-run
scans (see compose_reactor_ui.py for the derived layout).

Button grid, measured precisely:
  faces are **10 px wide** at x = 131, 144, 157 (left group) and 170, 183, 196
  (right group), pitch 13.  The three palettes are p=#a0a2ab (disabled),
  W=#ffffff (enabled), Z=#3a7fff (hover).
  A button that can be toggled also appears in a second copy whose two side
  columns (x = face-1 and face+10) carry a 1x2 #fbf236 tab at y+3..y+4 -- that
  is the "on" marker, so each toggle ships as two variants.
  Rows 207 and 219 put a *second, different* icon in the right group (rad|water,
  vent|surge) instead of a toggle variant.

Run:  python graphics/reactor_ui/slice_reactorstuff.py
Out:  graphics/reactor_ui/parts/<name>.png
"""
import os
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "graphics", "reactorstuff.png")
OUT = os.path.join(HERE, "parts")
LEGACY = os.path.join(HERE, "legacy")

# --- status labels: 7 x (49x12), two text lines, pitch 17, top row y=12 ------
# The sheet orders these by HUE, not by game state: the green one is NOMINAL
# (it matches the mock panel's own header glyph-for-glyph) and the yellow one
# below it is HEATING.  Verified by overlap: green label vs mock header = 265/266.
STATUS_Y = {"offline": 12, "stall": 29, "nominal": 46,
            "heating": 63, "warning": 80, "danger": 97, "doomed": 114}
STATUS_ORDER = ["offline", "stall", "heating", "nominal", "warning", "danger", "doomed"]

# --- heat arc: 6 x (49x22) colour variants ---------------------------------
ARC_POS = [(185, 62), (235, 62), (185, 85), (235, 85), (185, 109), (235, 109)]
ARC_ORDER = ["stall", "heating", "nominal", "warning", "danger", "meltdown"]

# --- vertical segmented bars: 4 x (5x71) ------------------------------------
BAR_X = [215, 223, 231, 239]
BAR_Y = 204
BAR_H = 71

# --- central rod gauge: 21x57 ----------------------------------------------
GAUGE = (213, 141, 21, 57)

# --- screen boxes: 2 x (19x12) ---------------------------------------------
CRT_DARK = (238, 141, 19, 12)
CRT_LIGHT = (238, 154, 19, 12)

# --- panels ----------------------------------------------------------------
# Same design; the compact one has the heatsink control row removed, which
# pulls everything below the header up by exactly 10 px (measured: arc 32->22,
# button rows 56->46, height 145->135).
PANEL_FULL = (6, 3, 57, 145)
PANEL_COMPACT = (6, 152, 57, 135)

# --- button grid -----------------------------------------------------------
BTN_FACE_W, BTN_H, BTN_H_TALL = 10, 8, 11
BTN_LEFT_X = [131, 144, 157]      # palettes: disabled / enabled / hover
BTN_RIGHT_X = [170, 183, 196]
BTN_PAL = ["dim", "lit", "hot"]
TAB = (0xfb, 0xf2, 0x36)
BTN_TOGGLES = [("auto", 141, 8), ("1", 159, 8), ("2", 168, 8),
               ("3", 177, 8), ("4", 186, 8)]
BTN_PLAIN = [("scram", 150, 8)]            # the X key: no toggle variant
BTN_TALL = [("locked", 195, 11), ("rad", 207, 11), ("vent", 219, 11)]
BTN_TALL_RIGHT = [("water", 207, 11), ("surge", 219, 11)]


def crop(im, box):
    x, y, w, h = box
    return im.crop((x, y, x + w, y + h))


def main():
    os.makedirs(OUT, exist_ok=True)
    im = Image.open(SRC).convert("RGBA")
    assert im.size == (290, 290), im.size
    written = []

    def save(name, img):
        img.save(os.path.join(OUT, name + ".png"))
        written.append((name, img.size, img.getbbox()))

    for name in STATUS_ORDER:
        save("status_" + name, crop(im, (132, STATUS_Y[name], 49, 12)))
    for name, (x, y) in zip(ARC_ORDER, ARC_POS):
        save("arc_" + name, crop(im, (x, y, 49, 22)))
    for i, x in enumerate(BAR_X):
        save("bar_%d" % (i + 1), crop(im, (x, BAR_Y, 5, BAR_H)))
    save("rod_gauge", crop(im, GAUGE))
    save("screen_dark", crop(im, CRT_DARK))
    save("screen_light", crop(im, CRT_LIGHT))
    save("panel_full", crop(im, PANEL_FULL))
    save("panel_compact", crop(im, PANEL_COMPACT))

    def button(face_x, y, h, toggled):
        """12-wide sprite: [side tab][10px face][side tab]."""
        img = Image.new("RGBA", (12, h), (0, 0, 0, 0))
        img.alpha_composite(im.crop((face_x, y, face_x + BTN_FACE_W, y + h)), (1, 0))
        if toggled:
            px = img.load()
            for ty in (3, 4):
                px[0, ty] = TAB + (255,)
                px[11, ty] = TAB + (255,)
        return img

    for icon, y, h in BTN_TOGGLES:
        for pi, pal in enumerate(BTN_PAL):
            save("btn_%s_n_%s" % (icon, pal), button(BTN_LEFT_X[pi], y, h, False))
            save("btn_%s_t_%s" % (icon, pal), button(BTN_RIGHT_X[pi], y, h, True))
    for icon, y, h in BTN_PLAIN:
        for pi, pal in enumerate(BTN_PAL):
            save("btn_%s_n_%s" % (icon, pal), button(BTN_LEFT_X[pi], y, h, False))
    for icon, y, h in BTN_TALL:
        for pi, pal in enumerate(BTN_PAL):
            save("btn_%s_n_%s" % (icon, pal), button(BTN_LEFT_X[pi], y, h, False))
    for icon, y, h in BTN_TALL_RIGHT:
        for pi, pal in enumerate(BTN_PAL):
            save("btn_%s_n_%s" % (icon, pal), button(BTN_RIGHT_X[pi], y, h, False))

    # --- pieces carried over from the previous UI (control rod + markers) ---
    rod = Image.open(os.path.join(LEGACY, "lily_aux_reactor_rod.png")).convert("RGBA")
    save("rod_black", crop(rod, (19, 44, 3, 51)))     # middle 3 of its 4 columns
    for side, name in (("l", "blue"), ("r", "red")):
        nd = Image.open(os.path.join(LEGACY, "lily_aux_reactor_rod_needle_%s.png" % side)).convert("RGBA")
        bb = nd.getbbox()
        save("needle_" + name, crop(nd, (bb[0], bb[1], 8, 3)))

    print("%-24s %-9s %s" % ("part", "size", "content bbox"))
    for name, size, bbox in written:
        print("%-24s %-9s %s" % (name, "%dx%d" % size, bbox))
    print("total parts: %d" % len(written))


if __name__ == "__main__":
    main()
