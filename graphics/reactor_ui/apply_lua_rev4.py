"""Rework the reactor's buttons onto the engine's Button object and fix the
state ladder + SCRAM.  Run from the repo root:

    python graphics/reactor_ui/apply_lua_rev4.py
"""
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


# --- 1. layout constant for the sprite origin ------------------------------
sub1('''    BTN_X = 46,                             -- hitbox left, sprite starts 1px earlier''',
     '''    BTN_X = 46,                             -- 12px face inside a 14px sprite
    BTN_SPRITE_X = 45,                      -- sprite origin (1px tab column first)''',
     "BTN_SPRITE_X")

# --- 2. scram constants ----------------------------------------------------
sub1('''local HEAT_AUTO_SETPOINT = (NOMINAL_LIMIT + NOMINAL_TEMP) / 2''',
     '''local HEAT_AUTO_SETPOINT = (NOMINAL_LIMIT + NOMINAL_TEMP) / 2

-- SCRAM: rods drive in far faster than the PID ever would, but it is still a
-- travel.  Once the rod bottoms out the state is held for SCRAM_HOLD seconds so
-- the reactor cannot simply be restarted on the same frame.
local SCRAM_ROD_SPEED = 250      -- rod %/s, vs 80 for a manual pull
local SCRAM_HOLD      = 5.0      -- seconds at rod 0 before scram clears''',
     "scram constants")

# --- 3. button helpers replace the manual draw path ------------------------
old_helpers = s[s.index("local function draw_button(btn, prim)"):
                s.index("-- palette for a key:")]
new_helpers = '''-- A toggle ships as two Button objects in the same slot: "<key>_n" is the plain
-- face, "<key>_t" the one with the yellow side tabs.  Only the live one is
-- drawn, hovered or clickable, and the engine's Button picks off/on/select2 by
-- itself -- there is no palette handling here.
local function pick_btn(tbl, key, on)
    local plain, tabbed = tbl[key .. "_n"], tbl[key .. "_t"]
    local live = (on and tabbed) or plain
    local dead = (on and plain) or tabbed
    if dead then
        dead.bActive = false
        dead.bHover = false
    end
    return live
end

-- Button:MouseMove wants coordinates relative to the object's own position
local function move_btn(btn, slot, x, y)
    if btn then
        btn:MouseMove(x - U.REACTOR_X - U.BTN_SPRITE_X,
                      y - U.REACTOR_Y - U.BTN_Y[slot], false)
    end
end

'''
s = s[:s.index("local function draw_button(btn, prim)")] + new_helpers + \
    s[s.index("-- palette for a key:"):]
print("ok: button helpers")

# drop the old btn_face / layout_buttons pair
old_face = s[s.index("local function btn_face(P, icon, variant, enabled, hovered)"):
             s.index("local function render_reactor_box(systemBox)")]
s = s.replace(old_face, "", 1)
print("ok: removed btn_face / layout_buttons")

# --- 4. construction -------------------------------------------------------
old_make = s[s.index("local function make_button(systemBox, key, icon, slot)"):
             s.index("local function construct_reactor_box(systemBox)")]
new_make = '''local function make_button(systemBox, key, icon, variant, slot)
    local btn = Hyperspace.Button()
    btn:OnInit("systemUI/lily_aux_reactor2_btn_" .. icon .. "_" .. variant,
        Hyperspace.Point(U.REACTOR_X + U.BTN_SPRITE_X, U.REACTOR_Y + U.BTN_Y[slot]))
    local h = (slot == #U.BTN_Y) and U.BTN_H_TALL or U.BTN_H
    -- hitbox is local to the button: skip the 1px tab column on both sides
    btn.hitbox.x = 1
    btn.hitbox.y = 0
    btn.hitbox.w = U.BTN_W
    btn.hitbox.h = h
    btn.bActive = false
    systemBox.table[key] = btn
    return btn
end

'''
s = s.replace(old_make, new_make, 1)

old_construct = s[s.index("local function construct_reactor_box(systemBox)"):
                  s.index('systemBox.table.abilityIcon = "locked"')]
new_construct = '''local function construct_reactor_box(systemBox)
    if not is_reactor_box(systemBox) then return end
    systemBox.extend.xOffset = U.CANVAS_W + 8

    make_button(systemBox, "btnAuto_n", "auto", "n", 1)
    make_button(systemBox, "btnAuto_t", "auto", "t", 1)
    make_button(systemBox, "btnScram_n", "scram", "n", 2)
    for i = 1, 4 do
        make_button(systemBox, "cableBtn" .. i .. "_n", tostring(i), "n", 2 + i)
        make_button(systemBox, "cableBtn" .. i .. "_t", tostring(i), "t", 2 + i)
    end
    -- ability keys never toggle: one object per icon, all sharing the tall slot
    for _, icon in ipairs(ABILITY_KEYS) do
        make_button(systemBox, "abilityBtn_" .. icon .. "_n", icon, "n", #U.BTN_Y)
    end
    '''
s = s.replace(old_construct, new_construct, 1)
print("ok: construct")

# --- 5. mouse move ---------------------------------------------------------
old_mm = s[s.index("    local mx, my = x - U.REACTOR_X, y - U.REACTOR_Y"):
           s.index("    -- heatsink keys live in the panel art, so they are hit-tested by rect")]
new_mm = '''    local mx, my = x - U.REACTOR_X, y - U.REACTOR_Y
    local tbl = systemBox.table

    -- only the live half of each toggle takes hover; the twin is left inert
    move_btn(pick_btn(tbl, "btnAuto", state.autoMode), 1, x, y)
    move_btn(pick_btn(tbl, "btnScram", false), 2, x, y)
    local cables = getCables(shipManager)
    for i = 1, 4 do
        move_btn(pick_btn(tbl, "cableBtn" .. i, cables[i]), 2 + i, x, y)
    end
    local ability = state.ability or "locked"
    for _, icon in ipairs(ABILITY_KEYS) do
        local ab = tbl["abilityBtn_" .. icon .. "_n"]
        if ab then
            if icon == ability then
                move_btn(ab, #U.BTN_Y, x, y)
            else
                ab.bHover = false
                ab.bActive = false
            end
        end
    end

'''
s = s.replace(old_mm, new_mm, 1)
print("ok: mouse move")

# --- 6. click (scoped to reactor_click so the render block is untouched) ---
click_start = s.index("local function reactor_click(systemBox, shift)")
click_end = s.index("script.on_internal_event(Defines.InternalEvents.SYSTEM_BOX_MOUSE_CLICK, reactor_click)")
click = s[click_start:click_end]

NEW_AUTO = """    local b = pick_btn(tbl, "btnAuto", state.autoMode)
    if b and b.bHover and b.bActive then
        state.autoMode = not (state.autoMode or false)
        state.rodTarget = state.controlRod or 0
        return Defines.Chain.CONTINUE
    end

    -- SCRAM: auto off, rods drive in at SCRAM_ROD_SPEED, released 5 s after landing
    b = pick_btn(tbl, "btnScram", false)
    if b and b.bHover and b.bActive then
        state.autoMode = false
        state.rodTarget = 0
        state.scram = true
        state.scramHold = nil
        Hyperspace.Sounds:PlaySoundMix("lily_aux_reactor_connect", -1, false)
        return Defines.Chain.CONTINUE
    end

"""

NEW_CABLES = """    local cables = getCables(shipManager)
    for i = 1, 4 do
        local cb = pick_btn(tbl, "cableBtn" .. i, cables[i])
        if cb and cb.bHover and cb.bActive then
            state.cableSelectMode = i
            return Defines.Chain.CONTINUE
        end
    end

"""

i0 = click.index("    local btnAuto = tbl.btnAuto")
i1 = click.index("    if state._hsHover then")
click = click[:i0] + NEW_AUTO + click[i1:]

j0 = click.index('        local cb = tbl["cableBtn" .. i]')
j0 = click.rindex("    for i = 1, 4 do", 0, j0)
j1 = click.index('    local ability = state.ability or "locked"')
click = click[:j0] + NEW_CABLES + click[j1:]

click = click.replace('    local abBtn = tbl["abilityBtn_" .. ability]',
                      '    local abBtn = tbl["abilityBtn_" .. ability .. "_n"]', 1)
s = s[:click_start] + click + s[click_end:]
print("ok: click")
# --- 7. render: let the Button draw itself --------------------------------
old_draw = s[s.index("    -- 10. buttons: auto, scram, four cables, ability"):
             s.index("    -- 11. heatsink row")]
new_draw = '''    -- 10. buttons: the engine draws off/on/select2 from bActive/bHover, so each
    -- one is just told whether it is usable and then rendered
    local scram = state.scram or false
    local b

    b = pick_btn(tbl, "btnAuto", autoMode)
    if b then
        b.bActive = canActivate and not scram
        b:OnRender()
    end

    b = pick_btn(tbl, "btnScram", false)
    if b then
        b.bActive = canActivate and not scram
        b:OnRender()
    end

    local cables = getCables(shipManager)
    for i = 1, 4 do
        b = pick_btn(tbl, "cableBtn" .. i, cables[i])
        if b then
            b.bActive = canActivate and not scram
            b:OnRender()
        end
    end

    for _, icon in ipairs(ABILITY_KEYS) do
        local ab = tbl["abilityBtn_" .. icon .. "_n"]
        if ab then
            if icon == ability then
                ab.bActive = canActivate and not scram
                ab:OnRender()
            else
                ab.bActive = false
                ab.bHover = false
            end
        end
    end

'''
s = s.replace(old_draw, new_draw, 1)
print("ok: render buttons")

# the old per-frame bActive block referenced the removed helpers
stale = '''    layout_buttons(tbl, shift)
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
'''
if stale in s:
    s = s.replace(stale, "", 1)
    print("ok: removed stale bActive block")

# --- 8. state ladder -------------------------------------------------------
old_status = s[s.index('    local statusKey\n    if broken or (reactorSys'):
               s.index('    -- danger and beyond turn the scope into the orange alarm screen')]
new_status = '''    -- the label follows the heat zone; fission and stability can push it up a
    -- step.  idle = rod shut, so nothing is being produced at all.
    local statusKey
    if broken or (reactorSys and reactorSys:CompletelyDestroyed()) then
        statusKey = "goodbye"                       -- gone
    elseif zone.id >= 6 then
        statusKey = "goodbye"                       -- meltdown zone: unrecoverable
    elseif zone.id >= 5 or stability <= STABILITY_DANGER_THRESH
        or fission > 10 * FISSION_DANGER then
        statusKey = "danger"                        -- red zone / core about to go
    elseif zone.id >= 4 or fission > FISSION_DANGER
        or stability < STABILITY_WARN_THRESH then
        statusKey = "warning"                       -- orange zone / over the safe limit
    elseif zone.id >= 3 then
        statusKey = "nominal"                       -- green zone, nothing wrong
    elseif zone.id >= 2 then
        statusKey = "heating"                       -- yellow zone, starting to gain heat
    elseif zone.id >= 1 then
        statusKey = (controlRod <= 0) and "offline" or "stall"
    else
        statusKey = "offline"
    end
'''
s = s.replace(old_status, new_status, 1)
print("ok: status ladder")

# --- 9. scram in the rod drive --------------------------------------------
rod_start = s.index("ROD MOVEMENT (PID tracking rodTarget)")
rod_start = s.rindex("    -- =====", 0, rod_start)
void_marker = "    -- ===== VOID / HEAT BONUSES ====="
old_rod = s[rod_start:s.index(void_marker, rod_start)]
new_rod = '''    -- ===== ROD MOVEMENT: SCRAM drives, otherwise the PID tracks rodTarget =====
    if state.scram then
        -- drive the rod in hard, then hold at the bottom for SCRAM_HOLD seconds
        if (state.controlRod or 0) > 0 then
            state.rodTarget = 0
            state.rodIntegral = 0
            state.rodPrevError = 0
            state.controlRod = math.max(0, (state.controlRod or 0) - SCRAM_ROD_SPEED * dt)
            state.rodSpeed = -SCRAM_ROD_SPEED
        else
            state.rodSpeed = 0
            state.scramHold = (state.scramHold or 0) + dt
            if state.scramHold >= SCRAM_HOLD then
                state.scram = false
                state.scramHold = nil
            end
        end
    else
        local rodGains = autoMode and ROD_GAINS_AUTO or ROD_GAINS_MANUAL
        local rodError = rodTarget - (state.controlRod or 0)
        local rodIntegral = state.rodIntegral or 0
        local rodPrevError = state.rodPrevError or 0
        local rodDeriv = (rodError - rodPrevError) / math.max(dt, 0.001)
        local rodDelta = rodGains.kp * rodError + rodGains.ki * rodIntegral
            + rodGains.kd * rodDeriv
        rodDelta = clamp(rodDelta, -rodGains.maxUp, rodGains.maxDown)
        rodIntegral = clamp(rodIntegral + rodError * dt, -50, 50)
        state.rodIntegral = rodIntegral
        state.rodPrevError = rodError
        state.controlRod = clamp((state.controlRod or 0) + rodDelta * dt, 0, 100)
        state.rodSpeed = rodDelta
        if state.controlRod <= 0 or state.controlRod >= 100 then
            state.rodSpeed = 0
        end
    end

'''
s = s.replace(old_rod, new_rod, 1)
print("ok: scram drive")

s = s.replace("    if autoMode and not isBroken then",
              "    if autoMode and not isBroken and not state.scram then", 1)
print("ok: auto blocked during scram")

open(P, "w", encoding="utf-8", newline="").write(s.replace("\n", "\r\n"))
print("\nwrote %s (%+d chars)" % (P, len(s) - len(orig)))
