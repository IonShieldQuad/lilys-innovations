#!/usr/bin/env python
"""Consistency check between the reworked reactor UI textures, the generator
manifest and the Lua layout constants.

Run: python graphics/reactor_ui/check_ui_consistency.py
Exits non-zero on any mismatch.
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
LUA = os.path.join(ROOT, "data", "scripts_lily", "lily_aux_reactor.lua")
UI_DIR = os.path.join(ROOT, "img", "systemUI")
MANIFEST = os.path.join(HERE, "ui_manifest.json")

fails = []


def check(cond, msg):
    if cond:
        print("  ok   " + msg)
    else:
        print("  FAIL " + msg)
        fails.append(msg)


def main():
    src = open(LUA, encoding="utf-8").read()
    src = re.sub(r"--[^\n]*", "", src)          # drop comments for parsing
    man = json.load(open(MANIFEST))
    pad = man["pad"]

    def const(name, default=None):
        m = re.search(r"^local %s\s*=\s*([^\n]+)$" % re.escape(name), src, re.M)
        return m.group(1).strip() if m else default

    def tup(name):
        return [int(float(v.strip())) for v in const(name).split(",")]

    def lua_list(name):
        body = re.search(r"local %s = \{([^}]*)\}" % re.escape(name), src).group(1)
        return re.findall(r'"([^"]+)"', body)

    print("1. every texture the Lua asks for exists")
    literals = sorted(set(re.findall(r"systemUI/(lily_aux_reactor2_[\w]+\.png)", src)))
    expected = set(literals)
    for k in lua_list("STATUS_KEYS"):
        expected.add("lily_aux_reactor2_status_%s.png" % k)
    for k in lua_list("ARC_KEYS"):
        expected.add("lily_aux_reactor2_arc_%s.png" % k)
    suffix = {"dim": "off", "lit": "on", "hot": "select2"}
    for icon in lua_list("BTN_ICONS"):
        for pal in lua_list("BTN_PAL"):
            expected.add("lily_aux_reactor2_btn_%s_%s.png" % (icon, suffix[pal]))
    missing = sorted(e for e in expected if not os.path.exists(os.path.join(UI_DIR, e)))
    check(not missing, "all %d referenced textures present %s" % (len(expected), missing or ""))

    print("2. no orphan textures left in img/systemUI")
    on_disk = set(f for f in os.listdir(UI_DIR) if f.startswith("lily_aux_reactor2_"))
    orphans = sorted(on_disk - expected)
    check(not orphans, "no orphans (%s)" % (orphans or "none"))

    print("3. Lua constants match ui_manifest.json")
    check(int(const("PAD")) == pad, "PAD %s == %d" % (const("PAD"), pad))
    cw, ch = tup("CANVAS_W, CANVAS_H")
    check((cw, ch) == tuple(man["canvas"]), "canvas %dx%d == %s" % (cw, ch, man["canvas"]))

    def rect_ok(lua_name, m, panel_local=True):
        got = tup(lua_name)
        want = [m[i] + (pad if (panel_local and i < 2) else 0) for i in range(4)]
        check(got == want, "%s %s == %s" % (lua_name.split(",")[0], got, want))

    rect_ok("BAR_WATER_X, BAR_WATER_Y, BAR_WATER_W, BAR_WATER_H", man["bars"]["water"])
    rect_ok("BAR_POWER_X, BAR_POWER_Y, BAR_POWER_W, BAR_POWER_H", man["bars"]["power"])
    rect_ok("ROD_CH_X, ROD_CH_Y, ROD_CH_W, ROD_CH_H", man["rod_channel"])
    rect_ok("CRT_X, CRT_Y, CRT_W, CRT_H", man["crt_trace"])
    m = man["arc"]
    check(tup("ARC_X, ARC_Y") == [m["x"] + pad, m["y"] + pad], "arc origin")

    btny = tuple(int(v) for v in const("BTN_Y").strip("{} ").split(","))
    check(list(btny) == [b["y"] + pad for b in man["buttons"]], "button slot rows")
    check(int(const("BTN_X")) == man["buttons"][0]["x"] + pad, "button column x")
    bw, bh, bht = tup("BTN_W, BTN_H, BTN_H_TALL")
    check((bw, bh, bht) == (12, 8, 11), "button sizes %dx%d/%d" % (bw, bh, bht))

    print("4. every button slot is constructed")
    for key in ["btnAuto", "btnHeatsink"]:
        check(('"%s"' % key) in src, "construct creates " + key)
    check('"cableBtn" .. i' in src, "construct creates the four cable keys")
    check('"abilityBtn_" .. icon' in src, "construct creates the ability keys")

    print("5. rod travel matches the channel")
    check(tup("ROD_RETRACT")[0] == man["rod_channel"][3] - 3,
          "ROD_RETRACT %s == channel height - 3" % const("ROD_RETRACT"))

    print("6. arc clip table matches the generator output")
    gen = open(os.path.join(HERE, "arc_geometry.lua.txt"), encoding="utf-8").read()
    gen_nums = re.findall(r"-?\d+\.?\d*", gen.split("{", 1)[1])
    lua_nums = re.findall(r"-?\d+\.?\d*", re.search(r"local ARC_SEGS = \{(.*?)\n\}", src, re.S).group(1))
    check(gen_nums == lua_nums,
          "ARC_SEGS identical (%d numbers)" % len(gen_nums))
    check(len(gen_nums) % 5 == 0, "ARC_SEGS is a flat list of 5-tuples")

    print()
    if fails:
        print("%d FAILURES" % len(fails))
        return 1
    print("all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
