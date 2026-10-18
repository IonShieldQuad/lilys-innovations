#!/usr/bin/env python
"""Build the reworked Aux-Reactor UI textures from `graphics/reactorstuff.png`.

Design notes (all measured from the sheet, not eyeballed):

  * Panel A (sheet 6,3  57x145) is the approved layout mock; panel B is the same
    panel with a different header state, confirming the header is a swap-out.
  * Every sub-element of the mock exists a second time as a detached part on the
    right half of the sheet, which is what makes "slice + rebake" possible:
        status labels  49x12 at x=132, y=12+17i          (7 heat/status states)
        heat arc       49x22 49-wide arch, 6 palettes     (matches the mock's dome
                       with 511/511 pixel mask overlap at panel-local (4,32))
        rod gauge      21x57 at (213,141)                 (5 zone ticks red..cyan)
        segment bars   5x71  at x=215/223/231/239, y=204  (24 segments, 3px pitch)
        button faces   10x(8|11) at x=130/143/156 (+169/182/195 right group)
        CRT screen     19x12 at (238,141) dark and (238,154) light
  * Canvas convention: art + PAD px of transparent margin on every side so the
    outer glow has room.  The old art used 2-3px; the new set uses 5.

Offsets are baked: every emitted PNG is the same canvas and is drawn at the
single anchor (REACTOR_X, REACTOR_Y) by the Lua.  The Lua constants in
`ui_manifest.json` mirror the numbers below, so both sides stay in sync.
"""
import json
import os
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "graphics", "reactorstuff.png")
PARTS = os.path.join(HERE, "parts")
OUT = os.path.join(ROOT, "img", "systemUI")
PREVIEW = os.path.join(HERE, "preview")

# ---------------------------------------------------------------- layout ----
PAD = 5                      # glow margin (all four sides)
PANEL = (57, 145)            # panel A art size, tail included
CANVAS = (PANEL[0] + 2 * PAD, PANEL[1] + 2 * PAD)

STATUS = (4, 4, 49, 12)
ARC = (4, 32, 49, 22)
ARC_PIVOT = (24.5, 30.0)     # circle centre, tile-local (fitted to the mask)
ARC_R_OUT, ARC_R_IN = 33.0, 25.0
ARC_A0, ARC_A1 = 202.7, 336.3  # degrees, screen coords (y down), cold -> hot
BAR_W = (4, 56, 5, 71)       # water
BAR_P = (11, 56, 5, 71)      # power
GAUGE = (18, 56, 21, 57)
ROD_CH = (27, 59, 3, 51)     # rod channel inside GAUGE (3px wide, 51 tall)
NEEDLE_AT = (27, 108)        # marker sprites sit on the channel floor (3x3)
CRT = (19, 115, 19, 12)
CRT_TRACE = (21, 117, 15, 8)  # live area inside the CRT screen
BTN_X = 42
BTN_Y = [56, 66, 76, 86, 96, 106, 115]
BTN_H = [8, 8, 8, 8, 8, 8, 11]

BG = (0x0a, 0x16, 0x21, 255)

ZONES = ["stall", "heating", "nominal", "warning", "danger", "meltdown"]
STATUSES = ["offline", "stall", "heating", "nominal", "warning", "danger", "doomed"]
ABILITY = ["locked", "rad", "water", "vent", "surge", "nuke"]
PALETTES = ["dim", "lit", "hot"]   # unavailable / available / engaged


def part(name):
    return Image.open(os.path.join(PARTS, name + ".png")).convert("RGBA")


def blank(img, box):
    """Fill a panel-local box with the panel background colour."""
    x, y, w, h = box
    ImageDraw.Draw(img).rectangle([x, y, x + w - 1, y + h - 1], fill=BG)


def paste_canvas(dst, src, at):
    """Paste panel-local `src` at panel-local `at`, honouring alpha."""
    dst.alpha_composite(src, (at[0] + PAD, at[1] + PAD))


# ------------------------------------------------------------- base panel ---
def build_base(sheet):
    base = sheet.crop((6, 3, 6 + PANEL[0], 3 + PANEL[1])).copy()

    # --- dim the heat arc ring in place (the mock's ring == the tile mask) ---
    am = part("arc_nominal").split()[3]
    ring = base.crop((ARC[0], ARC[1], ARC[0] + ARC[2], ARC[1] + ARC[3])).copy()
    rpx, apx = ring.load(), am.load()
    px = ring.load()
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
            px[x, y] = (
                int(r * k + BG[0] * (1 - k)),
                int(g * k + BG[1] * (1 - k)),
                int(b * k + BG[2] * (1 - k)),
                255,
            )
    base.alpha_composite(ring, (ARC[0], ARC[1]))

    # --- erase the live elements; they come back as their own layers -------
    blank(base, STATUS)
    blank(base, (BAR_W[0], 56, 12, 71))
    blank(base, GAUGE)
    blank(base, (BTN_X, 56, 10, 71))
    blank(base, CRT)
    return base


# ------------------------------------------------------------ rod fill -----
def build_rod():
    """A 3x51 energised column that slides inside the gauge channel."""
    w, h = ROD_CH[2], ROD_CH[3]
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    for i in range(0, h, 3):
        hot = i < 6
        col = (0xff, 0xf5, 0x45, 255) if hot else (0x6d, 0xf5, 0xff, 255)
        d.rectangle([0, i, w - 1, min(i + 1, h - 1)], fill=col)
    # 1px bright rim so the column reads against the dark channel
    for y in range(h):
        img.putpixel((0, y), (0xff, 0xff, 0xff, 255))
        img.putpixel((w - 1, y), (0x61, 0xb1, 0xf5, 255))
    return img


def build_needle(fill):
    img = Image.new("RGBA", (3, 3), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rectangle([0, 1, 2, 1], fill=fill)
    d.point((1, 0), fill=fill)
    d.point((1, 2), fill=fill)
    return img


def build_nuke_button(palette):
    """The sheet ships lock/rad/water/vent/surge but no 'nuke'; draw one in the
    same punched-hole style by erasing a mushroom silhouette from the face."""
    face = part("btn_rad_" + PAL_MAP[palette]).copy()
    # 6x6 mushroom cloud, in face-local coordinates
    glyph = [
        "..##..",
        "######",
        "######",
        "..##..",
        "..##..",
        ".####.",
    ]
    x0, y0 = 2, 3
    px = face.load()
    for gy, row in enumerate(glyph):
        for gx, c in enumerate(row):
            if c == "#":
                x, y = x0 + gx, y0 + gy
                if 0 <= x < face.width and 0 <= y < face.height:
                    px[x, y] = (0, 0, 0, 0)
    return face


EMPTY = {(0, 0, 0, 0)}

PAL_MAP = {"dim": "off", "lit": "idle", "hot": "on"}
ICON_MAP = {"locked": "lock"}


def build_button(icon, palette):
    if icon == "nuke":
        return build_nuke_button(palette)
    return part("btn_%s_%s" % (ICON_MAP.get(icon, icon), PAL_MAP[palette]))


# ------------------------------------------------------------------ main ----
def main():
    os.makedirs(OUT, exist_ok=True)
    os.makedirs(PREVIEW, exist_ok=True)
    sheet = Image.open(SRC).convert("RGBA")

    base = build_base(sheet)
    written = []

    def emit(name, art, at):
        canvas = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
        paste_canvas(canvas, art, at)
        path = os.path.join(OUT, name + ".png")
        canvas.save(path)
        written.append((name, at, art.size))

    # static chrome
    emit("lily_aux_reactor2_base", base, (0, 0))

    # header status labels
    for i, s in enumerate(STATUSES):
        name = "goodbye" if s == "doomed" else s
        emit("lily_aux_reactor2_status_" + name, part("status_" + s), STATUS[:2])

    # heat arc: the unlit ring is baked into the base, so only the six zone
    # palettes need to be separate layers
    for z in ZONES:
        emit("lily_aux_reactor2_arc_" + z, part("arc_" + z), ARC[:2])

    # bars: dim + lit pairs
    emit("lily_aux_reactor2_waterbar_off", part("bar_3"), BAR_W[:2])
    emit("lily_aux_reactor2_waterbar_on", part("bar_4"), BAR_W[:2])
    emit("lily_aux_reactor2_powerbar_off", part("bar_1"), BAR_P[:2])
    emit("lily_aux_reactor2_powerbar_on", part("bar_2"), BAR_P[:2])

    # rod gauge + moving parts
    emit("lily_aux_reactor2_rod_gauge", part("rod_gauge"), GAUGE[:2])
    emit("lily_aux_reactor2_rod", build_rod(), ROD_CH[:2])
    emit("lily_aux_reactor2_rod_needle_cur", build_needle((0xff, 0xff, 0xff, 255)), NEEDLE_AT)
    emit("lily_aux_reactor2_rod_needle_tgt", build_needle((0x5c, 0xff, 0x45, 255)), NEEDLE_AT)

    # CRT screen
    emit("lily_aux_reactor2_crt_on", part("screen_light"), CRT[:2])
    emit("lily_aux_reactor2_crt_off", part("screen_dark"), CRT[:2])

    # buttons: 7 slots; slot 6 is the tall ability key.
    # Files use the engine's Button convention (_off/_on/_select2) because
    # Hyperspace.Button:OnInit loads those three by name; the palettes map
    # off=dim, on=lit, select2=hot.
    PAL_SUFFIX = {"dim": "off", "lit": "on", "hot": "select2"}
    slots = ["a", "x", "1", "2", "3", "4", "ability"]
    for i, slot in enumerate(slots):
        icons = ABILITY if slot == "ability" else [slot]
        for icon in icons:
            for pal in PALETTES:
                # the sheet only ships the locked key greyed out
                art = build_button(icon, pal if icon != "locked" else "dim")
                emit("lily_aux_reactor2_btn_%s_%s" % (icon, PAL_SUFFIX[pal]),
                     art, (BTN_X, BTN_Y[i]))

    # ---- manifest: the single source of truth for the Lua constants -------
    manifest = {
        "canvas": list(CANVAS),
        "pad": PAD,
        "panel": list(PANEL),
        "offset": {"x": PAD, "y": PAD},
        "arc": {"x": ARC[0], "y": ARC[1], "w": ARC[2], "h": ARC[3],
                "pivot": list(ARC_PIVOT), "r_out": ARC_R_OUT, "r_in": ARC_R_IN,
                "a0": ARC_A0, "a1": ARC_A1},
        "bars": {"water": list(BAR_W), "power": list(BAR_P)},
        "gauge": list(GAUGE),
        "rod_channel": list(ROD_CH),
        "crt": list(CRT),
        "crt_trace": list(CRT_TRACE),
        "buttons": [{"slot": s, "x": BTN_X, "y": BTN_Y[i], "h": BTN_H[i]}
                    for i, s in enumerate(slots)],
        "hitboxes": {
            "rod": [BAR_W[0] - 3, 56, 16, 71],
            "auto": [BTN_X, BTN_Y[0], 12, BTN_H[0]],
            "heatsink": [BTN_X, BTN_Y[1], 12, BTN_H[1]],
            "cable1": [BTN_X, BTN_Y[2], 12, BTN_H[2]],
            "cable2": [BTN_X, BTN_Y[3], 12, BTN_H[3]],
            "cable3": [BTN_X, BTN_Y[4], 12, BTN_H[4]],
            "cable4": [BTN_X, BTN_Y[5], 12, BTN_H[5]],
            "ability": [BTN_X, BTN_Y[6], 12, BTN_H[6]],
        },
    }
    with open(os.path.join(HERE, "ui_manifest.json"), "w") as f:
        json.dump(manifest, f, indent=2)

    print("canvas %dx%d, %d layers written to img/systemUI" % (CANVAS + (len(written),)))
    for n, at, size in written:
        print("  %-38s at %-10s %dx%d" % (n, at, size[0], size[1]))


if __name__ == "__main__":
    main()
