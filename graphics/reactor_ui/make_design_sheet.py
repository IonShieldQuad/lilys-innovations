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


def trim(img):
    bb = img.getbbox()
    return img.crop(bb) if bb else img


def main():
    os.makedirs(OUT, exist_ok=True)
    W = 1220
    rows = []

    head = Image.new("RGBA", (W, 74), BG)
    d = ImageDraw.Draw(head)
    d.text((14, 10), "AUX. COMPACT REACTOR - UI REWORK (rev 2)", fill=ACCENT)
    d.text((14, 30), "canvas %dx%d | panel %dx%d inset by %d px (glow) | compact variant "
                     "drops the heatsink row and shifts 10 px" % (
                         M["canvas"][0], M["canvas"][1], M["panel"][0], M["panel"][1], M["pad"]),
           fill=DIM)
    d.text((14, 48), "anchor (34,-111): panel art starts 39 px right of the system box, "
                     "bottom at y=38 (same as the ECM suite box)", fill=DIM)
    rows.append(head)

    # states
    states = [("OFFLINE", "state_offline"), ("NOMINAL", "state_nominal"),
              ("DANGER", "state_danger"), ("COMPACT (no aug)", "state_compact")]
    imgs = [(n, load(os.path.join(OUT, f + ".png"))) for n, f in states]
    h = max(i.height for _, i in imgs) + 30
    strip = Image.new("RGBA", (W, h), BG)
    d = ImageDraw.Draw(strip)
    d.text((14, 6), "1. LIVE STATES (composited exactly as the game draws them)", fill=FG)
    x = 14
    for name, img in imgs:
        strip.alpha_composite(img, (x, 24))
        d.text((x + 4, 24 + img.height + 2), name, fill=DIM)
        x += img.width + 26
    rows.append(strip)

    # status labels
    keys = ["offline", "stall", "heating", "nominal", "warning", "danger", "doomed"]
    strip = Image.new("RGBA", (W, 66), BG)
    d = ImageDraw.Draw(strip)
    d.text((14, 6), "2. HEADER LABELS - 7 pre-rendered 49x12 sprites (offline / stall / heating / "
                    "nominal / warning / danger / doomed=goodbye)", fill=FG)
    x = 14
    for k in keys:
        t = on_bg(load(os.path.join(PARTS, "status_" + k + ".png")))
        strip.alpha_composite(t.resize((t.width * 2, t.height * 2), Image.NEAREST), (x, 24))
        x += t.width * 2 + 12
    rows.append(strip)

    # arc variants
    zk = [("stall", "STALL"), ("heating", "HEATING"), ("nominal", "NOMINAL"),
          ("warning", "WARNING"), ("danger", "DANGER"), ("meltdown", "MELTDOWN (no gauge mark)")]
    strip = Image.new("RGBA", (W, 74), BG)
    d = ImageDraw.Draw(strip)
    d.text((14, 6), "3. HEAT ARC - 6 palettes. Fill sweeps 202.7 -> 336.3 deg; five zones are "
                    "marked, heat >= 1400 pegs the gauge at full", fill=FG)
    x = 14
    for k, label in zk:
        t = on_bg(load(os.path.join(PARTS, "arc_" + k + ".png")))
        strip.alpha_composite(t.resize((t.width * 2, t.height * 2), Image.NEAREST), (x, 24))
        d.text((x + 2, 24 + t.height * 2 + 4), label, fill=DIM)
        x += t.width * 2 + 16
    rows.append(strip)

    # buttons: palettes x toggled
    icons = [("auto", "auto"), ("scram", "scram"), ("1", "cable 1"), ("2", "cable 2"),
             ("3", "cable 3"), ("4", "cable 4"),
             ("locked", "ability:locked"), ("rad", "ability:rad"), ("water", "ability:water"),
             ("vent", "ability:vent"), ("surge", "ability:surge"), ("nuke", "ability:nuke*")]
    strip = Image.new("RGBA", (W, 150), BG)
    d = ImageDraw.Draw(strip)
    d.text((14, 6), "4. BUTTONS - 3 palettes (off=grey disabled / on=white enabled / "
                    "select2=blue hover); toggles also ship a 't' variant whose two yellow side "
                    "tabs mean ON. * nuke is drawn here, absent from the sheet", fill=FG)
    y = 26
    for var, pal, label in (("n", "off", "disabled"), ("n", "on", "enabled"),
                            ("n", "select2", "hover"), ("t", "on", "toggled on")):
        x = 14
        for icon, name in icons:
            path = os.path.join(IMG, PRE + "btn_%s_%s_%s.png" % (icon, var, pal))
            if not os.path.exists(path) or (var == "t" and icon not in
                                            ("auto", "1", "2", "3", "4")):
                x += 58
                continue
            t = trim(load(path))
            strip.alpha_composite(t, (x, y))
            if var == "n" and pal == "off":
                d.text((x, y + 14), name, fill=(120, 128, 140, 255))
            x += 58
        d.text((x + 8, y + 2), label, fill=DIM)
        y += 11 + 18
    rows.append(strip)

    # layout
    strip = Image.new("RGBA", (W, 108), BG)
    d = ImageDraw.Draw(strip)
    d.text((14, 6), "5. BAKED LAYOUT (canvas px, anchor-relative)", fill=FG)
    lines = [
        "heat arc      x=%d y=%d %dx%d, pivot %s, sweep %.1f..%.1f deg" % (
            M["arc"]["x"] + M["pad"], M["arc"]["y"] + M["pad"], M["arc"]["w"], M["arc"]["h"],
            M["arc"]["pivot"], M["arc"]["a0"], M["arc"]["a1"]),
        "water bar     x=%d y=%d %dx%d" % (M["bars"]["water"][0] + M["pad"],
                                           M["bars"]["water"][1] + M["pad"],
                                           M["bars"]["water"][2], M["bars"]["water"][3]),
        "power bar     x=%d y=%d %dx%d" % (M["bars"]["power"][0] + M["pad"],
                                           M["bars"]["power"][1] + M["pad"],
                                           M["bars"]["power"][2], M["bars"]["power"][3]),
        "rod gauge     x=%d y=%d %dx%d, channel %s" % (M["gauge"][0] + M["pad"],
                                                       M["gauge"][1] + M["pad"],
                                                       M["gauge"][2], M["gauge"][3],
                                                       M["rod_channel"]),
        "rod needles   left %s right %s, 8x3, travel 48 px" % (M["needles"]["left"],
                                                               M["needles"]["right"]),
        "crt screen    %s, trace area %s" % (M["crt"], M["crt_trace"]),
        "button slots  " + ", ".join("y=%d/%d" % (b["y"] + M["pad"], b["h"])
                                     for b in M["buttons"]),
        "heatsink row  keys %s %s, capsule %s" % (M["heatsink"]["disconnect"],
                                                  M["heatsink"]["connect"],
                                                  M["heatsink"]["capsule"]),
    ]
    for i, line in enumerate(lines):
        d.text((14 + (i % 2) * 590, 24 + (i // 2) * 16), line, fill=DIM)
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
