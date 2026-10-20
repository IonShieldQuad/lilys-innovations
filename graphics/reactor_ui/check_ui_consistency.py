#!/usr/bin/env python
"""Consistency check between the reworked reactor UI textures, the generator
manifest and the Lua layout table.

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


class LuaUI:
    """Minimal reader for the single `local U = { ... }` layout table."""

    def __init__(self, src):
        body = re.search(r"local U = \{(.*?)\n\}", src, re.S).group(1)
        self.fields = {}
        for m in re.finditer(r"([A-Z_]{2,}) = (\{[^}]*\}|-?\d+(?:\.\d+)?),", body):
            name, val = m.group(1), m.group(2)
            if val.startswith("{"):
                inner = val.strip("{} ")
                if "=" in inner:
                    self.fields[name] = {
                        k.strip(): float(v) for k, v in
                        (p.split("=") for p in inner.split(",") if "=" in p)}
                else:
                    self.fields[name] = [float(v) for v in inner.split(",") if v.strip()]
            else:
                self.fields[name] = float(val)

    def num(self, name):
        return self.fields[name]

    def seq(self, *names):
        return [int(self.fields[n]) for n in names]

    def rect(self, name):
        d = self.fields[name]
        return [int(d["x"]), int(d["y"]), int(d["w"]), int(d["h"])]


def main():
    raw = open(LUA, encoding="utf-8").read()
    src = re.sub(r"--[^\n]*", "", raw)          # drop comments for parsing
    man = json.load(open(MANIFEST))
    pad = man["pad"]
    U = LuaUI(src)

    def lua_list(name):
        body = re.search(r"local %s = \{([^}]*)\}" % re.escape(name), src).group(1)
        return re.findall(r'"([^"]+)"', body)

    def lua_set(name):
        body = re.search(r"local %s = \{([^}]*)\}" % re.escape(name), src).group(1)
        out = set()
        for m in re.finditer(r'\[?"(\w+)"\]? = true|(\w+) = true', body):
            out.add(m.group(1) or m.group(2))
        return out

    print("1. every texture the Lua asks for exists")
    literals = sorted(set(re.findall(r"systemUI/(lily_aux_reactor2_[\w]+\.png)", src)))
    expected = set(literals)
    for k in lua_list("STATUS_KEYS"):
        expected.add("lily_aux_reactor2_status_%s.png" % k)
    for k in lua_list("ARC_KEYS"):
        expected.add("lily_aux_reactor2_arc_%s.png" % k)
    suffix = {"dim": "off", "lit": "on", "hot": "select2"}
    toggles = lua_set("BTN_TOGGLES")
    for icon in lua_list("BTN_KEYS"):
        for var in (["n", "t"] if icon in toggles else ["n"]):
            for pal in lua_list("BTN_PAL"):
                expected.add("lily_aux_reactor2_btn_%s_%s_%s.png" % (icon, var, suffix[pal]))
    expected.add("lily_aux_reactor2_base.png")
    expected.add("lily_aux_reactor2_base_compact.png")
    missing = sorted(e for e in expected if not os.path.exists(os.path.join(UI_DIR, e)))
    check(not missing, "all %d referenced textures present %s" % (len(expected), missing or ""))

    print("2. no orphan textures left in img/systemUI")
    on_disk = set(f for f in os.listdir(UI_DIR) if f.startswith("lily_aux_reactor2_"))
    orphans = sorted(on_disk - expected)
    check(not orphans, "no orphans (%s)" % (orphans or "none"))

    print("3. Lua layout numbers match ui_manifest.json")
    check(int(U.num("PAD")) == pad, "PAD %d == %d" % (U.num("PAD"), pad))
    check((int(U.num("CANVAS_W")), int(U.num("CANVAS_H"))) == tuple(man["canvas"]),
          "canvas %dx%d == %s" % (U.num("CANVAS_W"), U.num("CANVAS_H"), man["canvas"]))
    check(int(U.num("COMPACT_SHIFT")) == man["compact_shift"],
          "compact shift %d == %d" % (U.num("COMPACT_SHIFT"), man["compact_shift"]))

    def rect_ok(lua_name, m, panel_local=True):
        got = U.seq(*lua_name.split())
        want = [m[i] + (pad if (panel_local and i < 2) else 0) for i in range(4)]
        check(got == want, "%s %s == %s" % (lua_name.split()[0], got, want))

    rect_ok("BAR_WATER_X BAR_WATER_Y BAR_WATER_W BAR_WATER_H", man["bars"]["water"])
    rect_ok("BAR_POWER_X BAR_POWER_Y BAR_POWER_W BAR_POWER_H", man["bars"]["power"])
    rect_ok("ROD_CH_X ROD_CH_Y ROD_CH_W ROD_CH_H", man["rod_channel"])
    rect_ok("CRT_X CRT_Y CRT_W CRT_H", man["crt_trace"])
    m = man["arc"]
    check(U.seq("ARC_X", "ARC_Y") == [m["x"] + pad, m["y"] + pad], "arc origin")
    check(U.seq("NEEDLE_X", "NEEDLE_Y") == man["needle_pivot"], "fission needle pivot")

    check(list(U.fields["BTN_Y"]) == [b["y"] + pad for b in man["buttons"]], "button slot rows")
    check(int(U.num("BTN_X")) == man["buttons"][0]["x"] - 1 + pad, "button hitbox x")
    check((int(U.num("BTN_W")), int(U.num("BTN_H")), int(U.num("BTN_H_TALL"))) == (12, 8, 11),
          "button sizes")

    gx, gy, gw, gh = man["gauge"]
    hb = U.rect("HITBOX_ROD")
    check(hb[0] <= gx + pad and hb[1] <= gy + pad
          and hb[0] + hb[2] >= gx + pad + gw and hb[1] + hb[3] >= gy + pad + gh,
          "rod drag hitbox covers the gauge %s" % (hb,))
    for key, lua_key in (("connect", "HS_HIT_CONNECT"), ("disconnect", "HS_HIT_DISCONNECT")):
        m = man["heatsink"][key]
        check(U.rect(lua_key) == [m[0] + pad, m[1] + pad, m[2], m[3]], "heatsink %s hitbox" % key)
    m = man["heatsink"]["capsule"]
    check(U.rect("HS_CAPSULE") == [m[0] + pad, m[1] + pad, m[2], m[3]], "heatsink capsule rect")

    print("4. every button slot is constructed")
    for key in ["btnAuto", "btnScram"]:
        check(('"%s"' % key) in src, "construct creates " + key)
    check('"cableBtn" .. i' in src, "construct creates the four cable keys")
    check('"abilityBtn_" .. icon' in src, "construct creates the ability keys")
    check('"systemUI/lily_aux_reactor2_btn_" .. icon .. "_n"' in src,
          "OnInit prefix points at the plain (n) variant")

    print("5. rod travel and needle geometry")
    check(U.num("ROD_RETRACT") == man["rod_channel"][3] - 3,
          "ROD_RETRACT %d == channel height - 3" % U.num("ROD_RETRACT"))
    check(U.num("NEEDLE_RANGE") == U.num("ROD_RETRACT"), "needle travel == rod travel")
    needle_top = man["needles"]["left"][1] + pad
    check(U.num("NEEDLE_BASE_Y") == needle_top, "needle base y == sprite top")
    check(needle_top + man["needles"]["size"][1] - 1 == man["rod_channel"][1] + pad
          + man["rod_channel"][3] - 1, "needle bottom sits on the channel floor")
    check(man["needles"]["right"][0] - man["needles"]["left"][0] == 13, "needles flank the channel")

    print("6. heat arc: five zones, clip table matches the generator")
    zones = len(re.findall(r"tMax =", re.search(r"local ARC_ZONES = \{(.*?)\n\}", src, re.S).group(1)))
    check(zones == 5, "ARC_ZONES has 5 entries (%d)" % zones)
    check(re.search(r"tMax = 1400, *f0 = [\d.]+, *f1 = 1.00", src) is not None,
          "gauge is full at the danger limit (1400)")
    gen = open(os.path.join(HERE, "arc_geometry.lua.txt"), encoding="utf-8").read()
    gen_nums = re.findall(r"-?\d+\.?\d*", gen.split("{", 1)[1])
    lua_nums = re.findall(r"-?\d+\.?\d*",
                          re.search(r"local ARC_SEGS = \{(.*?)\n\}", src, re.S).group(1))
    check(gen_nums == lua_nums, "ARC_SEGS identical (%d numbers)" % len(gen_nums))
    check(len(gen_nums) % 5 == 0, "ARC_SEGS is a flat list of 5-tuples")

    print("7. main-chunk local budget")
    n_locals = len(re.findall(r"^local ", src, re.M))
    check(n_locals < 195, "top-level locals %d (Lua caps at 200)" % n_locals)

    print()
    if fails:
        print("%d FAILURES" % len(fails))
        return 1
    print("all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
