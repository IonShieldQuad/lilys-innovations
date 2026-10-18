#!/usr/bin/env python
"""Slice `graphics/reactorstuff.png` into named UI parts.

Every box below was measured from the sheet by connected-component analysis
(see the header of `prepare_reactor_ui.py` for the measurement notes).
Run:  python graphics/reactor_ui/slice_reactorstuff.py
Out:  graphics/reactor_ui/parts/<name>.png
"""
import os
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "graphics", "reactorstuff.png")
OUT = os.path.join(HERE, "parts")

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

# --- button grid: 3 colours x icons, 12px pitch, maker column included ------
BTN_COL = {  # colour key -> x of the 10px button face
    "off": 130,   # #a0a2ab  grey-blue : disabled
    "idle": 143,  # #ffffff  white     : idle / available
    "on": 156,    # #3a7fff  blue      : engaged
}
BTN_W, BTN_MARK_W = 10, 2  # face + 1px gap + 1px marker column
BTN_ROWS = [
    ("a",      141,  8),
    ("x",      150,  8),
    ("1",      159,  8),
    ("2",      168,  8),
    ("3",      177,  8),
    ("4",      186,  8),
    ("lock",   195, 11),
    ("rad",    207, 11),   # left group  (frustum / trefoil)
    ("vent",   219, 11),   # left group
]
# rows 207/219 also carry a second icon in the right group (cols 4..6)
BTN_ROWS_RIGHT = [
    ("water",  207, 11),
    ("surge",  219, 11),
]
BTN_COL_R = {"off": 169, "idle": 182, "on": 195}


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
        bbox = img.getbbox()
        written.append((name, img.size, bbox))

    for name in STATUS_ORDER:
        save("status_" + name, crop(im, (132, STATUS_Y[name], 49, 12)))
    for name, (x, y) in zip(ARC_ORDER, ARC_POS):
        save("arc_" + name, crop(im, (x, y, 49, 22)))
    for i, x in enumerate(BAR_X):
        save("bar_%d" % (i + 1), crop(im, (x, BAR_Y, 5, BAR_H)))
    save("rod_gauge", crop(im, GAUGE))
    save("screen_dark", crop(im, CRT_DARK))
    save("screen_light", crop(im, CRT_LIGHT))
    for name, y, h in BTN_ROWS:
        for col, x in BTN_COL.items():
            save("btn_%s_%s" % (name, col), crop(im, (x, y, BTN_W, h)))
    for name, y, h in BTN_ROWS_RIGHT:
        for col, x in BTN_COL_R.items():
            save("btn_%s_%s" % (name, col), crop(im, (x, y, BTN_W, h)))

    print("%-22s %-9s %s" % ("part", "size", "content bbox"))
    for name, size, bbox in written:
        print("%-22s %-9s %s" % (name, "%dx%d" % size, bbox))


if __name__ == "__main__":
    main()
