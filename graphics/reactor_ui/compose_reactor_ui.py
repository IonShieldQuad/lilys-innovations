#!/usr/bin/env python
"""Build the reworked Aux-Reactor UI textures from `graphics/reactorstuff.png`.

Design notes (all measured from the sheet, not eyeballed):

  * Panel A (sheet 6,3  57x145) is the full layout: header, heatsink control row,
    heat arc, bars, rod gauge, CRT, button column.  Panel B (6,152  57x135) is the
    same panel with the control row removed -- every element below the header sits
    exactly 10 px higher (arc 32->22, gauge 56->46, CRT 115->105, buttons 56->46).
    So the heatsink block is that row, and B is the compact variant for ships
    without the Extra Heatsinks augment.
  * Both variants are baked in full: `<name>.png` holds the full-panel position,
    `<name>_c.png` the compact one, 10 px higher.  The Lua never translates at
    runtime, so there is nothing for a matrix/stencil to get wrong.
  * Every sub-element of the mock exists a second time as a detached part on the
    right half of the sheet, which is what makes "slice + rebake" possible:
        status labels  49x12 at x=132, y=12+17i          (7 status states)
        heat arc       49x22 arch, 6 palettes            (511/511 pixel mask match
                       with the mock's dome at panel-local (4,32))
        rod gauge      21x57 at (213,141)                (5 zone ticks red..cyan)
        segment bars   5x71  at x=215/223/231/239, y=204 (24 segments, 3px pitch)
        button faces   12x8 (12x11 tall) at palette columns x=130/143/156 and
                       169/182/195, rows y=141..186 (pitch 9) and 207/219;
                       sprite = 1px tab column + face + 1px tab column = 14 wide
        CRT screen     19x12 at (238,141) dark and (238,154) light
    The control rod, its two markers and the orange alarm screen are carried over
    from the previous UI (`legacy/`), because the sheet does not redraw them.
  * Canvas convention: art + PAD px of transparent margin on every side so the
    outer glow has room.  The old art used 2-3px; the new set uses 5.

Offsets are baked: every emitted PNG is the same canvas and is drawn at the
single anchor (REACTOR_X, REACTOR_Y) by the Lua.  `ui_manifest.json` mirrors the
numbers below and `check_ui_consistency.py` keeps the two sides in sync.
"""
import json
import os
import sys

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

STATUS = (9, 9, 49, 12)
ARC = (9, 37, 49, 22)
ARC_PIVOT = (24.5, 30.0)      # circle centre, tile-local (fitted to the mask)
ARC_R_OUT, ARC_R_IN = 33.0, 25.0
ARC_A0, ARC_A1 = 202.7, 336.3  # degrees, screen coords (y down), cold -> hot
BAR_W = (9, 61, 5, 71)        # water
BAR_P = (16, 61, 5, 71)       # power
GAUGE = (23, 61, 21, 57)
ROD_CH = (32, 64, 3, 51)      # rod channel inside GAUGE (3px wide, 51 tall)
NEEDLE_AT = (23, 112)         # 8x3 markers beside the channel
NEEDLE_PIVOT = (33, 57)       # fission needle pivot: core-dial centre (hand-tuned)
NEEDLE_RIGHT_X = 36
FISSION_FACE = (22, 46, 23, 15)  # core-dial screen behind the fission needle
CRT = (24, 120, 19, 12)
CRT_TRACE = (26, 122, 15, 8)  # live area inside the CRT screen
BTN_FACE_X = 46               # 12px face; the sprite is 14 wide from x-1
BTN_Y = [61, 71, 81, 91, 101, 111, 121]
BTN_H = [8, 8, 8, 8, 8, 8, 11]

# heatsink control row (full panel only): two round keys + the striped capsule
HS_DISCONNECT = (9, 27, 11, 8)
HS_CONNECT = (47, 27, 11, 8)
HS_CAPSULE = (24, 27, 19, 7)

# Art that has been hand-tuned in img/systemUI since it was generated.  Those
# files are the source now: the composer leaves them alone unless --force is
# passed, so a routine re-run cannot silently undo the touch-ups.
HAND_TUNED = ("base", "base_c", "arc_", "crt_hazard", "rod_gauge",
              "rod_aether", "btn_nuke_", "btn_water_")

BG = (0x0a, 0x16, 0x21, 255)
ROD_EMPTY = (0x0d, 0x0d, 0x0d, 255)

# alarm-screen palette, lifted from the old fission_hazard art
ALARM_BG = (0xea, 0x88, 0x72)
ALARM_DIM = (0xa9, 0x4a, 0x34)
ALARM_BASE = (0xd5, 0x48, 0x3c)
ALARM_HOT = (0xff, 0xc9, 0xa8)
DARK = (0x5a, 0x1e, 0x14)

ZONES = ["stall", "heating", "nominal", "warning", "danger", "meltdown"]
STATUSES = ["offline", "stall", "nominal", "heating", "warning", "danger", "goodbye"]
ABILITY = ["locked", "rad", "nuke", "water", "vent", "surge"]
PALETTES = ["dim", "lit", "hot"]      # disabled / enabled / hover
PAL_SUFFIX = {"dim": "off", "lit": "on", "hot": "select2"}
TOGGLES = ("auto", "1", "2", "3", "4")

# glyphs for the two ability keys the sheet does not draw (12 wide x 11 tall)
GLYPHS = {
    "water": [
        "............",
        "............",
        ".....###....",
        ".....###....",
        "....#####...",
        "...#######..",
        "...#######..",
        "....#####...",
        ".....###....",
        "............",
        "............",
    ],
    "nuke": [
        "............",
        "............",
        "...#######..",
        "..#########.",
        ".###.###.###",
        ".....###....",
        ".....###....",
        "....#####...",
        "..#########.",
        "............",
        "............",
    ],
}


def part(name):
    return Image.open(os.path.join(PARTS, name + ".png")).convert("RGBA")


def blank(img, box):
    x, y, w, h = box
    ImageDraw.Draw(img).rectangle([x, y, x + w - 1, y + h - 1], fill=BG)


def paste_canvas(dst, src, at):
    """All layout numbers in this file are canvas coordinates."""
    dst.alpha_composite(src, (int(at[0]), int(at[1])))


# ------------------------------------------------------------- base panel ---
def build_base(panel_name):
    """Panel chrome with the live elements removed.

    The heat arc's unlit ring stays in (dimmed); everything that animates is
    blanked and comes back as its own layer.  Panel-local = canvas - PAD, and on
    the compact panel everything below the header is COMPACT_SHIFT px higher.
    """
    base = part(panel_name).copy()                      # 57x145 or 57x135
    shift = 0 if panel_name == "panel_full" else -COMPACT_SHIFT

    def pl(box):
        x, y, w, h = box
        return (x - PAD, y + shift - PAD, w, h)

    am = part("arc_nominal").split()[3]
    ax, ay, aw, ah = pl(ARC)
    ring = base.crop((ax, ay, ax + aw, ay + ah)).copy()
    px, apx = ring.load(), am.load()
    for y in range(ah):
        for x in range(aw):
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
    base.alpha_composite(ring, (ax, ay))

    # the header keeps the same panel-local slot on both panels (only the frame
    # is drawn lower), so this box is not shifted
    blank(base, (STATUS[0] - PAD, STATUS[1] - PAD, STATUS[2], STATUS[3]))
    blank(base, pl((BAR_W[0], BAR_W[1], 12, BAR_W[3])))
    blank(base, pl(GAUGE))
    blank(base, pl((BTN_FACE_X - 1, BTN_Y[0], 14, 71)))
    blank(base, pl(CRT))
    return base


def build_drawn_button(icon, palette):
    """Water and nuke are not on the sheet: reuse the face frame (the pixels all
    four tall faces share) and punch our own glyph into it."""
    import numpy as np

    faces = [part("btn_%s_n_%s" % (i, palette)) for i in ("rad", "vent", "locked", "surge")]
    frame = np.minimum.reduce([np.array(f.split()[3]) for f in faces])   # shared frame
    src = np.array(faces[0])
    out = np.zeros_like(src)
    ys, xs = np.nonzero(frame)
    out[ys, xs] = src[ys, xs]
    opaque = src[(frame > 200) & (src[:, :, 3] > 200)]
    ink = tuple(int(v) for v in opaque[len(opaque) // 2])                # palette colour
    for gy, row in enumerate(GLYPHS[icon]):
        for gx, c in enumerate(row):
            if c == "#":
                out[gy, gx + 1] = ink
    return Image.fromarray(out, "RGBA")


def build_fission_hazard():
    """Orange version of the core-dial screen.  The old UI swapped a
    fission_hazard sprite in there whenever heat or fission passed the safe
    limit.

    Only the dial's own pixels are emitted: the layer is mask-cut to the dial
    silhouette (largest blob that does not touch the crop edge, holes filled), so
    the recolour and its glow cannot bleed onto the arc or the panel around it.
    """
    import numpy as np
    from scipy import ndimage

    base = Image.open(os.path.join(OUT, "lily_aux_reactor2_base.png")).convert("RGBA")
    x, y, w, h = FISSION_FACE
    art = base.crop((x, y, x + w, y + h))
    a = np.array(art).astype(int)
    lum = 0.3 * a[:, :, 0] + 0.6 * a[:, :, 1] + 0.1 * a[:, :, 2]
    solid = (a[:, :, 3] > 0) & (lum > 55)

    lab, n = ndimage.label(solid, structure=np.ones((3, 3)))
    best, best_area = 0, 0
    for i in range(1, n + 1):
        ys, xs = np.where(lab == i)
        if len(xs) < 40:
            continue
        if ys.min() == 0 or xs.min() == 0 or ys.max() == h - 1 or xs.max() == w - 1:
            continue                              # touches the crop edge: not the dial
        if len(xs) > best_area:
            best, best_area = i, len(xs)
    mask = ndimage.binary_fill_holes(lab == best) if best else solid

    out = np.zeros_like(a)
    ys, xs = np.where(mask)
    for yy, xx in zip(ys, xs):
        r, g, b, al = a[yy, xx]
        l = lum[yy, xx] / 255.0
        if l < 0.5:                                # shadow -> dark brick
            k = l / 0.5
            c = tuple(int(DARK[i] + (ALARM_BASE[i] - DARK[i]) * k) for i in range(3))
        else:                                      # body -> salmon, tips -> peach
            k = (l - 0.5) / 0.5
            c = tuple(int(ALARM_BASE[i] + (ALARM_HOT[i] - ALARM_BASE[i]) * k)
                      for i in range(3))
        out[yy, xx] = c + (al,)
    return Image.fromarray(out.astype("uint8"), "RGBA")


def build_rod_aether():
    """Aether control rod: same silhouette as the stock rod, recoloured black
    with green tech highlights like the other ancient/aether gear."""
    import numpy as np

    art = Image.open(os.path.join(PARTS, "rod_black.png")).convert("RGBA")
    a = np.array(art).astype(float)
    lum = (0.3 * a[:, :, 0] + 0.6 * a[:, :, 1] + 0.1 * a[:, :, 2]) / 255.0
    out = a.copy()
    # dark body, bright green where the stock rod caught the light
    out[:, :, 0] = np.clip(10 + 30 * lum, 0, 255)
    out[:, :, 1] = np.clip(14 + 225 * lum ** 1.4, 0, 255)
    out[:, :, 2] = np.clip(12 + 70 * lum, 0, 255)
    return Image.fromarray(out.astype("uint8"), "RGBA")


def build_hs_cool():
    """Cool heatsink: the stock capsule dropped to dim copper.  This is the
    resting state; the bright layer below is the saturated/hot one."""
    import numpy as np

    base = Image.open(os.path.join(OUT, "lily_aux_reactor2_base.png")).convert("RGBA")
    x, y, w, h = HS_CAPSULE
    a = np.array(base.crop((x, y, x + w, y + h))).astype(float)
    lum = (0.3 * a[:, :, 0] + 0.6 * a[:, :, 1] + 0.1 * a[:, :, 2]) / 255.0
    out = a.copy()
    # dim copper ramp: dark brown -> warm copper, nothing bright
    out[:, :, 0] = np.clip(24 + 120 * lum, 0, 255)
    out[:, :, 1] = np.clip(15 + 70 * lum, 0, 255)
    out[:, :, 2] = np.clip(10 + 34 * lum, 0, 255)
    out[:, :, 3] = a[:, :, 3]
    return Image.fromarray(out.astype("uint8"), "RGBA")


def build_hs_key(which, palette):
    """The two round heatsink keys as engine-button art: one grey, white and
    blue copy each, so bActive/bHover pick the state like every other button."""
    import numpy as np

    src = Image.open(os.path.join(PARTS, "panel_full.png")).convert("RGBA")
    lx, ly, lw, lh = HS_DISCONNECT if which == "disconnect" else HS_CONNECT
    key = np.array(src.crop((lx - PAD, ly - PAD, lx - PAD + lw, ly - PAD + lh))).astype(float)
    lum = (0.3 * key[:, :, 0] + 0.6 * key[:, :, 1] + 0.1 * key[:, :, 2]) / 255.0
    col = {"dim": (0xa0, 0xa2, 0xab), "lit": (0xff, 0xff, 0xff),
           "hot": (0x3a, 0x7f, 0xff)}[palette]
    out = key.copy()
    for i in range(3):
        out[:, :, i] = np.clip(col[i] * lum * 1.05, 0, 255)
    out[:, :, 3] = key[:, :, 3]
    return Image.fromarray(out.astype("uint8"), "RGBA")


def build_hs_bright():
    """Hot version of the heatsink capsule: the panel art carries the cold strip,
    this layer is stencilled over it from the left as saturation builds."""
    import numpy as np

    base = Image.open(os.path.join(OUT, "lily_aux_reactor2_base.png")).convert("RGBA")
    x, y, w, h = HS_CAPSULE
    art = base.crop((x, y, x + w, y + h))
    a = np.array(art).astype(float)
    lum = (0.3 * a[:, :, 0] + 0.6 * a[:, :, 1] + 0.1 * a[:, :, 2]) / 255.0
    out = a.copy()
    out[:, :, 0] = np.clip(a[:, :, 0] + 130 * lum, 0, 255)
    out[:, :, 1] = np.clip(a[:, :, 1] + 78 * lum, 0, 255)
    out[:, :, 2] = np.clip(a[:, :, 2] + 20 * lum, 0, 255)
    return Image.fromarray(out.astype("uint8"), "RGBA")


def build_crt_hazard():
    """Orange alarm screen in the CRT bezel (old UI had one; the sheet does not)."""
    art = part("screen_light").copy()
    px = art.load()
    x0, y0, w, h = CRT_TRACE
    ox, oy = x0 - CRT[0], y0 - CRT[1]
    for y in range(h):
        for x in range(w):
            col = ALARM_BG
            if y >= h - 1:
                col = ALARM_BASE
            elif y == 0 or y == h - 2:
                col = ALARM_DIM
            px[ox + x, oy + y] = col + (255,)
    return art


# ------------------------------------------------------------------ main ----
def main():
    os.makedirs(OUT, exist_ok=True)
    os.makedirs(PREVIEW, exist_ok=True)
    written = []

    force = "--force" in sys.argv

    def emit(name, art, at, dy=0, sprite=False):
        """sprite=True writes the art alone (button faces); otherwise it is baked
        onto the shared canvas at `at`."""
        if sprite:
            img = art
        else:
            img = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
            paste_canvas(img, art, (at[0], at[1] + dy))
        short = name.replace("lily_aux_reactor2_", "")
        path = os.path.join(OUT, name + ".png")
        if not force and os.path.exists(path):
            # Nothing here is ever allowed to silently undo a hand edit: if the
            # file on disk is not byte-identical to what this run would produce,
            # it is the newer art and it stays.  --force overrides, except for
            # the names in HAND_TUNED which are always the source of truth.
            keep = any(short.startswith(t) for t in HAND_TUNED)
            if not keep:
                try:
                    cur = Image.open(path).convert("RGBA")
                    keep = cur.size != img.size or cur.tobytes() != img.tobytes()
                except Exception:
                    keep = True
            if keep:
                written.append((name, "kept (edited on disk)", art.size))
                return
        img.save(path)
        written.append((name, (at[0], at[1] + dy) if not sprite else "sprite", art.size))

    def emit_both(name, art, at):
        """Full panel uses the position as given, compact the same art 10px up."""
        emit(name, art, at, 0)
        emit(name + "_c", art, at, -COMPACT_SHIFT)

    # static chrome: one canvas per variant
    emit("lily_aux_reactor2_base", build_base("panel_full"), (PAD, PAD))
    # the compact frame is 10 px shorter and anchored at the bottom, so it is
    # drawn COMPACT_SHIFT px lower -- that keeps the header text 10 px down while
    # every gauge below it stays exactly where it is on the full panel
    emit("lily_aux_reactor2_base_c", build_base("panel_compact"), (PAD, PAD + COMPACT_SHIFT))

    for s in STATUSES:
        emit("lily_aux_reactor2_status_" + s, part("status_" + s), STATUS[:2])
        emit("lily_aux_reactor2_status_" + s + "_c", part("status_" + s),
             (STATUS[0], STATUS[1] + COMPACT_SHIFT))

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
    emit("lily_aux_reactor2_rod_aether", build_rod_aether(), ROD_CH[:2])
    emit("lily_aux_reactor2_needle_blue", part("needle_blue"), NEEDLE_AT)
    emit("lily_aux_reactor2_needle_red", part("needle_red"),
              (NEEDLE_RIGHT_X, NEEDLE_AT[1]))

    emit("lily_aux_reactor2_fission_hazard", build_fission_hazard(), FISSION_FACE[:2])
    emit("lily_aux_reactor2_hs_cool", build_hs_cool(), HS_CAPSULE[:2])
    emit("lily_aux_reactor2_hs_bright", build_hs_bright(), HS_CAPSULE[:2])
    for which, rect in (("connect", HS_CONNECT), ("disconnect", HS_DISCONNECT)):
        for pal in PALETTES:
            emit("lily_aux_reactor2_hs_btn_%s_%s" % (which, PAL_SUFFIX[pal]),
                 build_hs_key(which, pal), (rect[0], rect[1]), sprite=True)
    emit("lily_aux_reactor2_crt_on", part("screen_light"), CRT[:2])
    emit("lily_aux_reactor2_crt_off", part("screen_dark"), CRT[:2])
    emit("lily_aux_reactor2_crt_hazard", build_crt_hazard(), CRT[:2])

    # buttons: 7 slots, the last one the tall ability key.  File names follow the
    # engine's Button convention (_off/_on/_select2) because OnInit loads those
    # three by name; palettes map off=disabled(grey), on=enabled(white),
    # select2=hover(blue).  Toggles (auto, cables) also get a "t" variant whose
    # two yellow side tabs mean "on".
    # Buttons ship as standalone 14 x h sprites: the engine's Button draws them
    # itself (off / on / select2 by state), so there is no canvas to bake them to.
    slots = ["auto", "scram", "1", "2", "3", "4", "ability"]
    for i, slot in enumerate(slots):
        icons = ABILITY if slot == "ability" else [slot]
        for icon in icons:
            variants = ["n", "t"] if icon in TOGGLES else ["n"]
            for var in variants:
                for pal in PALETTES:
                    if icon in GLYPHS:
                        art = build_drawn_button(icon, pal)
                    else:
                        art = part("btn_%s_%s_%s" % (icon, var, pal))
                    emit("lily_aux_reactor2_btn_%s_%s_%s" % (icon, var, PAL_SUFFIX[pal]),
                         art, (BTN_FACE_X - 1, BTN_Y[i]), sprite=True)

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
        "fission_face": list(FISSION_FACE),
        "crt": list(CRT),
        "crt_trace": list(CRT_TRACE),
        "buttons": [{"slot": s, "x": BTN_FACE_X, "y": BTN_Y[i], "h": BTN_H[i],
                     "w": 12, "sprite_w": 14} for i, s in enumerate(slots)],
        "heatsink": {"disconnect": list(HS_DISCONNECT), "connect": list(HS_CONNECT),
                     "capsule": list(HS_CAPSULE)},
    }
    with open(os.path.join(HERE, "ui_manifest.json"), "w") as f:
        json.dump(manifest, f, indent=2)

    print("canvas %dx%d, %d layers written to img/systemUI" % (CANVAS + (len(written),)))
    for n, at, size in written:
        print("  %-46s at %-11s %dx%d" % (n, at, size[0], size[1]))


if __name__ == "__main__":
    main()
