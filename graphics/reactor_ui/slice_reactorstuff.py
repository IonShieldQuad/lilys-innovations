#!/usr/bin/env python
"""Slice `graphics/reactorstuff.png` into named UI parts.

Every box below was measured from the sheet by connected-component / colour-run
scans (see compose_reactor_ui.py for the derived layout).

Button grid, measured:
  faces are **12x8** (tall ones 12x11) with the same shape on every palette:
  a 1 px inset top/bottom row, 3 px thick rounded sides, transparent interior
  and the glyph punched in the palette colour.
  Palette columns: disabled #a0a2ab, enabled #ffffff, hover #3a7fff, pitch 13.
  Left group base x=143 (130/143/156), right group base x=182 (169/182/195).
  Icon rows: y = 141 auto, 150 scram, 159..186 cables 1-4 (pitch 9).
  Tall (ability-sized) rows: y = 207 and 219.
  A toggle also exists in the right group, where the same face carries a 1x2
  #fbf236 tab either side (x = face-2 and face+13) at y+3..y+4.

Status labels, measured: seven 49x12 labels, two text lines, pitch 17, y=12+17i.
  The sheet orders them by severity, not alphabetically:
  OFFLINE(grey) STALL(cyan) NOMINAL(green) HEATING(yellow) WARNING(orange)
  DANGER(red) GOODBYE(dark red).
  Names confirmed two ways: the old UI shipped exactly these seven state assets,
  and their ink-mass ranking (stall < danger < offline < nominal < heating <
  goodbye < warning) matches the sheet's labels rank for rank.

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

# --- status labels ---------------------------------------------------------
STATUS_ORDER = ["offline", "stall", "nominal", "heating", "warning", "danger", "goodbye"]
STATUS_Y = {"offline": 12, "stall": 29, "nominal": 46, "heating": 63,
            "warning": 80, "danger": 97, "goodbye": 114}

# --- heat arc: 6 x (49x22) colour variants ---------------------------------
ARC_POS = [(185, 62), (235, 62), (185, 85), (235, 85), (185, 109), (235, 109)]
ARC_ORDER = ["stall", "heating", "nominal", "warning", "danger", "meltdown"]

# --- vertical segmented bars: 4 x (5x71) -----------------------------------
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
BTN_FACE_W, BTN_H, BTN_H_TALL = 12, 8, 11
PAL_OFFSET = {"dim": -13, "lit": 0, "hot": 13}
PAL = ["dim", "lit", "hot"]
BTN_L, BTN_R = 143, 182          # enabled-palette column of each group
TAB = (0xfb, 0xf2, 0x36, 255)

BTN_ROWS = [("auto", 141), ("scram", 150), ("1", 159), ("2", 168), ("3", 177), ("4", 186)]
BTN_TOGGLES = {"auto", "1", "2", "3", "4"}
BTN_TALL = [("rad", 207, BTN_L), ("vent", 219, BTN_L),
            ("locked", 207, BTN_R), ("surge", 219, BTN_R)]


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

    def button(base_x, y, h, pal, toggled):
        """14-wide sprite: [1px tab][12px face][1px tab]; the tab column is
        empty unless this is the toggled-on variant."""
        img = Image.new("RGBA", (BTN_FACE_W + 2, h), (0, 0, 0, 0))
        face_x = base_x + PAL_OFFSET[pal]
        img.alpha_composite(im.crop((face_x, y, face_x + BTN_FACE_W, y + h)), (1, 0))
        if toggled:
            px = img.load()
            for ty in (3, 4):
                if ty < h:
                    px[0, ty] = TAB
                    px[BTN_FACE_W + 1, ty] = TAB
        return img

    for icon, y in BTN_ROWS:
        for pal in PAL:
            save("btn_%s_n_%s" % (icon, pal), button(BTN_L, y, BTN_H, pal, False))
            if icon in BTN_TOGGLES:
                save("btn_%s_t_%s" % (icon, pal), button(BTN_R, y, BTN_H, pal, True))
    for icon, y, base_x in BTN_TALL:
        for pal in PAL:
            save("btn_%s_n_%s" % (icon, pal), button(base_x, y, BTN_H_TALL, pal, False))

    # --- pieces carried over from the previous UI --------------------------
    rod = Image.open(os.path.join(LEGACY, "lily_aux_reactor_rod.png")).convert("RGBA")
    save("rod_black", crop(rod, (19, 44, 3, 51)))     # middle 3 of its 4 columns
    for side, name in (("l", "blue"), ("r", "red")):
        nd = Image.open(os.path.join(LEGACY, "lily_aux_reactor_rod_needle_%s.png" % side)).convert("RGBA")
        bb = nd.getbbox()
        save("needle_" + name, crop(nd, (bb[0], bb[1], 8, 3)))
    haz = Image.open(os.path.join(LEGACY, "fission_hazard.png")).convert("RGBA")
    hb = haz.getbbox()                                 # 22x13 orange alarm screen
    save("screen_hazard", crop(haz, (hb[0], hb[1], hb[2] - hb[0], hb[3] - hb[1])))

    print("%-26s %-9s %s" % ("part", "size", "content bbox"))
    for name, size, bbox in written:
        print("%-26s %-9s %s" % (name, "%dx%d" % size, bbox))
    print("total parts: %d" % len(written))


if __name__ == "__main__":
    main()
