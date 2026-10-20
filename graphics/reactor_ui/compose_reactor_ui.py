#!/usr/bin/env python
"""Build the reworked Aux-Reactor UI textures from `graphics/reactorstuff.png`.

Design notes (all measured from the sheet, not eyeballed):

  * Panel A (sheet 6,3  57x145) is the full layout: header, heatsink control row,
    heat arc, bars, rod gauge, CRT, button column.  Panel B (6,152  57x135) is the
    same panel with the control row removed -- every element below the header sits
    exactly 10 px higher (arc 32->22, gauge 56->46, CRT 115->105, buttons 56->46).
    So the heatsink block is that row, and B is the compact variant for ships
    without the Extra Heatsinks augment.
  * Every sub-element of the mock exists a second time as a detached part on the
    right half of the sheet, which is what makes "slice + rebake" possible:
        status labels  49x12 at x=132, y=12+17i          (7 heat/status states)
        heat arc       49x22 arch, 6 palettes            (511/511 pixel mask match
                       with the mock's dome at panel-local (4,32))
        rod gauge      21x57 at (213,141)                (5 zone ticks red..cyan)
        segment bars   5x71  at x=215/223/231/239, y=204 (24 segments, 3px pitch)
        button faces   10x(8|11) at x=131/144/157 and 170/183/196, plus 1px side
                       tab columns -> 12 px sprites
        CRT screen     19x12 at (238,141) dark and (238,154) light
    The control rod and its two markers are carried over from the previous UI
    (`legacy/`), because the sheet does not redraw them.
  * Canvas convention: art + PAD px of transparent margin on every side so the
    outer glow has room.  The old art used 2-3px; the new set uses 5.

Offsets are baked: every emitted PNG is the same canvas and is drawn at the
single anchor (REACTOR_X, REACTOR_Y) by the Lua.  `ui_manifest.json` mirrors the
numbers below and `check_ui_consistency.py` keeps the two sides in sync.
"""
import json
import os
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
PARTS = os.path.join(HERE, "parts")
OUT = os.path.join(ROOT, "img", "systemUI")
PREVIEW = os.path.join(HERE, "preview")

# ---------------------------------------------------------------- layout ----
PAD = 5                       # glow margin (all four sides)
PANEL = (57, 145)             # full panel, tail included
CANVAS = (PANEL[0] + 2 * PAD, PANEL[1] + 2 * PAD)
COMPACT_SHIFT = 10            # px everything below the header moves up, no heatsink

STATUS = (4, 4, 49, 12)
ARC = (4, 32, 49, 22)
ARC_PIVOT = (24.5, 30.0)      # circle centre, tile-local (fitted to the mask)
ARC_R_OUT, ARC_R_IN = 33.0, 25.0
ARC_A0, ARC_A1 = 202.7, 336.3  # degrees, screen coords (y down), cold -> hot
BAR_W = (4, 56, 5, 71)        # water
BAR_P = (11, 56, 5, 71)       # power
GAUGE = (18, 56, 21, 57)
ROD_CH = (27, 59, 3, 51)      # rod channel inside GAUGE (3px wide, 51 tall)
NEEDLE_AT = (18, 107)         # 8x3 markers beside the channel
NEEDLE_PIVOT = (33, 53)       # fission needle pivot: core-dial centre (canvas)
NEEDLE_RIGHT_X = 31
CRT = (19, 115, 19, 12)
CRT_TRACE = (21, 117, 15, 8)  # live area inside the CRT screen
BTN_FACE_X = 42               # 10px face; the sprite is 12 wide from x-1
BTN_Y = [56, 66, 76, 86, 96, 106, 116]
BTN_H = [8, 8, 8, 8, 8, 8, 11]

# heatsink control row (full panel only): two round keys + the striped capsule
HS_DISCONNECT = (4, 22, 11, 11)
HS_CONNECT = (42, 22, 11, 11)
HS_CAPSULE = (19, 22, 19, 7)

BG = (0x0a, 0x16, 0x21, 255)
ROD_EMPTY = (0x0d, 0x0d, 0x0d, 255)

ZONES = ["stall", "heating", "nominal", "warning", "danger", "meltdown"]
STATUSES = ["offline", "stall", "heating", "nominal", "warning", "danger", "doomed"]
ABILITY = ["locked", "rad", "water", "vent", "surge", "nuke"]
PALETTES = ["dim", "lit", "hot"]      # disabled / enabled / hover
PAL_SUFFIX = {"dim": "off", "lit": "on", "hot": "select2"}
TOGGLES = ("auto", "1", "2", "3", "4")


def part(name):
    return Image.open(os.path.join(PARTS, name + ".png")).convert("RGBA")


def blank(img, box):
    x, y, w, h = box
    ImageDraw.Draw(img).rectangle([x, y, x + w - 1, y + h - 1], fill=BG)


def paste_canvas(dst, src, at):
    dst.alpha_composite(src, (at[0] + PAD, at[1] + PAD))


# ------------------------------------------------------------- base panel ---
def build_base(panel_name):
    """Panel chrome with the live elements removed.

    The heat arc's unlit ring stays in (dimmed); everything that animates is
    blanked and comes back as its own layer.
    """
    base = part(panel_name).copy()

    am = part("arc_nominal").split()[3]
    ring = base.crop((ARC[0], ARC[1], ARC[0] + ARC[2], ARC[1] + ARC[3])).copy()
    px, apx = ring.load(), am.load()
    for y in range(ARC[3]):
        for x in range(ARC[2]):
            if not apx[x, y]:
                px[x, y] = (0, 0, 0, 0)          # outside the ring -> clear
                continue
            r, g, b, a = px[x, y]
            if not a:
                continue
            if (r, g, b) == (0xff, 0xff, 0xff):
                continue                          # keep the rim white
            k = 0.38
            px[x, y] = (int(r * k + BG[0] * (1 - k)), int(g * k + BG[1] * (1 - k)),
                        int(b * k + BG[2] * (1 - k)), 255)
    base.alpha_composite(ring, (ARC[0], ARC[1]))

    blank(base, STATUS)
    blank(base, (BAR_W[0], 56, 12, 71))
    blank(base, GAUGE)
    blank(base, (BTN_FACE_X - 1, 56, 12, 71))
    blank(base, CRT)
    return base


def build_nuke_button(palette):
    """The sheet ships lock/rad/water/vent/surge but no 'nuke'; draw one in the
    same punched-hole style by erasing a mushroom silhouette from the face."""
    face = part("btn_rad_n_%s" % palette).copy()
    glyph = [
        "..##..",
        "######",
        "######",
        "..##..",
        "..##..",
        ".####.",
    ]
    px = face.load()
    for gy, row in enumerate(glyph):
        for gx, c in enumerate(row):
            if c == "#":
                x, y = 2 + gx, 4 + gy
                if 0 <= x < face.width and 0 <= y < face.height:
                    px[x, y] = (0, 0, 0, 0)
    return face


# ------------------------------------------------------------------ main ----
def main():
    os.makedirs(OUT, exist_ok=True)
    os.makedirs(PREVIEW, exist_ok=True)
    written = []

    def emit(name, art, at):
        canvas = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
        paste_canvas(canvas, art, at)
        canvas.save(os.path.join(OUT, name + ".png"))
        written.append((name, at, art.size))

    # static chrome: full (with heatsink row) and compact (without)
    emit("lily_aux_reactor2_base", build_base("panel_full"), (0, 0))
    emit("lily_aux_reactor2_base_compact", build_base("panel_compact"), (0, 0))

    for s in STATUSES:
        name = "goodbye" if s == "doomed" else s
        emit("lily_aux_reactor2_status_" + name, part("status_" + s), STATUS[:2])

    for z in ZONES:
        emit("lily_aux_reactor2_arc_" + z, part("arc_" + z), ARC[:2])

    emit("lily_aux_reactor2_waterbar_off", part("bar_3"), BAR_W[:2])
    emit("lily_aux_reactor2_waterbar_on", part("bar_4"), BAR_W[:2])
    emit("lily_aux_reactor2_powerbar_off", part("bar_1"), BAR_P[:2])
    emit("lily_aux_reactor2_powerbar_on", part("bar_2"), BAR_P[:2])

    # rod gauge, empty channel, black rod and its two markers
    emit("lily_aux_reactor2_rod_gauge", part("rod_gauge"), GAUGE[:2])
    emit("lily_aux_reactor2_rod_track",
         Image.new("RGBA", (ROD_CH[2], ROD_CH[3]), ROD_EMPTY), ROD_CH[:2])
    emit("lily_aux_reactor2_rod", part("rod_black"), ROD_CH[:2])
    emit("lily_aux_reactor2_needle_blue", part("needle_blue"), NEEDLE_AT)
    emit("lily_aux_reactor2_needle_red", part("needle_red"),
         (NEEDLE_RIGHT_X, NEEDLE_AT[1]))

    emit("lily_aux_reactor2_crt_on", part("screen_light"), CRT[:2])
    emit("lily_aux_reactor2_crt_off", part("screen_dark"), CRT[:2])

    # buttons: 7 slots, the last one the tall ability key.  File names follow the
    # engine's Button convention (_off/_on/_select2) because OnInit loads those
    # three by name; palettes map off=disabled(grey), on=enabled(white),
    # select2=hover(blue).  Toggles (auto, cables) also get a "t" variant whose
    # two yellow side tabs mean "on".
    slots = ["auto", "scram", "1", "2", "3", "4", "ability"]
    for i, slot in enumerate(slots):
        icons = ABILITY if slot == "ability" else [slot]
        for icon in icons:
            variants = ["n", "t"] if icon in TOGGLES else ["n"]
            for var in variants:
                for pal in PALETTES:
                    src = pal if icon != "locked" else "dim"
                    if icon == "nuke":
                        art = build_nuke_button(src)
                    else:
                        art = part("btn_%s_%s_%s" % (icon, var, src))
                    emit("lily_aux_reactor2_btn_%s_%s_%s" % (icon, var, PAL_SUFFIX[pal]),
                         art, (BTN_FACE_X - 1, BTN_Y[i]))

    manifest = {
        "canvas": list(CANVAS),
        "pad": PAD,
        "panel": list(PANEL),
        "compact_shift": COMPACT_SHIFT,
        "offset": {"x": PAD, "y": PAD},
        "arc": {"x": ARC[0], "y": ARC[1], "w": ARC[2], "h": ARC[3],
                "pivot": list(ARC_PIVOT), "r_out": ARC_R_OUT, "r_in": ARC_R_IN,
                "a0": ARC_A0, "a1": ARC_A1},
        "bars": {"water": list(BAR_W), "power": list(BAR_P)},
        "gauge": list(GAUGE),
        "rod_channel": list(ROD_CH),
        "needles": {"left": list(NEEDLE_AT), "right": [NEEDLE_RIGHT_X, NEEDLE_AT[1]],
                    "size": [8, 3]},
        "needle_pivot": list(NEEDLE_PIVOT),
        "crt": list(CRT),
        "crt_trace": list(CRT_TRACE),
        "buttons": [{"slot": s, "x": BTN_FACE_X, "y": BTN_Y[i], "h": BTN_H[i]}
                    for i, s in enumerate(slots)],
        "heatsink": {"disconnect": list(HS_DISCONNECT), "connect": list(HS_CONNECT),
                     "capsule": list(HS_CAPSULE)},
    }
    with open(os.path.join(HERE, "ui_manifest.json"), "w") as f:
        json.dump(manifest, f, indent=2)

    print("canvas %dx%d, %d layers written to img/systemUI" % (CANVAS + (len(written),)))
    for n, at, size in written:
        print("  %-42s at %-11s %dx%d" % (n, at, size[0], size[1]))


if __name__ == "__main__":
    main()
