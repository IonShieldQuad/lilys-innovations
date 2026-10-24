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


def main():
    raw = open(LUA, encoding="utf-8").read()
    src = re.sub(r"--[^\n]*", "", raw)          # drop comments for parsing
    man = json.load(open(MANIFEST))
    U = LuaUI(src)
    N = man["canvas"]

    def lua_list(name):
        body = re.search(r"local %s = \{([^}]*)\}" % re.escape(name), src).group(1)
        return re.findall(r'"([^"]+)"', body)

    def lua_set(name):
        body = re.search(r"local %s = \{([^}]*)\}" % re.escape(name), src).group(1)
        out = set()
        for m in re.finditer(r'\[?"(\w+)"\]? = true|(\w+) = true', body):
            out.add(m.group(1) or m.group(2))
        return out

    status_keys = lua_list("STATUS_KEYS")
    arc_keys = lua_list("ARC_KEYS")
    btn_keys = lua_list("BTN_KEYS")
    toggles = lua_set("BTN_TOGGLES")
    suffix = {"dim": "off", "lit": "on", "hot": "select2"}

    print("1. the state ladder matches the sheet")
    check(status_keys == ["offline", "stall", "nominal", "heating",
                          "warning", "danger", "goodbye"],
          "seven labels in severity order: %s" % ", ".join(status_keys))
    # the baked labels in img/systemUI are the source of truth now; the slicer
    # and its parts/ directory are gone, so there is nothing to check on disk

    print("2. every texture the Lua asks for exists, and nothing else")
    expected = {"lily_aux_reactor2_base.png", "lily_aux_reactor2_base_c.png"}
    for k in status_keys:                     # header label: full + compact copy
        expected.add("lily_aux_reactor2_status_%s.png" % k)
        expected.add("lily_aux_reactor2_status_%s_c.png" % k)
    single = (["arc_" + k for k in arc_keys]
              + ["waterbar_off", "waterbar_on", "powerbar_off", "powerbar_on",
                 "rod_gauge", "rod_track", "rod",
                 "needle_blue", "needle_red",
                 "crt_on", "crt_off", "crt_hazard", "fission_hazard", "hs_bright", "hs_cool",
                 "hs_btn_connect_off", "hs_btn_connect_on", "hs_btn_connect_select2",
                 "hs_btn_disconnect_off", "hs_btn_disconnect_on", "hs_btn_disconnect_select2",
                 "rod_aether"])
    for base in single:
        expected.add("lily_aux_reactor2_%s.png" % base)
    for icon in btn_keys:
        for var in (["n", "t"] if icon in toggles else ["n"]):
            for pal in ("dim", "lit", "hot"):
                expected.add("lily_aux_reactor2_btn_%s_%s_%s.png" % (icon, var, suffix[pal]))
    missing = sorted(e for e in expected if not os.path.exists(os.path.join(UI_DIR, e)))
    on_disk = set(f for f in os.listdir(UI_DIR) if f.startswith("lily_aux_reactor2_"))
    orphans = sorted(on_disk - expected)
    check(not missing, "all %d referenced textures present %s" % (len(expected), missing or ""))
    check(not orphans, "no orphans (%s)" % (orphans or "none"))

    print("3. the loader builds both sets and the render never shifts")
    check("PRIM = load_prim_set()" in src, "one prim set is loaded")
    check("baseCompactPrim" in src, "the compact frame has its own primitive")
    check("COMPACT_SHIFT" in src, "compact shift constant is still referenced")

    print("3b. buttons are plain engine Buttons")
    check("btn_face" not in src and "draw_button" not in src,
          "no manual palette / hover-frame drawing left")
    check("b:OnRender()" in src or "ab:OnRender()" in src,
          "buttons render themselves through OnRender")
    check("btnAuto_n" in src and "btnAuto_t" in src,
          "toggle slots build both variants")
    for icon in btn_keys:
        if icon in toggles:
            for var in ("n", "t"):
                f = "lily_aux_reactor2_btn_%s_%s_on.png" % (icon, var)
                check(os.path.exists(os.path.join(UI_DIR, f)),
                      "toggle %s has a '%s' face" % (icon, var))
    check("btnPrim" not in src, "no single-set button table left over")
    check("GL_Translate(0, -shift" not in src, "render no longer shifts the body")

    print("4. Lua layout numbers match ui_manifest.json")
    check(int(U.num("PAD")) == man["pad"], "PAD %d == %d" % (U.num("PAD"), man["pad"]))
    check((int(U.num("CANVAS_W")), int(U.num("CANVAS_H"))) == tuple(N),
          "canvas %dx%d == %s" % (U.num("CANVAS_W"), U.num("CANVAS_H"), N))
    check(int(U.num("COMPACT_SHIFT")) == man["compact_shift"],
          "compact shift %d == %d" % (U.num("COMPACT_SHIFT"), man["compact_shift"]))

    def eq(lua_names, want, label):
        got = U.seq(*lua_names.split())
        check(got == [int(v) for v in want], "%s %s == %s" % (label, got, want))

    eq("BAR_WATER_X BAR_WATER_Y BAR_WATER_W BAR_WATER_H", man["bars"]["water"], "water bar")
    eq("BAR_POWER_X BAR_POWER_Y BAR_POWER_W BAR_POWER_H", man["bars"]["power"], "power bar")
    eq("ROD_CH_X ROD_CH_Y ROD_CH_W ROD_CH_H", man["rod_channel"], "rod channel")
    eq("CRT_X CRT_Y CRT_W CRT_H", man["crt_trace"], "crt trace area")
    eq("ARC_X ARC_Y", [man["arc"]["x"], man["arc"]["y"]], "arc origin")
    check("fission_face" in man and man["fission_face"][2] > 0, "fission dial face rect")
    eq("NEEDLE_X NEEDLE_Y", man["needle_pivot"], "fission needle pivot")
    eq("BTN_X", [man["buttons"][0]["x"]], "button face x")
    check(list(U.fields["BTN_Y"]) == [float(b["y"]) for b in man["buttons"]], "button rows")
    check(U.seq("BTN_W", "BTN_H", "BTN_H_TALL") == [12, 8, 11], "button face 12x8 / 12x11")

    print("5. rod travel and marker geometry")
    check(U.num("ROD_RETRACT") == man["rod_channel"][3] - 3,
          "ROD_RETRACT %d == channel height - 3" % U.num("ROD_RETRACT"))
    check(U.num("NEEDLE_RANGE") == U.num("ROD_RETRACT"), "marker travel == rod travel")
    check(U.num("NEEDLE_BASE_Y") == man["needles"]["left"][1], "marker base y")
    check(man["needles"]["right"][0] - man["needles"]["left"][0] == 13,
          "markers flank the channel")

    print("6. heat arc: five zones, clip table matches the generator")
    zones = len(re.findall(r"tMax =", re.search(r"local ARC_ZONES = \{(.*?)\n\}", src, re.S).group(1)))
    check(zones == 5, "ARC_ZONES has 5 entries (%d)" % zones)
    gen = open(os.path.join(HERE, "arc_geometry.lua.txt"), encoding="utf-8").read()
    gen_nums = re.findall(r"-?\d+\.?\d*", gen.split("{", 1)[1])
    lua_nums = re.findall(r"-?\d+\.?\d*",
                          re.search(r"local ARC_SEGS = \{(.*?)\n\}", src, re.S).group(1))
    check(gen_nums == lua_nums, "ARC_SEGS identical (%d numbers)" % len(gen_nums))

    print("6b. every tooltip key the panel uses exists in the text append")
    tips = open(os.path.join(ROOT, "data", "text_tooltips.xml.append"), encoding="utf-8").read()
    keys = set(re.findall(r'"tooltip_lily_aux_reactor_[a-z0-9_]+"', src))
    keys = {k.strip('"') for k in keys}
    # tip_text() builds its keys from a literal prefix plus these suffixes
    for sfx in re.findall(r'"tooltip_lily_aux_reactor_" \.\. hsKey', src):
        pass
    keys |= {"tooltip_lily_aux_reactor_" + m for m in re.findall(r'T\("([a-z_]+)"\)', src)}
    # built dynamically: "tooltip_lily_aux_reactor_" .. hsKey / "tip_" .. key
    keys |= {"tooltip_lily_aux_reactor_tip_hs_on",
             "tooltip_lily_aux_reactor_tip_hs_off",
             "tooltip_lily_aux_reactor_tip_hs_aug"}
    missing_tips = sorted(k for k in keys if ('name="%s"' % k) not in tips)
    check(not missing_tips and len(keys) >= 12,
          "%d tooltip keys present %s" % (len(keys), missing_tips or ""))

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
