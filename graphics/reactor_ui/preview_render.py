#!/usr/bin/env python
"""Emulate the in-game compositing order and dump preview states.

Mirrors what `lily_aux_reactor.lua` draws, including the stencil clippings
(arc sweep, bar fill, rod retract, CRT trace), so the previews are a fair
picture of the real result rather than a hand-made mock.

All emitted layers are full canvases with their art already baked at the final
offset, so "canvas coordinates" are the only coordinates used here.
"""
import json
import math
import os
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
IMG = os.path.join(ROOT, "img", "systemUI")
PREVIEW = os.path.join(HERE, "preview")
M = json.load(open(os.path.join(HERE, "ui_manifest.json")))

CANVAS = tuple(M["canvas"])
PAD = M["pad"]
ARC = M["arc"]
CRT_TRACE = M["crt_trace"]
ROD_H = M["rod_channel"][3]
ROD_RETRACT = ROD_H - 3

PRE = "lily_aux_reactor2_"
PAL_SUFFIX = {"dim": "off", "lit": "on", "hot": "select2"}


def layer(name):
    return Image.open(os.path.join(IMG, PRE + name + ".png")).convert("RGBA")


def crop_art(name):
    """Return (art, (x, y)): the trimmed sprite plus its canvas position."""
    img = layer(name)
    bb = img.getbbox()
    if not bb:
        return img, (0, 0)
    return img.crop(bb), (bb[0], bb[1])


def stencil(dst, art_or_name, keep):
    art = layer(art_or_name) if isinstance(art_or_name, str) else art_or_name
    a = art.split()[3]
    m = Image.new("L", art.size, 0)
    for y in range(art.size[1]):
        for x in range(art.size[0]):
            if a.getpixel((x, y)) and keep(x, y):
                m.putpixel((x, y), 255)
    art.putalpha(m)
    dst.alpha_composite(art)


def arc_keep(frac):
    px = PAD + ARC["x"] + ARC["pivot"][0]
    py = PAD + ARC["y"] + ARC["pivot"][1]
    a0, a1 = ARC["a0"], ARC["a1"]
    aend = a0 + (a1 - a0) * max(0.0, min(1.0, frac))

    def keep(x, y):
        ang = math.degrees(math.atan2(y + 0.5 - py, x + 0.5 - px)) % 360.0
        return a0 <= ang <= aend
    return keep


def bar_keep(frac, key):
    bx, by, bw, bh = M["bars"][key]
    top = PAD + by
    filled = bh * (1 - max(0.0, min(1.0, frac)))

    def keep(x, y):
        return (PAD + bx) <= x < (PAD + bx + bw) and (y - top) >= filled
    return keep


def dim_copy(img, k):
    out = img.copy()
    p = out.load()
    for y in range(out.height):
        for x in range(out.width):
            r, g, b, a = p[x, y]
            if a:
                p[x, y] = (int(r * k), int(g * k), int(b * k), a)
    return out


BTN = M["buttons"]
SLOTS = [(b["x"], b["y"]) for b in BTN]


def buttons(auto_on, hs_pal, cables, ability, ability_pal="lit"):
    d = {SLOTS[0]: ("a", "hot" if auto_on else "lit"),
         SLOTS[1]: ("x", hs_pal),
         SLOTS[6]: (ability, ability_pal)}
    for i in range(4):
        d[SLOTS[2 + i]] = (str(i + 1), cables[i])
    return d


def wave(n, amp, phase=0.0):
    return [amp * math.sin(phase + i * 0.75) for i in range(n)]


def render(state):
    c = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
    base = layer("base")
    if state["broken"]:
        base = dim_copy(base, 0.5)   # matches the tinted base primitive
    c.alpha_composite(base)

    zone = state["zone"]
    if state["heat_frac"] > 0.005:
        stencil(c, "arc_" + zone, arc_keep(state["heat_frac"]))

    c.alpha_composite(layer("waterbar_off"))
    if state["water"] > 0.01:
        stencil(c, "waterbar_on", bar_keep(state["water"], "water"))

    c.alpha_composite(layer("powerbar_off"))
    if state["power_pot"] > 0.01:
        ghost, gpos = crop_art("powerbar_on")
        ghost = dim_copy(ghost, 0.45)
        band = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
        band.alpha_composite(ghost, gpos)
        keep = bar_keep(state["power_pot"], "power")
        a = band.split()[3]
        m = Image.new("L", band.size, 0)
        for y in range(band.size[1]):
            for x in range(band.size[0]):
                if a.getpixel((x, y)) and keep(x, y):
                    m.putpixel((x, y), 255)
        band.putalpha(m)
        c.alpha_composite(band)
    if state["power"] > 0.01:
        stencil(c, "powerbar_on", bar_keep(state["power"], "power"))

    c.alpha_composite(layer("rod_gauge"))
    rod, (rx, ry) = crop_art("rod")
    retract = int(round(ROD_RETRACT * state["rod"]))
    c.alpha_composite(rod.crop((0, 0, rod.width, max(1, rod.height - retract))),
                      (rx, ry + retract))
    cur, curp = crop_art("rod_needle_cur")
    tgt, tgtp = crop_art("rod_needle_tgt")
    c.alpha_composite(tgt, (tgtp[0], tgtp[1] - int(round(ROD_RETRACT * state["rod_tgt"]))))
    c.alpha_composite(cur, (curp[0], curp[1] - retract))

    c.alpha_composite(layer("crt_off" if state["broken"] else "crt_on"))
    if not state["broken"]:
        tx, ty, tw, th = CRT_TRACE
        tx, ty = tx + PAD, ty + PAD
        d = ImageDraw.Draw(c)
        mid = ty + th // 2
        d.line([(tx, mid), (tx + tw - 1, mid)], fill=(0x2b, 0x3f, 0x49, 255))
        for i, v in enumerate(state["trace"]):
            amp = int(round(v * (th // 2)))
            d.line([(tx + i, mid), (tx + i, mid - amp)], fill=(0x5c, 0xff, 0x45, 255))

    c.alpha_composite(layer("status_" + state["status"]))
    for (x, y), (icon, pal) in state["buttons"].items():
        c.alpha_composite(layer("btn_%s_%s" % (icon, PAL_SUFFIX[pal])))
    return c


STATES = {
    "nominal": dict(zone="nominal", heat_frac=0.55, status="nominal", water=0.72,
                    power=0.55, power_pot=0.78, rod=0.45, rod_tgt=0.55,
                    broken=False, trace=wave(15, 0.45),
                    buttons=buttons(True, "hot", ["hot", "lit", "hot", "lit"], "rad")),
    "danger": dict(zone="danger", heat_frac=0.88, status="danger", water=0.28,
                   power=0.85, power_pot=0.95, rod=0.8, rod_tgt=0.62,
                   broken=False, trace=wave(15, 0.95, 0.4),
                   buttons=buttons(True, "hot", ["hot", "hot", "lit", "lit"],
                                   "surge", "hot")),
    "offline": dict(zone="stall", heat_frac=0.03, status="offline", water=0.15,
                    power=0.0, power_pot=0.0, rod=0.0, rod_tgt=0.0,
                    broken=True, trace=[0] * 15,
                    buttons={SLOTS[0]: ("a", "dim"), SLOTS[1]: ("x", "dim"),
                             SLOTS[2]: ("1", "dim"), SLOTS[3]: ("2", "dim"),
                             SLOTS[4]: ("3", "dim"), SLOTS[5]: ("4", "dim"),
                             SLOTS[6]: ("locked", "dim")}),
}


def main():
    os.makedirs(PREVIEW, exist_ok=True)
    renders = {}
    for name, st in STATES.items():
        img = render(st)
        renders[name] = img
        img.resize((img.width * 4, img.height * 4), Image.NEAREST).save(
            os.path.join(PREVIEW, "state_%s.png" % name))
    S, gap = 5, 16
    order = ["offline", "nominal", "danger"]
    w = sum(renders[n].width * S for n in order) + gap * (len(order) + 1)
    h = max(renders[n].height for n in order) * S + gap * 4
    sheet = Image.new("RGBA", (w, h), (22, 24, 31, 255))
    x = gap
    for n in order:
        big = renders[n].resize((renders[n].width * S, renders[n].height * S), Image.NEAREST)
        sheet.alpha_composite(big, (x, gap * 2))
        ImageDraw.Draw(sheet).text((x + 4, gap // 2), n.upper(), fill=(205, 215, 225))
        x += big.width + gap
    sheet.save(os.path.join(PREVIEW, "contact_sheet.png"))
    print("previews -> graphics/reactor_ui/preview/", sheet.size)


if __name__ == "__main__":
    main()
