#!/usr/bin/env python
"""Emulate the in-game compositing order and dump preview states.

Mirrors what `lily_aux_reactor.lua` draws -- including the stencil clippings
(arc sweep, bar fill, rod retract, CRT trace) and the two baked panel variants --
so the previews are a fair picture of the real result rather than a hand-made
mock.  All emitted layers are full canvases with their art already baked at the
final offset, so canvas coordinates are the only coordinates used here.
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


def stencil(dst, name, keep, base=None):
    art = (layer(name) if base is None else base.copy())
    a = art.split()[3]
    m = Image.new("L", art.size, 0)
    for y in range(art.size[1]):
        for x in range(art.size[0]):
            if a.getpixel((x, y)) and keep(x, y):
                m.putpixel((x, y), 255)
    art.putalpha(m)
    dst.alpha_composite(art)


def arc_keep(frac):
    px = ARC["x"] + ARC["pivot"][0]
    py = ARC["y"] + ARC["pivot"][1]
    a0, a1 = ARC["a0"], ARC["a1"]
    aend = a0 + (a1 - a0) * max(0.0, min(1.0, frac))

    def keep(x, y):
        ang = math.degrees(math.atan2(y + 0.5 - py, x + 0.5 - px)) % 360.0
        return a0 <= ang <= aend
    return keep


def bar_keep(frac, key):
    bx, by, bw, bh = M["bars"][key]
    filled = bh * (1 - max(0.0, min(1.0, frac)))

    def keep(x, y):
        return bx <= x < bx + bw and (y - by) >= filled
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
SLOTS = [(b["x"] - 1, b["y"]) for b in BTN]     # sprite origin (1px tab column)


def buttons(auto_on, cables, ability, ability_on=True):
    d = {SLOTS[0]: ("auto", "t" if auto_on else "n", True),
         SLOTS[1]: ("scram", "n", True),
         SLOTS[6]: (ability, "n", ability_on)}
    for i in range(4):
        d[SLOTS[2 + i]] = (str(i + 1), "t" if cables[i] else "n", True)
    return d


def osc_color(bad):
    if bad < 0.5:
        k = bad * 2
        return (int((0.36 + 0.64 * k) * 255), int((1.0 - 0.18 * k) * 255),
                int((0.27 - 0.02 * k) * 255), 255)
    k = (bad - 0.5) * 2
    return (255, int((0.82 - 0.53 * k) * 255), int((0.25 - 0.02 * k) * 255), 255)


def noise(i, seed):
    v = math.sin(i * 12.9898 + seed * 78.233) * 43758.5453
    return (v - math.floor(v)) * 2 - 1


def render(state):
    # compact mode only moves the frame and the header label down; the gauges,
    # bars, rod and buttons keep their full-panel positions
    sfx = ""
    shift = 0
    c = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
    c.alpha_composite(layer("base" if state["heatsink"] else "base_c"))

    body = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
    dy = -shift

    zone = state["zone"]
    if state["heat_frac"] > 0.005:
        art = layer("arc_" + zone)
        moved = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
        moved.alpha_composite(art, (0, dy))
        stencil(body, "", arc_keep(state["heat_frac"]), base=moved)

    def put(name, at=None):
        art = layer(name)
        body.alpha_composite(art, (0, dy) if at is None else (at[0], at[1] + dy))

    put("waterbar_off")
    if state["water"] > 0.01:
        art = layer("waterbar_on")
        moved = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
        moved.alpha_composite(art, (0, dy))
        stencil(body, "", bar_keep(state["water"], "water"), base=moved)
    put("powerbar_off")
    if state["power_pot"] > 0.01:
        ghost, gpos = crop_art("powerbar_on")
        ghost = dim_copy(ghost, 0.42)
        band = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
        band.alpha_composite(ghost, (gpos[0], gpos[1] + dy))
        stencil(body, "", bar_keep(state["power_pot"], "power"), base=band)
    if state["power"] > 0.01:
        art = layer("powerbar_on")
        moved = Image.new("RGBA", CANVAS, (0, 0, 0, 0))
        moved.alpha_composite(art, (0, dy))
        stencil(body, "", bar_keep(state["power"], "power"), base=moved)

    put("rod_gauge")
    put("rod_track")
    rod, (rx, ry) = crop_art("rod")
    retract = int(round(ROD_RETRACT * state["rod"]))
    body.alpha_composite(rod.crop((0, 0, rod.width, max(1, rod.height - retract))),
                         (rx, ry + dy + retract))
    blue, bp = crop_art("needle_blue")
    red, rp = crop_art("needle_red")
    body.alpha_composite(blue, (bp[0], bp[1] + dy - int(round(ROD_RETRACT * state["rod_tgt"]))))
    body.alpha_composite(red, (rp[0], rp[1] + dy - retract))

    if state["broken"]:
        put("crt_off")
    elif state.get("hazard"):
        put("crt_hazard")
    else:
        put("crt_on")

    if not state["broken"]:
        tx, ty, tw, th = CRT_TRACE
        mid = ty + dy + th // 2
        d = ImageDraw.Draw(body)
        d.line([(tx, mid), (tx + tw - 1, mid)], fill=(0x2e, 0x42, 0x4c, 255))
        bad = state["bad"]
        col = osc_color(bad)
        amp = (th - 2) * (0.12 + 0.36 * bad)
        rough = bad * bad
        phase = state.get("phase", 0.0)
        prev = None
        for i in range(1, tw + 1):
            ph = phase + i * (0.55 + 0.95 * bad)
            smooth = math.sin(ph) * 0.65 + math.sin(ph * 2.31) * 0.25
            jag = noise(i, 3)
            v = smooth * (1 - rough) + jag * rough * 1.55
            y = max(CRT_TRACE[1] + dy + 1, min(CRT_TRACE[1] + dy + CRT_TRACE[3] - 2,
                                              mid - int(round(v * amp))))
            top, h = (y, 1) if prev is None else (min(prev, y), abs(prev - y) + 1)
            d.line([(tx + i - 1, top), (tx + i - 1, top + h - 1)], fill=col)
            prev = y

    if state.get("fission_danger"):
        body.alpha_composite(layer("fission_hazard"), (0, dy))

    if True:
        px, py = M["needle_pivot"]
        ang = math.radians(state["fission_angle"])
        dx, dyy = math.cos(ang), math.sin(ang)
        d = ImageDraw.Draw(body)
        for t in range(0, 10):
            X, Y = int(round(px + dx * t)), int(round(py + dy + dyy * t))
            for w in (-1, 0):
                d.point((X + w, Y), fill=(0, 0, 0, 255))

    # buttons are standalone 14 x h sprites, drawn by the engine at their slot
    for (x, y), (icon, var, enabled) in state["buttons"].items():
        pal = "lit" if enabled else "dim"
        body.alpha_composite(layer("btn_%s_%s_%s" % (icon, var, PAL_SUFFIX[pal])), (x, y + dy))

    c.alpha_composite(body)
    c.alpha_composite(layer("status_" + state["status"]
                             + ("" if state["heatsink"] else "_c")))

    if state["heatsink"] and not state.get("hs_connected", True):
        cap = M["heatsink"]["capsule"]
        ImageDraw.Draw(c).rectangle([cap[0], cap[1], cap[0] + cap[2] - 1,
                                     cap[1] + cap[3] - 1], fill=(10, 15, 20, 210))
    return c


STATES = {
    "nominal": dict(zone="nominal", heat_frac=0.5, status="nominal", water=0.72,
                    power=0.55, power_pot=0.78, rod=0.45, rod_tgt=0.55, bad=0.08,
                    broken=False, heatsink=True, fission_angle=200,
                    buttons=buttons(True, [True, False, True, False], "rad")),
    "heating": dict(zone="warning", heat_frac=0.74, status="heating", water=0.55,
                    power=0.7, power_pot=0.85, rod=0.62, rod_tgt=0.7, bad=0.42,
                    broken=False, heatsink=True, fission_angle=225,
                    buttons=buttons(True, [True, True, False, False], "vent")),
    "warning": dict(zone="danger", heat_frac=0.9, status="warning", water=0.34,
                    power=0.8, power_pot=0.95, rod=0.78, rod_tgt=0.62, bad=0.62,
                    hazard=True, fission_danger=True, broken=False, heatsink=True,
                    fission_angle=245,
                    buttons=buttons(True, [True, True, True, False], "vent")),
    "danger": dict(zone="meltdown", heat_frac=1.0, status="danger", water=0.18,
                     power=0.9, power_pot=1.0, rod=0.9, rod_tgt=0.5, bad=0.86,
                     hazard=True, fission_danger=True, broken=False, heatsink=True,
                     fission_angle=262,
                     buttons=buttons(False, [True, False, False, False], "nuke")),
    "offline": dict(zone="stall", heat_frac=0.12, status="offline", water=0.1,
                    power=0.0, power_pot=0.0, rod=0.0, rod_tgt=0.0, bad=0.0,
                    broken=True, heatsink=True, fission_angle=90,
                    buttons={SLOTS[0]: ("auto", "n", False), SLOTS[1]: ("scram", "n", False),
                             SLOTS[2]: ("1", "n", False), SLOTS[3]: ("2", "n", False),
                             SLOTS[4]: ("3", "n", False), SLOTS[5]: ("4", "n", False),
                             SLOTS[6]: ("locked", "n", False)}),
    "compact": dict(zone="nominal", heat_frac=0.55, status="nominal", water=0.64,
                    power=0.5, power_pot=0.72, rod=0.5, rod_tgt=0.5, bad=0.12,
                    broken=False, heatsink=False, fission_angle=170, phase=0.8,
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
    S, gap = 5, 14
    order = ["offline", "nominal", "compact", "heating", "warning", "danger"]
    w = sum(renders[n].width * S for n in order) + gap * (len(order) + 1)
    h = renders[order[0]].height * S + gap * 4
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
