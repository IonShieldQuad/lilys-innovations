#!/usr/bin/env python
"""Build the review sheet: states, status labels, arc variants, button palettes
and the baked layout numbers.  This is the artifact to look at before shipping.

Run: python graphics/reactor_ui/make_design_sheet.py
Out: graphics/reactor_ui/preview/design_sheet.png
"""
import json
import os

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
IMG = os.path.join(ROOT, "img", "systemUI")
PARTS = os.path.join(HERE, "parts")
OUT = os.path.join(HERE, "preview")
M = json.load(open(os.path.join(HERE, "ui_manifest.json")))
PRE = "lily_aux_reactor2_"

BG = (22, 24, 31, 255)
FG = (222, 228, 236, 255)
DIM = (140, 150, 162, 255)
ACCENT = (255, 210, 90, 255)


def load(path):
    return Image.open(path).convert("RGBA")


def on_bg(img, pad=2):
    out = Image.new("RGBA", (img.width + pad * 2, img.height + pad * 2), (32, 35, 44, 255))
    out.alpha_composite(img, (pad, pad))
    return out


def main():
    os.makedirs(OUT, exist_ok=True)
    W = 1790
    rows = []

    head = Image.new("RGBA", (W, 76), BG)
    d = ImageDraw.Draw(head)
    d.text((14, 10), "AUX. COMPACT REACTOR - UI REWORK (rev 3)", fill=ACCENT)
    d.text((14, 30), "canvas %dx%d | panel %dx%d inset by %d px (glow) | compact = same body, "
                     "frame + header drawn 10 px lower" % (
                         M["canvas"][0], M["canvas"][1], M["panel"][0], M["panel"][1], M["pad"]),
           fill=DIM)
    d.text((14, 48), "anchor (34,-111): panel art starts 39 px right of the system box and its "
                     "bottom sits at y=38, the same corner the ECM suite box uses", fill=DIM)
    rows.append(head)

    states = [("OFFLINE", "state_offline"), ("NOMINAL", "state_nominal"),
              ("COMPACT", "state_compact"), ("HEATING", "state_heating"),
              ("WARNING", "state_warning"), ("DANGER", "state_danger")]
    imgs = [(n, load(os.path.join(OUT, f + ".png"))) for n, f in states]
    h = max(i.height for _, i in imgs) + 30
    strip = Image.new("RGBA", (W, h), BG)
    d = ImageDraw.Draw(strip)
    d.text((14, 6), "1. LIVE STATES (composited exactly as the game draws them)", fill=FG)
    x = 14
    for name, img in imgs:
        strip.alpha_composite(img, (x, 24))
        d.text((x + 4, 24 + img.height + 2), name, fill=DIM)
        x += img.width + 22
    rows.append(strip)

    keys = ["offline", "stall", "nominal", "heating", "warning", "danger", "goodbye"]
    strip = Image.new("RGBA", (W, 68), BG)
    d = ImageDraw.Draw(strip)
    d.text((14, 6), "2. HEADER LABELS - one pre-rendered 49x12 sprite per state, in severity "
                    "order. Names confirmed against the old UI's own state assets and by ink-mass "
                    "ranking.", fill=FG)
    x = 14
    for k in keys:
        t = on_bg(load(os.path.join(PARTS, "status_" + k + ".png")))
        strip.alpha_composite(t.resize((t.width * 2, t.height * 2), Image.NEAREST), (x, 24))
        x += t.width * 2 + 12
    rows.append(strip)

    zk = [("stall", "STALL"), ("heating", "HEATING"), ("nominal", "NOMINAL"),
          ("warning", "WARNING"), ("danger", "DANGER"), ("meltdown", "MELTDOWN (unmarked)")]
    strip = Image.new("RGBA", (W, 74), BG)
    d = ImageDraw.Draw(strip)
    d.text((14, 6), "3. HEAT ARC - six palettes. Fill sweeps 202.7 -> 336.3 deg; five zones are "
                    "marked and heat >= 1400 pegs the gauge at full", fill=FG)
    x = 14
    for k, label in zk:
        t = on_bg(load(os.path.join(PARTS, "arc_" + k + ".png")))
        strip.alpha_composite(t.resize((t.width * 2, t.height * 2), Image.NEAREST), (x, 24))
        d.text((x + 2, 24 + t.height * 2 + 4), label, fill=DIM)
        x += t.width * 2 + 16
    rows.append(strip)

    icons = [("auto", "auto"), ("scram", "scram"), ("1", "cable 1"), ("2", "cable 2"),
             ("3", "cable 3"), ("4", "cable 4"),
             ("locked", "locked"), ("rad", "rad"), ("water", "water*"),
             ("vent", "vent"), ("surge", "surge"), ("nuke", "nuke*")]
    strip = Image.new('RGBA', (W, 156), BG)
    d = ImageDraw.Draw(strip)
    d.text((14, 6), "4. BUTTONS - 12x8 faces (12x11 ability keys) in a 14 px sprite: one spare "
                    "column either side carries the yellow toggle tabs. Palettes: grey disabled / "
                    "white enabled / blue hover. * water and nuke are drawn here.", fill=FG)
    y = 26
    for var, pal, label in (("n", "off", "disabled"), ("n", "on", "enabled"),
                            ("n", "select2", "hover"), ("t", "on", "toggled on")):
        x = 14
        for icon, name in icons:
            path = os.path.join(IMG, PRE + "btn_%s_%s_%s.png" % (icon, var, pal))
            if var == "t" and icon not in ("auto", "1", "2", "3", "4"):
                x += 60
                continue
            t = load(path)
            strip.alpha_composite(t, (x, y))
            if var == "n" and pal == "off":
                d.text((x, y + 14), name, fill=(120, 128, 140, 255))
            x += 60
        d.text((x + 6, y + 2), label, fill=DIM)
        y += 11 + 16
    rows.append(strip)

    strip = Image.new("RGBA", (W, 112), BG)
    d = ImageDraw.Draw(strip)
    d.text((14, 6), "5. BAKED LAYOUT (canvas px, anchor-relative)", fill=FG)
    b = M["buttons"]
    lines = [
        "heat arc      x=%d y=%d %dx%d, pivot %s" % (M["arc"]["x"], M["arc"]["y"],
                                                     M["arc"]["w"], M["arc"]["h"],
                                                     M["arc"]["pivot"]),
        "water bar     x=%d y=%d %dx%d" % tuple(M["bars"]["water"]),
        "power bar     x=%d y=%d %dx%d" % tuple(M["bars"]["power"]),
        "rod gauge     x=%d y=%d %dx%d, channel %s" % (M["gauge"][0], M["gauge"][1],
                                                       M["gauge"][2], M["gauge"][3],
                                                       M["rod_channel"]),
        "markers       left %s right %s, 8x3, travel 48 px" % (M["needles"]["left"],
                                                              M["needles"]["right"]),
        "crt screen    %s, trace %s" % (M["crt"], M["crt_trace"]),
        "buttons       face x=%d, rows %s" % (b[0]["x"], [e["y"] for e in b]),
        "heatsink row  keys %s / %s, capsule %s (full panel only)" % (
            M["heatsink"]["disconnect"], M["heatsink"]["connect"], M["heatsink"]["capsule"]),
    ]
    for i, line in enumerate(lines):
        d.text((14, 24 + i * 11), line, fill=DIM)
    rows.append(strip)

    sheet = Image.new("RGBA", (W, sum(r.height for r in rows)), BG)
    y = 0
    for r in rows:
        sheet.alpha_composite(r, (0, y))
        y += r.height
    sheet.save(os.path.join(OUT, "design_sheet.png"))
    print("design sheet -> graphics/reactor_ui/preview/design_sheet.png", sheet.size)


if __name__ == "__main__":
    main()
