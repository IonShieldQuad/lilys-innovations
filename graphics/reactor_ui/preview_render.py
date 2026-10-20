#!/usr/bin/env python
"""Emulate the in-game compositing order and dump preview states.

Mirrors what `lily_aux_reactor.lua` draws -- including the stencil clippings
(arc sweep, bar fill, rod retract, CRT trace) and the compact-panel shift -- so
the previews are a fair picture of the real result rather than a hand-made mock.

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
SHIFT = M["compact_shift"]
ROD_H = M["rod_channel"][3]
ROD_RETRACT = ROD_H - 3

PRE = "lily_aux_reactor2_"
PAL_SUFFIX = {"dim": "off", "lit": "on", "hot": "select2"}


def layer(name):
    return Image.open(os.path.join(IMG, PRE + name + ".png")).convert("RGBA")


def crop_art(name):
    img = layer(name)
    bb = img.getbbox()
    if not bb:
        return img, (0, 0)
    return img.crop(bb), (bb[0], bb[1])


def stencil(dst, name, keep):
    art = layer(name)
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
SLOTS = [(b["x"] - 1, b["y"]) for b in BTN]     # sprite origin (1px left of face)


def buttons(auto_on, cables, ability, ability_on=True):
    d = {SLOTS[0]: ("auto", "t" if auto_on else "n", True),
         SLOTS[1]: ("scram", "n", True),
         SLOTS[6]: (ability, "n", ability_on)}
    for i in range(4):
        d[SLOTS[2 + i]] = (str(i + 1), "t" if cables[i] else "n", True)
    return d


def render(state):
    shift = 0 if state["heatsink"] else SHIFT
    c = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
    c.alpha_composite(layer("base" if state["heatsink"] else "base_compact"))

    body = Image.new("RGBA", CANVAS, (0, 0, 0, 0))

    zone = state["zone"]
    if state["heat_frac"] > 0.005:
        stencil(body, "arc_" + zone, arc_keep(state["heat_frac"]))

    body.alpha_composite(layer("waterbar_off"))
    if state["water"] > 0.01:
        stencil(body, "waterbar_on", bar_keep(state["water"], "water"))
    body.alpha_composite(layer("powerbar_off"))
    if state["power_pot"] > 0.01:
        ghost, gpos = crop_art("powerbar_on")
        ghost = dim_copy(ghost, 0.42)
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
        body.alpha_composite(band)
    if state["power"] > 0.01:
        stencil(body, "powerbar_on", bar_keep(state["power"], "power"))

    body.alpha_composite(layer("rod_gauge"))
    body.alpha_composite(layer("rod_track"))
    rod, (rx, ry) = crop_art("rod")
    retract = int(round(ROD_RETRACT * state["rod"]))
    body.alpha_composite(rod.crop((0, 0, rod.width, max(1, rod.height - retract))),
                         (rx, ry + retract))
    blue, bp = crop_art("needle_blue")
    red, rp = crop_art("needle_red")
    body.alpha_composite(blue, (bp[0], bp[1] - int(round(ROD_RETRACT * state["rod_tgt"]))))
    body.alpha_composite(red, (rp[0], rp[1] - retract))

    body.alpha_composite(layer("crt_off" if state["broken"] else "crt_on"))
    if not state["broken"]:
        tx, ty, tw, th = CRT_TRACE
        tx, ty = tx + PAD, ty + PAD
        mid = ty + th // 2
        d = ImageDraw.Draw(body)
        d.line([(tx, mid), (tx + tw - 1, mid)], fill=(0x2e, 0x42, 0x4c, 255))
        prev = None
        for i, v in enumerate(state["trace"]):
            y = mid - int(round((v - 0.5) * (th - 2)))
            if prev is None:
                top, h = y, 1
            else:
                top, h = min(prev, y), abs(prev - y) + 1
            d.line([(tx + i, top), (tx + i, top + h - 1)], fill=(0x5c, 0xff, 0x45, 255))
            prev = y

    # fission needle from the core-dial pivot, 2x9, angle 90..270 deg
    if not state["broken"]:
        px, py = M["needle_pivot"]
        ang = math.radians(state["fission_angle"])
        dx, dy = math.cos(ang), math.sin(ang)
        d = ImageDraw.Draw(body)
        for t in range(0, 10):
            X, Y = int(round(PAD + px + dx * t)), int(round(PAD + py + dy * t))
            for w in (-1, 0):
                d.point((X + w, Y), fill=(0, 0, 0, 255))

    for (x, y), (icon, var, enabled) in state["buttons"].items():
        pal = "lit" if enabled else "dim"
        body.alpha_composite(layer("btn_%s_%s_%s" % (icon, var, PAL_SUFFIX[pal])))

    if shift:
        body = body.crop((0, shift, body.width, body.height))
        padded = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
        padded.alpha_composite(body, (0, 0))
        body = padded
    c.alpha_composite(body)

    c.alpha_composite(layer("status_" + state["status"]))

    if state["heatsink"] and not state.get("hs_connected", True):
        cap = M["heatsink"]["capsule"]
        d = ImageDraw.Draw(c)
        d.rectangle([cap[0] + PAD, cap[1] + PAD,
                     cap[0] + PAD + cap[2] - 1, cap[1] + PAD + cap[3] - 1],
                    fill=(10, 15, 20, 210))
    return c


def wave(n, amp, phase=0.0):
    """stability trace samples in 0..1, 1 = fully stable"""
    return [1 - amp * (0.5 + 0.5 * math.sin(phase + i * 0.8)) for i in range(n)]


STATES = {
    "nominal": dict(zone="nominal", heat_frac=0.5, status="nominal", water=0.72,
                    power=0.55, power_pot=0.78, rod=0.45, rod_tgt=0.55,
                    broken=False, heatsink=True, fission_angle=200, trace=wave(15, 0.08),
                    buttons=buttons(True, [True, False, True, False], "rad")),
    "danger": dict(zone="danger", heat_frac=0.92, status="danger", water=0.28,
                   power=0.85, power_pot=0.95, rod=0.8, rod_tgt=0.62,
                   broken=False, heatsink=True, fission_angle=250, trace=wave(15, 0.75, 0.9),
                   buttons=buttons(True, [True, True, False, False], "surge")),
    "offline": dict(zone="stall", heat_frac=0.02, status="offline", water=0.1,
                    power=0.0, power_pot=0.0, rod=0.0, rod_tgt=0.0,
                    broken=True, heatsink=True, fission_angle=90, trace=[1] * 15,
                    buttons={SLOTS[0]: ("auto", "n", False), SLOTS[1]: ("scram", "n", False),
                             SLOTS[2]: ("1", "n", False), SLOTS[3]: ("2", "n", False),
                             SLOTS[4]: ("3", "n", False), SLOTS[5]: ("4", "n", False),
                             SLOTS[6]: ("locked", "n", False)}),
    "compact": dict(zone="nominal", heat_frac=0.55, status="nominal", water=0.64,
                    power=0.5, power_pot=0.72, rod=0.5, rod_tgt=0.5,
                    broken=False, heatsink=False, fission_angle=170, trace=wave(15, 0.12, 0.3),
                    buttons=buttons(True, [True, True, False, False], "water")),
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
    order = ["offline", "nominal", "danger", "compact"]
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
