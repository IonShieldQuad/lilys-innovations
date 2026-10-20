"""One-shot surgery: rewire lily_aux_reactor.lua to the rev-3 art set.

Run from the repo root:  python graphics/reactor_ui/apply_lua_rev3.py
"""
import re
import sys

P = "data/scripts_lily/lily_aux_reactor.lua"
s = open(P, encoding="utf-8").read().replace("\r\n", "\n")
orig = s


def sub1(old, new, what):
    global s
    if old not in s:
        print("MISSING: " + what)
        sys.exit(1)
    s = s.replace(old, new, 1)
    print("ok: " + what)


# ------------------------------------------------------------------ A: keys --
sub1('local STATUS_KEYS = { "offline", "stall", "heating", "nominal", "warning", "danger", "goodbye" }',
     'local STATUS_KEYS = { "offline", "stall", "nominal", "warning",\n                      "damaged", "critical", "destroyed" }',
     "STATUS_KEYS")

# ------------------------------------------------------- B: prim holders ----
old_holders = s[s.index("-- primitive holders and the key lists the loader/render walk"):
                s.index("-- Explosion animation tracking")]
new_holders = '''-- primitives are loaded twice, once per panel variant: "" is the full panel
-- (with the heatsink row), "_c" the compact one whose body sits 10 px higher.
-- Baking both means the render never translates and nothing can drift.
local PRIM = {}
local PRIM_STATUS = {}

local STATUS_KEYS_PLACEHOLDER = nil
'''
new_holders = new_holders.replace("local STATUS_KEYS_PLACEHOLDER = nil\n", '')
new_holders += '''local ARC_KEYS = { "stall", "heating", "nominal", "warning", "danger", "meltdown" }
local BTN_PAL = { "dim", "lit", "hot" }        -- disabled / enabled / hover
local BTN_SUFFIX = { dim = "off", lit = "on", hot = "select2" }

-- ability key: locked plus the five the player can unlock
local ABILITY_KEYS = { "locked", "rad", "water", "vent", "surge", "nuke" }
local ABILITY_SET = {}
for _, k in ipairs(ABILITY_KEYS) do ABILITY_SET[k] = true end

-- every button icon; the ones in BTN_TOGGLES also ship a "t" variant whose two
-- yellow side tabs mean "toggled on"
local BTN_KEYS = { "auto", "scram", "1", "2", "3", "4",
                   "locked", "rad", "water", "vent", "surge", "nuke" }
local BTN_TOGGLES = { auto = true, ["1"] = true, ["2"] = true, ["3"] = true, ["4"] = true }
local BTN_SLOTS = { "btnAuto", "btnScram", "cableBtn1", "cableBtn2", "cableBtn3", "cableBtn4" }

'''
sub1(old_holders, new_holders, "prim holders")

# --------------------------------------------------------------- C: loader --
old_load = s[s.index('    basePrim = uiPrim("systemUI/lily_aux_reactor2_base.png")'):
             s.index('    connectCrosshair = Hyperspace.Resources')]
new_load = '''    PRIM[""] = load_prim_set("")
    PRIM["_c"] = load_prim_set("_c")
    for _, n in ipairs(STATUS_KEYS) do
        -- the header sits above the shifted body, so labels are not duplicated
        PRIM_STATUS[n] = uiPrim("systemUI/lily_aux_reactor2_status_" .. n .. ".png")
    end

'''
sub1(old_load, new_load, "loader body")

# load_prim_set goes just above script.on_init
sub1("script.on_init(function(newGame)",
     '''local function load_prim_set(sfx)
    local t = { arc = {}, btn = {} }
    t.base = uiPrim("systemUI/lily_aux_reactor2_base" .. sfx .. ".png")
    for _, n in ipairs(ARC_KEYS) do
        t.arc[n] = uiPrim("systemUI/lily_aux_reactor2_arc_" .. n .. sfx .. ".png")
    end
    t.waterOff = uiPrim("systemUI/lily_aux_reactor2_waterbar_off" .. sfx .. ".png")
    t.waterOn = uiPrim("systemUI/lily_aux_reactor2_waterbar_on" .. sfx .. ".png")
    t.powerOff = uiPrim("systemUI/lily_aux_reactor2_powerbar_off" .. sfx .. ".png")
    t.powerOn = uiPrim("systemUI/lily_aux_reactor2_powerbar_on" .. sfx .. ".png")
    t.powerPotential = uiPrim("systemUI/lily_aux_reactor2_powerbar_on" .. sfx .. ".png",
        Graphics.GL_Color(0.42, 0.42, 0.42, 1))
    t.rodGauge = uiPrim("systemUI/lily_aux_reactor2_rod_gauge" .. sfx .. ".png")
    t.rodTrack = uiPrim("systemUI/lily_aux_reactor2_rod_track" .. sfx .. ".png")
    t.rodFill = uiPrim("systemUI/lily_aux_reactor2_rod" .. sfx .. ".png")
    t.needleBlue = uiPrim("systemUI/lily_aux_reactor2_needle_blue" .. sfx .. ".png")
    t.needleRed = uiPrim("systemUI/lily_aux_reactor2_needle_red" .. sfx .. ".png")
    t.crtOn = uiPrim("systemUI/lily_aux_reactor2_crt_on" .. sfx .. ".png")
    t.crtOff = uiPrim("systemUI/lily_aux_reactor2_crt_off" .. sfx .. ".png")
    t.crtHazard = uiPrim("systemUI/lily_aux_reactor2_crt_hazard" .. sfx .. ".png")
    for _, icon in ipairs(BTN_KEYS) do
        local variants = BTN_TOGGLES[icon] and { "n", "t" } or { "n" }
        for _, var in ipairs(variants) do
            for _, pal in ipairs(BTN_PAL) do
                t.btn[icon .. "_" .. var .. "_" .. pal] =
                    uiPrim("systemUI/lily_aux_reactor2_btn_" .. icon .. "_" .. var .. "_"
                           .. BTN_SUFFIX[pal] .. sfx .. ".png")
            end
        end
    end
    return t
end

script.on_init(function(newGame)''', "load_prim_set")

# ------------------------------------------------------------ D: btn_face ----
sub1('''local function btn_face(icon, variant, enabled, hovered)
    local pal = "dim"
    if enabled then pal = hovered and "hot" or "lit" end
    return btnPrim[icon .. "_" .. variant .. "_" .. pal]
end''',
'''local function btn_face(P, icon, variant, enabled, hovered)
    local pal = "dim"
    if enabled then pal = hovered and "hot" or "lit" end
    return P.btn[icon .. "_" .. variant .. "_" .. pal]
end

-- the compact panel's buttons are baked 10 px higher, so the hitboxes follow the
-- same shift; call before MouseMove and before drawing the hover frame
local function layout_buttons(tbl, shift)
    for i = 1, 6 do
        local b = tbl[BTN_SLOTS[i]]
        if b then
            b.hitbox.x = U.BTN_X
            b.hitbox.y = U.BTN_Y[i] - shift
        end
    end
    for _, icon in ipairs(ABILITY_KEYS) do
        local b = tbl["abilityBtn_" .. icon]
        if b then
            b.hitbox.x = U.BTN_X
            b.hitbox.y = U.BTN_Y[7] - shift
        end
    end
end''', "btn_face + layout_buttons")

# ------------------------------------------------------- E: the oscillograph --
old_osc = s[s.index("local function draw_oscillograph(shipManager, state, broken)"):
            s.index("-- palette for a key:")]
new_osc = '''local function osc_color(bad)
    -- green -> yellow -> red, every stop around 60% HSL lightness so the trace
    -- reads the same weight whatever the colour
    local r, g, b
    if bad < 0.5 then
        local k = bad * 2
        r, g, b = 0.36 + 0.64 * k, 1.0 - 0.18 * k, 0.27 - 0.02 * k
    else
        local k = (bad - 0.5) * 2
        r, g, b = 1.0, 0.82 - 0.53 * k, 0.25 - 0.02 * k
    end
    return Graphics.GL_Color(r, g, b, 1)
end

-- cheap coherent noise: same column + same tick bucket -> same value
local function osc_noise(i, seed)
    local v = math.sin(i * 12.9898 + seed * 78.233) * 43758.5453
    return (v - math.floor(v)) * 2 - 1
end

-- Symbolic stability scope: the trace is smooth and green while the core is
-- steady, gets rough and red as it destabilises, and scrolls so it reads live.
local function draw_oscillograph(shipManager, state, broken, hazard)
    local mid = U.CRT_Y + math.floor(U.CRT_H / 2)
    ---@diagnostic disable-next-line: param-type-mismatch
    Graphics.CSurface.GL_DrawRect(U.REACTOR_X + U.CRT_X, U.REACTOR_Y + mid,
        U.CRT_W, 1, Graphics.GL_Color(0.18, 0.26, 0.30, 1))
    if broken then return end

    local stab = clamp((state.stability or STABILITY_MAX) / STABILITY_MAX, 0, 1)
    local bad = 1 - stab
    if hazard and bad < 0.75 then bad = 0.75 end

    local col = osc_color(bad)
    local amp = (U.CRT_H - 2) * (0.12 + 0.36 * bad)
    local rough = bad * bad
    local speed = 1.1 + 3.4 * bad
    local bucket = math.floor(oscPhase * 9)
    local prevY
    for i = 1, U.CRT_W do
        local ph = oscPhase * speed + i * (0.55 + 0.95 * bad)
        local smooth = math.sin(ph) * 0.65 + math.sin(ph * 2.31) * 0.25
        local jag = osc_noise(i, bucket)
        local v = smooth * (1 - rough) + jag * rough * 1.55
        local y = mid - math.floor(v * amp + 0.5)
        local top, h = y, 1
        if prevY then
            top = math.min(prevY, y)
            h = math.abs(prevY - y) + 1
        end
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_DrawRect(U.REACTOR_X + U.CRT_X + i - 1, U.REACTOR_Y + top,
            1, h, col)
        prevY = y
    end
end

'''
sub1(old_osc, new_osc, "oscillograph")

# -------------------------------------------------------- F: render function --
start = s.index("local function render_reactor_box(systemBox)")
end = s.index("script.on_render_event(Defines.RenderEvents.SYSTEM_BOX,\n    function(systemBox, ignoreStatus) return Defines.Chain.CONTINUE end,\n    render_reactor_box)")
new_render = '''local function render_reactor_box(systemBox)
    mods.lilyinno.profiler.enter("react_render_sysbox")
    if not is_reactor_box(systemBox) then
        mods.lilyinno.profiler.exit("react_render_sysbox")
        return
    end
    local shipManager = Hyperspace.ships.player
    if not shipManager then
        mods.lilyinno.profiler.exit("react_render_sysbox")
        return
    end

    local state = _state(shipManager)
    local heat = state.heat or 0
    local water = state.water or 0
    local broken = state.broken or false
    local fission = state.fission or 0
    local controlRod = state.controlRod or 0
    local rodTarget = state.rodTarget or 0
    local autoMode = state.autoMode or false
    local stability = state.stability or STABILITY_MAX
    local zone = getHeatZone(heat)
    local hasHsAug = hasReactorAug(shipManager, AUG_HEATSINKS) > 0
    local hsConnected = state.heatsinkConnected ~= false
    local ability = state.ability or "locked"
    if not ABILITY_SET[ability] then ability = "locked" end

    -- no Extra Heatsinks: the panel loses its control row and every measurement
    -- below the header comes 10 px higher, baked as the "_c" art set
    local shift = hasHsAug and 0 or U.COMPACT_SHIFT
    local P = PRIM[hasHsAug and "" or "_c"]

    local reactorSys = systemBox.pSystem
    local canActivate = not broken and reactorSys and not reactorSys:CompletelyDestroyed()
    local tbl = systemBox.table

    layout_buttons(tbl, shift)
    if tbl.btnAuto then tbl.btnAuto.bActive = canActivate end
    if tbl.btnScram then tbl.btnScram.bActive = canActivate end
    for i = 1, 4 do
        local cb = tbl["cableBtn" .. i]
        if cb then cb.bActive = canActivate end
    end
    for _, icon in ipairs(ABILITY_KEYS) do
        local b = tbl["abilityBtn_" .. icon]
        if b then b.bActive = canActivate and (icon == ability) end
    end
    tbl.abilityIcon = ability

    -- 1. panel chrome, with the unlit heat ring already in it
    Graphics.CSurface.GL_RenderPrimitive(P.base)

    -- 2. status ladder: OFFLINE STALL NOMINAL WARNING DAMAGED CRITICAL DESTROYED
    local statusKey
    if broken or (reactorSys and reactorSys:CompletelyDestroyed()) then
        statusKey = "destroyed"
    elseif state.destabilized or stability < STABILITY_DANGER_THRESH or heat >= DANGER_LIMIT then
        statusKey = "critical"
    elseif heat >= WARNING_LIMIT or fission > 10 * FISSION_DANGER
        or stability < STABILITY_WARN_THRESH then
        statusKey = "damaged"
    elseif heat >= NOMINAL_LIMIT or fission > FISSION_DANGER then
        statusKey = "warning"
    elseif heat >= STALL_TEMP then
        statusKey = "nominal"
    elseif controlRod > 0 then
        statusKey = "stall"
    else
        statusKey = "offline"
    end
    local hazard = statusKey == "damaged" or statusKey == "critical" or statusKey == "destroyed"
    Graphics.CSurface.GL_RenderPrimitive(PRIM_STATUS[statusKey])

    -- 3. heat arc, swept to the current heat
    local arcZone = string.lower(zone.name)
    if arcZone == "off" or not P.arc[arcZone] then arcZone = "stall" end
    local arcFrac = broken and 0 or heatArcFraction(heat)
    if arcFrac > 0 then
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_SET, 1, 1)
        Graphics.CSurface.GL_ClearAll()
        stencil_arc(arcFrac)
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_USE, 1, 1)
        Graphics.CSurface.GL_RenderPrimitive(P.arc[arcZone])
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_IGNORE, 1, 1)
    end

    -- 4. water bar (bottom-up)
    Graphics.CSurface.GL_RenderPrimitive(P.waterOff)
    local waterRatio = clamp(water / MAX_WATER, 0, 1)
    if waterRatio > 0 then
        local fillH = U.BAR_WATER_H * waterRatio
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_SET, 1, 1)
        Graphics.CSurface.GL_ClearAll()
        Graphics.CSurface.GL_DrawRect(
            U.REACTOR_X + U.BAR_WATER_X,
            U.REACTOR_Y + U.BAR_WATER_Y - shift + U.BAR_WATER_H - fillH,
            U.BAR_WATER_W, fillH, Graphics.GL_Color(1, 1, 1, 1))
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_USE, 1, 1)
        Graphics.CSurface.GL_RenderPrimitive(P.waterOn)
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_IGNORE, 1, 1)
    end

    -- 5. power bar: dim ghost = potential, bright = routed power
    Graphics.CSurface.GL_RenderPrimitive(P.powerOff)
    local powerSegments = 24
    local potentialOutput = state.potentialOutput or 0
    local actualOutput = state.output or 0
    local powerTop = U.REACTOR_Y + U.BAR_POWER_Y - shift + U.BAR_POWER_H
    if potentialOutput > 0 then
        local potH = U.BAR_POWER_H * clamp(potentialOutput / powerSegments, 0, 1)
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_SET, 1, 1)
        Graphics.CSurface.GL_ClearAll()
        Graphics.CSurface.GL_DrawRect(
            U.REACTOR_X + U.BAR_POWER_X, powerTop - potH,
            U.BAR_POWER_W, potH, Graphics.GL_Color(1, 1, 1, 1))
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_USE, 1, 1)
        Graphics.CSurface.GL_RenderPrimitive(P.powerPotential)
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_IGNORE, 1, 1)
    end
    if actualOutput > 0 then
        local outH = U.BAR_POWER_H * clamp(actualOutput / powerSegments, 0, 1)
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_SET, 1, 1)
        Graphics.CSurface.GL_ClearAll()
        Graphics.CSurface.GL_DrawRect(
            U.REACTOR_X + U.BAR_POWER_X, powerTop - outH,
            U.BAR_POWER_W, outH, Graphics.GL_Color(1, 1, 1, 1))
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_USE, 1, 1)
        Graphics.CSurface.GL_RenderPrimitive(P.powerOn)
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_IGNORE, 1, 1)
    end

    -- 6. control-rod gauge: black channel, the rod pulled up out of it
    Graphics.CSurface.GL_RenderPrimitive(P.rodGauge)
    Graphics.CSurface.GL_RenderPrimitive(P.rodTrack)
    local rodRatio = clamp(controlRod / 100, 0, 1)
    local rodRetract = math.floor(U.ROD_RETRACT * rodRatio + 0.5)
    local chY = U.REACTOR_Y + U.ROD_CH_Y - shift
    ---@diagnostic disable-next-line: param-type-mismatch
    Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_SET, 1, 1)
    Graphics.CSurface.GL_ClearAll()
    Graphics.CSurface.GL_DrawRect(
        U.REACTOR_X + U.ROD_CH_X, chY,
        U.ROD_CH_W, U.ROD_CH_H, Graphics.GL_Color(1, 1, 1, 1))
    ---@diagnostic disable-next-line: param-type-mismatch
    Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_USE, 1, 1)
    Graphics.CSurface.GL_PushMatrix()
    Graphics.CSurface.GL_Translate(0, -rodRetract, 0)
    Graphics.CSurface.GL_RenderPrimitive(P.rodFill)
    Graphics.CSurface.GL_PopMatrix()
    ---@diagnostic disable-next-line: param-type-mismatch
    Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_IGNORE, 1, 1)

    -- 7. markers: blue = commanded target, red = actual rod position
    local dyTgt = math.floor(U.ROD_RETRACT * clamp(rodTarget / 100, 0, 1) + 0.5)
    Graphics.CSurface.GL_PushMatrix()
    Graphics.CSurface.GL_Translate(0, -dyTgt, 0)
    Graphics.CSurface.GL_RenderPrimitive(P.needleBlue)
    Graphics.CSurface.GL_PopMatrix()
    Graphics.CSurface.GL_PushMatrix()
    Graphics.CSurface.GL_Translate(0, -rodRetract, 0)
    Graphics.CSurface.GL_RenderPrimitive(P.needleRed)
    Graphics.CSurface.GL_PopMatrix()

    -- 8. CRT: dark when dead, orange alarm screen when the core is in trouble
    if broken then
        Graphics.CSurface.GL_RenderPrimitive(P.crtOff)
    elseif hazard then
        Graphics.CSurface.GL_RenderPrimitive(P.crtHazard)
    else
        Graphics.CSurface.GL_RenderPrimitive(P.crtOn)
    end
    draw_oscillograph(shipManager, state, broken, hazard)

    -- 9. fission needle, pivoting on the core dial
    if not broken then
        local fissionRatio = clamp(
            math.log(fission / MIN_FISSION, 10) / math.log(MAX_FISSION / MIN_FISSION, 10), 0, 1)
        Graphics.CSurface.GL_PushMatrix()
        Graphics.CSurface.GL_Translate(U.REACTOR_X + U.NEEDLE_X, U.REACTOR_Y + U.NEEDLE_Y, 0)
        Graphics.CSurface.GL_Rotate(90 + fissionRatio * 180, 0, 0, 1)
        Graphics.CSurface.GL_DrawRect(-1, 0, 2, 9, Graphics.GL_Color(0, 0, 0, 1))
        Graphics.CSurface.GL_PopMatrix()
    end

    -- 10. buttons: auto, scram, four cables, ability
    if tbl.btnAuto then
        tbl.btnAuto:OnRender()
        draw_button(tbl.btnAuto,
            btn_face(P, "auto", autoMode and "t" or "n", canActivate, tbl.btnAuto.bHover))
    end

    if tbl.btnScram then
        tbl.btnScram:OnRender()
        draw_button(tbl.btnScram,
            btn_face(P, "scram", "n", canActivate, tbl.btnScram.bHover))
    end

    local cables = getCables(shipManager)
    for i = 1, 4 do
        local cb = tbl["cableBtn" .. i]
        if cb then
            local k = tostring(i)
            cb:OnRender()
            draw_button(cb, btn_face(P, k, cables[i] and "t" or "n", canActivate, cb.bHover))
        end
    end

    local abBtn = tbl["abilityBtn_" .. ability]
    if abBtn then
        abBtn:OnRender()
        draw_button(abBtn, btn_face(P, ability, "n", canActivate, abBtn.bHover))
    end

    -- 11. heatsink row (full panel only): cut the loop, lit capsule when live
    if hasHsAug then
        if not hsConnected then
            ---@diagnostic disable-next-line: param-type-mismatch
            Graphics.CSurface.GL_DrawRect(
                U.REACTOR_X + U.HS_CAPSULE.x, U.REACTOR_Y + U.HS_CAPSULE.y,
                U.HS_CAPSULE.w, U.HS_CAPSULE.h, Graphics.GL_Color(0.04, 0.06, 0.08, 0.82))
        end
        local hsHover = state._hsHover
        if hsHover then
            local hb = (hsHover == "connect") and U.HS_HIT_CONNECT or U.HS_HIT_DISCONNECT
            local col = Graphics.GL_Color(1, 1, 0.45, 0.55)
            ---@diagnostic disable-next-line: param-type-mismatch
            Graphics.CSurface.GL_DrawRect(U.REACTOR_X + hb.x - 1, U.REACTOR_Y + hb.y - 1,
                hb.w + 2, 1, col)
            Graphics.CSurface.GL_DrawRect(U.REACTOR_X + hb.x - 1, U.REACTOR_Y + hb.y + hb.h,
                hb.w + 2, 1, col)
        end
    end

    mods.lilyinno.profiler.exit("react_render_sysbox")
end

'''
s = s[:start] + new_render + s[end:]
print("ok: render function")

# ------------------------------------------------------ G: oscPhase clock ----
sub1("-- Explosion animation tracking",
     """-- CRT trace phase, advanced once per tick so the scope animates
local oscPhase = 0

-- Explosion animation tracking""", "oscPhase decl")

sub1("""script.on_internal_event(Defines.InternalEvents.ON_TICK, function()
    local shipManager = Hyperspace.ships.player
    if shipManager and _state(shipManager).cableSelectMode then""",
     """script.on_internal_event(Defines.InternalEvents.ON_TICK, function()
    oscPhase = oscPhase + time_increment() * 6.0
    local shipManager = Hyperspace.ships.player
    if shipManager and _state(shipManager).cableSelectMode then""", "oscPhase tick")

# ------------------------------------------ H: mouse move uses hitboxes only --
sub1("""    local hasHsAug = hasReactorAug(shipManager, AUG_HEATSINKS) > 0
    local shift = hasHsAug and 0 or U.COMPACT_SHIFT
    local mby = my + shift

    local tbl = systemBox.table""",
     """    local hasHsAug = hasReactorAug(shipManager, AUG_HEATSINKS) > 0
    local tbl = systemBox.table
    layout_buttons(tbl, hasHsAug and 0 or U.COMPACT_SHIFT)
    local mby = my""", "mouse move layout")

open(P, "w", encoding="utf-8", newline="").write(s.replace("\n", "\r\n"))
print("\nwrote %s (%+d chars)" % (P, len(s) - len(orig)))
