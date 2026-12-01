local userdata_table = mods.multiverse.userdata_table
local time_increment = mods.multiverse.time_increment
local vter = mods.multiverse.vter

mods.lilyinno.auxreactor = {}
local SYS_REACTOR = Hyperspace.ShipSystem.NameToSystemId("lily_aux_reactor")


-- written by kokoro
local function convertMousePositionToEnemyShipPosition(mousePosition)
    local cApp = Hyperspace.Global.GetInstance():GetCApp()
    local combatControl = cApp.gui.combatControl
    local position = combatControl.position
    local targetPosition = combatControl.targetPosition
    local enemyShipOriginX = position.x + targetPosition.x
    local enemyShipOriginY = position.y + targetPosition.y
    return Hyperspace.Point(mousePosition.x - enemyShipOriginX, mousePosition.y - enemyShipOriginY)
end

local function convertMousePositionToPlayerShipPosition(mousePosition)
    local cApp = Hyperspace.Global.GetInstance():GetCApp()
    local combatControl = cApp.gui.combatControl
    local playerPosition = combatControl.playerShipPosition
    return Hyperspace.Point(mousePosition.x - playerPosition.x, mousePosition.y - playerPosition.y)
end

---@param orig Hyperspace.Point
---@return Hyperspace.Point
local function convertEnemyShipPositionToGlobalPosition(orig)
    local cApp = Hyperspace.Global.GetInstance():GetCApp()
    local combatControl = cApp.gui.combatControl
    local position = combatControl.position
    local targetPosition = combatControl.targetPosition
    local enemyShipOriginX = position.x + targetPosition.x
    local enemyShipOriginY = position.y + targetPosition.y
    return Hyperspace.Point(orig.x + enemyShipOriginX, orig.y + enemyShipOriginY)
end

local function global_pos_to_player_pos(mousePosition)
    local cApp = Hyperspace.Global.GetInstance():GetCApp()
    local combatControl = cApp.gui.combatControl
    local playerPosition = combatControl.playerShipPosition
    return Hyperspace.Point(mousePosition.x - playerPosition.x, mousePosition.y - playerPosition.y)
end

-- Returns a table where the indices are the IDs of all rooms adjacent to the given room
-- and the values are the rooms' coordinates
local function get_adjacent_rooms(shipId, roomId, diagonals)
    local shipGraph = Hyperspace.ShipGraph.GetShipInfo(shipId)
    local roomShape = shipGraph:GetRoomShape(roomId)
    local adjacentRooms = {}
    local currentRoom = nil
    local function check_for_room(x, y)
        currentRoom = shipGraph:GetSelectedRoom(x, y, false)
        if currentRoom > -1 and not adjacentRooms[currentRoom] then
            adjacentRooms[currentRoom] = Hyperspace.Pointf(x, y)
        end
    end
    for offset = 0, roomShape.w - 35, 35 do
        check_for_room(roomShape.x + offset + 17, roomShape.y - 17)
        check_for_room(roomShape.x + offset + 17, roomShape.y + roomShape.h + 17)
    end
    for offset = 0, roomShape.h - 35, 35 do
        check_for_room(roomShape.x - 17, roomShape.y + offset + 17)
        check_for_room(roomShape.x + roomShape.w + 17, roomShape.y + offset + 17)
    end
    if diagonals then
        check_for_room(roomShape.x - 17, roomShape.y - 17)
        check_for_room(roomShape.x + roomShape.w + 17, roomShape.y - 17)
        check_for_room(roomShape.x + roomShape.w + 17, roomShape.y + roomShape.h + 17)
        check_for_room(roomShape.x - 17, roomShape.y + roomShape.h + 17)
    end
    return adjacentRooms
end

-- Per-frame tracking (reset in SHIP_LOOP)
local currentRadiationAmount = {}
local reactorRoom = {}
currentRadiationAmount[0] = 0
currentRadiationAmount[1] = 0
reactorRoom[0] = -1
reactorRoom[1] = -1

-- Save/load state
local loadComplete = {}
loadComplete[0] = false
loadComplete[1] = false

-- ============================================================
-- CONSTANTS
-- ============================================================

local WATER_PUMP_RATE        = 1.0
local MAX_WATER              = 100
local WATER_BOILOFF_RATE     = 1.0
local PUMP_STALL_DURATION    = 3.0

local MAX_FISSION            = 100000
local MIN_FISSION            = 0.1
local FISSION_DANGER         = 5000
local MAX_FISSION_REAL       = 2000000
local FISSION_RATE           = 1.0

local HEAT_FISSION_COEFF = 0.3
local WATER_FISSION_COEFF = 0.4

local K_BASE                 = 0.40
local K_ROD                  = 1.20
local ROD_SPEED_COEFF        = 0.005

--- crit_terms() - the reactivity sum in one place - lives further down, just
--- above uiPrim(): the main chunk sits at the 200-local ceiling, so it cannot be
--- declared here among the constants.  Its aether tuning table (local AE) is
--- defined beside it for the same reason.

local ROD_GAINS_AUTO = { kp = 1.0, ki = 0.2, kd = 0.1, maxUp = 3.75, maxDown = 6.25 }
local ROD_GAINS_MANUAL = { kp = 3.0, ki = 1.0, kd = 0.5, maxUp = 10, maxDown = 20 }

local FISSION_GAINS_AUTO = { kp = 0.1 }
local CRIT_GAINS_AUTO = { kp = 0.2, kd = 0.5 }

local HEAT_PER_FISSION       = 0.01
local PASSIVE_COOLING_RATE   = 0.001
local COOLING_EXPONENT       = 1.3
local WATER_PER_POWER_UNIT   = 0.25
local HEAT_PER_POWER_UNIT    = 0.95

local STALL_TEMP        = 100
local HEATING_LIMIT     = 200
local NOMINAL_TEMP      = 200
local NOMINAL_LIMIT     = 400
local WARNING_LIMIT     = 700
local DANGER_LIMIT      = 1400
local MELTDOWN_TEMP     = 1400
local MAX_HEAT_SOFT     = 3000

local HEAT_AUTO_SETPOINT = (NOMINAL_LIMIT + NOMINAL_TEMP) / 2

-- SCRAM: rods drive in far faster than the PID ever would, but it is still a
-- travel.  Once the rod bottoms out the state is held for SCRAM_HOLD seconds so
-- the reactor cannot simply be restarted on the same frame.
local SCRAM_ROD_SPEED = 62.5     -- rod %/s, vs 20 for a manual pull
local SCRAM_HOLD      = 5.0      -- seconds at rod 0 before scram clears

-- ============================================================
-- ABILITY TUNING
-- ============================================================
-- nuke is the longest cold, and it is paid after the core is rebuilt: the
-- shot spends the reactor itself.  Re-tunable.
local AB_COOLDOWN      = { water = 8, rad = 25, surge = 30, nuke = 40 }
local NUKE_MISSILES    = 1        -- rounds the warhead needs in the rack
local WATER_DUMP_RATE  = 6.0      -- water units/s burned while dumping
local WATER_DUMP_HEAT  = 26.0     -- heat/s removed per unit burned, before scaling
local WATER_DUMP_FLOOR = 0.10     -- must stop with 10% of the tank left
local VENT_MIN_FISSION = 0.01     -- share of the safe limit needed to vent:
                                  -- a core this cold cannot push anything out
local VENT_HEAT_SHED   = 0.12     -- share of current heat dumped instantly
local VENT_FISSION_CUT = 0.30     -- share of current fission burned off
local SURGE_DURATION   = 20.0    -- a surge is a commitment, not a tap
local SURGE_STAB_COST  = 0.35     -- stability %/s while surging
local SURGE_POWER      = 1        -- extra power per connected system
local NUKE_MIN_FISSION = 1.0      -- share of the safe limit needed to eject
local NUKE_MIN_LEVEL   = 5        -- reactor level required to fit and fire it

-- Surge payoff, per point of power actually delivered to the cabled system: the
-- feed is recorded in SET_BONUS_POWER rather than guessed from the cable count,
-- so a system receiving two power gets twice the boost of one receiving a single
-- point.  The first three are on the same scale the battery's Surge Overdrive
-- uses; `ion` is the discharge every fed system takes when the surge ends (a
-- system with no ion capacity in its room still takes the lock - FTL applies it
-- to the room, not the crew).
local SURGE_BOOST = {
    shield = 0.05,   -- SHIELD_RECHARGE: +5 % per point of power fed to shields
    weapon = 0.02,   -- AUTO_COOLDOWN:   +2 % per point of power fed to weapons
    dodge  = 1.5,    -- evasion:        +1.5 % per point of power fed to engines
    ion    = 2,      -- ion bars taken by each cabled system at the end
}
-- Two bars, but five seconds: the engine charges five seconds per ion point, so
-- the lock timer is cut back after the discharge lands.
local SURGE_ION_SECONDS = 5.0

-- Core stability
local STABILITY_MAX              = 100
local STABILITY_HEAT_DRAIN       = 6.0
local STABILITY_FISSION_DRAIN    = 0.5

-- The sound module is its own file (this chunk is at the 200-local ceiling) and
-- must quantise the same quantities this one computes, so the units it needs
-- are published here instead of being copied there.
mods.lilyinno.auxreactor.constants = {
    FISSION_DANGER = FISSION_DANGER,
    MIN_FISSION = MIN_FISSION,
    STABILITY_MAX = STABILITY_MAX,
    MAX_WATER = MAX_WATER,
    STALL_TEMP = STALL_TEMP,
    NOMINAL_LIMIT = NOMINAL_LIMIT,
}
local STABILITY_ROD_SHOCK_THRESH = 40
local STABILITY_ROD_SHOCK_DRAIN  = 0.1
local STABILITY_DAMAGE_DRAIN     = 15
local STABILITY_SHIPHIT_DRAIN    = 2
local STABILITY_RECOVER_RATE     = 1.0    -- %/s, yellow zone and below
local STABILITY_RECOVER_OFFLINE  = 4.0    -- %/s, rod fully in
local STABILITY_AUTO_JITTER      = 18.0   -- rod % the auto loop wanders at 0 stability
local STABILITY_OUTPUT_LOSS      = 0.40   -- share of output lost at 0 stability
local STABILITY_NOISE_THRESH     = 70
local STABILITY_FLUCT_MULT       = 3.0
local STABILITY_OUTPUT_THRESH    = 50
local STABILITY_OUTPUT_FLOOR     = 0.7
local STABILITY_EVENT_THRESH     = 30
local STABILITY_EVENT_MIN_T      = 8
local STABILITY_EVENT_MAX_T      = 15
local STABILITY_RUNAWAY_RATE     = 3.0
local STABILITY_RUNAWAY_EXIT_T   = WARNING_LIMIT
local STABILITY_WARN_THRESH      = 50
local STABILITY_DANGER_THRESH    = 25

-- Random fluctuations
local FLUCTUATION_AMOUNT    = 0.015
local FLUCTUATION_SMOOTH    = 0.5
local HEAT_FLUCT_AMPLITUDE  = 0.20
local HEAT_FLUCT_WAVES_N    = 5
local HEAT_FLUCT_MIN_PERIOD = 12
local HEAT_FLUCT_MAX_PERIOD = 200
local HEAT_FLUCT_MIN_LFO    = 60
local HEAT_FLUCT_MAX_LFO    = 300

-- Damage/impact effects
local HIT_ROD_JOSTLE        = 20
local HIT_ROD_TARGET_JUMP   = 30
local HIT_HEAT_SPIKE        = 150
local HIT_WATER_LOSS        = 15
local HIT_PID_JITTER_TIME   = 3.0
local SHIP_HIT_ROD_JOSTLE   = 8
local SHIP_HIT_PID_JITTER   = 1.0

local POWER_PER_LEVEL  = 2

local RADIATION_CREW_DMG    = 45.0
local SELF_DEGRADE_RATE     = 0.5
local OVERHEAT_DEGRADE_RATE = 0.2
local OVERHEAT_FIRE_RATE    = 10.0
local BROKEN_COOLING_RATE  = 3.0
local EXPLOSION_THRESHOLD   = 200

local HS_COOLING_RATE   = 5
local HS_SATURATION     = 100
local HS_DRAIN_RATE     = 3

local AUG_COOLRUNNING    = "UPG_LILY_REACTOR_COOLRUNNING"
local AUG_EX_COOLRUNNING = "EX_LILY_REACTOR_COOLRUNNING"
local AUG_CASING         = "UPG_LILY_REACTOR_CASING"
local AUG_EX_CASING      = "EX_LILY_REACTOR_CASING"
local AUG_CONTAINMENT    = "UPG_LILY_REACTOR_CONTAINMENT"
local AUG_EX_CONTAINMENT = "EX_LILY_REACTOR_CONTAINMENT"
local AUG_HEATSINKS      = "UPG_LILY_REACTOR_HEATSINKS"
local AUG_AETHER         = "UPG_LILY_REACTOR_AETHER"
local AUG_ABILITIES      = "UPG_LILY_REACTOR_ABILITIES"
local AUG_EX_HEATSINKS   = "EX_LILY_REACTOR_HEATSINKS"

-- ============================================================
-- GUI LAYOUT
-- Every number here is baked into the textures by
-- graphics/reactor_ui/compose_reactor_ui.py; ui_manifest.json in that folder is
-- the generator-side source of truth.  Coordinates are RELATIVE TO THE ANCHOR
-- (canvas pixels), and every layer PNG is the same canvas with its art already
-- placed, so a single anchor places the whole panel.
-- ============================================================
-- Layout numbers live in one table: the main chunk sits at Lua's 200-local
-- ceiling, so 42 separate locals would push it over and the engine would fail to
-- load the whole script.
local U = {
    REACTOR_X = 37, REACTOR_Y = -114,      -- anchor on the system box
    PAD = 5,                                -- transparent glow margin baked in
    CANVAS_W = 67, CANVAS_H = 155,
    COMPACT_SHIFT = 10,                     -- no-heatsink panel is 10px shorter

    ARC_X = 9, ARC_Y = 37,                  -- heat arc sprite origin
    ARC_PIVOT_X = 33.5, ARC_PIVOT_Y = 67.0,

    BAR_WATER_X = 9, BAR_WATER_Y = 61, BAR_WATER_W = 5, BAR_WATER_H = 71,
    BAR_POWER_X = 16, BAR_POWER_Y = 61, BAR_POWER_W = 5, BAR_POWER_H = 71,

    ROD_CH_X = 32, ROD_CH_Y = 64, ROD_CH_W = 3, ROD_CH_H = 51,
    ROD_RETRACT = 48,                       -- px the rod lifts at 100%
    NEEDLE_BASE_Y = 112, NEEDLE_RANGE = 48,
    HITBOX_ROD = { x = 22, y = 61, w = 22, h = 57 },
    NEEDLE_X = 33, NEEDLE_Y = 57,           -- fission needle pivot (core dial)

    CRT_X = 26, CRT_Y = 122, CRT_W = 15, CRT_H = 8,
    OSCR_SAMPLE = 0.2, OSCR_N = 15,

    BTN_X = 46,                             -- 12px face inside a 14px sprite
    BTN_SPRITE_X = 45,                      -- sprite origin (1px tab column first)
    BTN_Y = { 61, 71, 81, 91, 101, 111, 121 },
    BTN_W = 12, BTN_H = 8, BTN_H_TALL = 11,

    HS_HIT_DISCONNECT = { x = 9, y = 27, w = 11, h = 8 },
    HS_HIT_CONNECT = { x = 47, y = 27, w = 11, h = 8 },
    HS_CAPSULE = { x = 24, y = 27, w = 19, h = 7 },
}

-- primitives are loaded twice, once per panel variant: "" is the full panel
-- (with the heatsink row), "_c" the compact one whose body sits 10 px higher.
-- Baking both means the render never translates and nothing can drift.
local PRIM
local baseCompactPrim

local STATUS_KEYS = { "offline", "stall", "nominal", "heating",
                      "warning", "danger", "goodbye" }
local ARC_KEYS = { "stall", "heating", "nominal", "warning", "danger", "meltdown" }
local BTN_PAL = { "dim", "lit", "hot" }        -- disabled / enabled / hover
local BTN_SUFFIX = { dim = "off", lit = "on", hot = "select2" }

-- ability key: locked plus the five the player can unlock
local ABILITY_KEYS = { "locked", "rad", "water", "surge", "nuke" }
local ABILITY_SET = {}
for _, k in ipairs(ABILITY_KEYS) do ABILITY_SET[k] = true end

-- every button icon; the ones in BTN_TOGGLES also ship a "t" variant whose two
-- yellow side tabs mean "toggled on"
local BTN_KEYS = { "auto", "scram", "1", "2", "3", "4",
                   "locked", "rad", "nuke", "water", "vent", "surge" }
local BTN_TOGGLES = { auto = true, ["1"] = true, ["2"] = true, ["3"] = true, ["4"] = true }

-- CRT trace phase, advanced once per tick so the scope animates
local oscPhase = 0

-- Nuke shot in flight, and the blast it left queued: both are touched from the
-- ship loop, so they have to be declared above it
local pendingNuke = nil
-- how long to wait for an impact event before landing the warhead anyway: a
-- missile crosses the screen in about a second, so 1.6 s is arrival plus slack
local NUKE_FLIGHT_MAX = 1.6
local pendingBlast = nil

-- Explosion animation tracking
local reactAnimations = {}

-- CRT stability history, indexed by ship id (render-side only, never saved)
local stabHist = {}

-- Cable connection UI
local connectCrosshair
local connectCursorValid
local connectCursorInvalid
local playerCursorRestore
local playerCursorRestoreInvalid

-- Room interior primitives (render slot)
local roomDormant, roomPerfect, roomDanger, roomBroken, roomThreatened
local roomRadhazard = {}

-- Connected-system indicators
local rcvIndicatorMain
local rcvIndicator = {}

-- heat (0..DANGER_LIMIT) -> arc sweep fraction.  Five zones are drawn; the
-- meltdown zone still exists mechanically but is not marked on the gauge, which
-- simply stays pegged at full.  The shares keep the proportions of the old
-- linear bar so the gauge reads the same.
local ARC_ZONES = {
    { tMax = 100,  f0 = 0.00, f1 = 0.20 },
    { tMax = 200,  f0 = 0.20, f1 = 0.40 },
    { tMax = 400,  f0 = 0.40, f1 = 0.60 },
    { tMax = 700,  f0 = 0.60, f1 = 0.80 },
    { tMax = 1400, f0 = 0.8, f1 = 1.00 },
}

-- Baked arc-clipping geometry: see graphics/reactor_ui/gen_arc_geometry.py.
-- x, y0, y1, t0, t1 -- t is the sweep parameter (0 cold -> 1 hot); t falls with
-- y on the left arm and rises with y on the right arm.
local ARC_SEGS = {
    0,10,18,0.123,0.022, 1,9,19,0.142,0.014, 2,8,20,0.162,0.005, 3,7,21,0.182,-0.005,
    4,6,21,0.201,0.002, 5,5,21,0.221,0.010, 6,4,21,0.240,0.019, 7,4,21,0.252,0.029,
    8,3,8,0.271,0.229, 8,11,21,0.198,0.040, 9,3,8,0.283,0.242, 9,16,20,0.144,0.072,
    10,2,9,0.302,0.247, 10,17,19,0.143,0.106, 11,2,9,0.314,0.261, 12,1,9,0.333,0.277,
    13,1,9,0.346,0.293, 14,2,9,0.354,0.309, 15,2,8,0.368,0.334, 16,0,8,0.390,0.351,
    17,0,7,0.404,0.374, 18,0,4,0.418,0.405, 18,6,7,0.397,0.392, 19,0,4,0.432,0.421,
    20,0,5,0.446,0.434, 21,0,5,0.460,0.451, 22,0,6,0.475,0.467, 23,0,6,0.489,0.486,
    24,0,6,0.504,0.504, 25,0,6,0.518,0.522, 26,0,6,0.533,0.540, 27,0,5,0.547,0.556,
    28,0,5,0.562,0.573, 29,0,4,0.576,0.587, 30,0,4,0.590,0.603, 30,6,7,0.611,0.616,
    31,0,7,0.604,0.633, 32,0,8,0.617,0.657, 33,2,8,0.639,0.674, 34,2,9,0.653,0.698,
    35,1,9,0.662,0.715, 36,1,9,0.675,0.731, 37,2,9,0.693,0.746, 38,2,9,0.706,0.761,
    38,17,19,0.865,0.901, 39,3,8,0.725,0.765, 39,16,20,0.863,0.935, 40,3,8,0.737,0.778,
    40,11,21,0.810,0.968, 41,4,21,0.756,0.979, 42,4,21,0.767,0.988, 43,5,21,0.787,0.997,
    44,6,21,0.806,1.005, 45,7,21,0.826,1.012, 46,8,20,0.845,1.003, 47,9,19,0.865,0.994,
    48,10,18,0.885,0.986,
}

--- Aether rod reactivity map.  This is a self-regulating core: its temperature
--- coefficient is NEGATIVE and steep, so a given rod setting settles at a
--- TEMPERATURE rather than at a fission rate.
---   heatBonus = tempTerm - AE.HEAT_RATE * dT/dt   (both clamped)
--- HEAT_FLIP is the kelvin where the temperature term crosses zero, so raising
--- it moves the whole self-regulation band hotter; HEAT_SLOPE is how much
--- reactivity a kelvin is worth, i.e. how hard the core fights an excursion and
--- how far the rod has to travel between cold and hot.
--- HEAT_RATE is the damper.  Fission integrates criticality and heat integrates
--- fission, so a temperature coefficient alone gives a pure double integrator:
--- with a rod parked by hand the core rings between ~380 and ~930 K for as long
--- as the organic heat noise keeps exciting it, and the swings take it into the
--- fire band.  Reactivity that answers the temperature *ramp* adds the missing
--- first-derivative term and any load transient settles instead of ringing.
--- tools/test_aether_loop.lua sweeps all of it.
--- One table, not seven locals: the main chunk is at the 200-local ceiling.
local AE = {
    HEAT_FLIP     = 100,   -- K, where the temperature term is zero
    HEAT_SLOPE    = 0.002, -- reactivity per K (negative: hotter = less reactive)
    HEAT_COLD     = 0.60,  -- cap on the positive/cold side (a cold core is prompt)
    HEAT_HOT      = 1.00,  -- cap on the negative/hot side (how far it can damp)
    HEAT_RATE     = 0.05,  -- reactivity per K/s of ramp (the damper)
    HEAT_RATE_MAX = 5.0,   -- cap on the ramp input, K/s: with HEAT_RATE it
                           -- bounds the damper at 0.25 reactivity, the same
                           -- authority the auto controller's crit clamp has
    VOID_COEFF    = 0.40,  -- reactivity per full water tank (wet = more reactive)
}

local function crit_terms(state, aether)
    local water = state.water or 0
    local heat = state.heat or 0
    local rod = (state.controlRod or 0) / 100
    local speed = state.rodSpeed or 0
    local voidBonus, heatBonus, rodTerm, speedTerm
    if aether then
        -- aether rod: void and heat scale the other way round, and rod speed
        -- adds reactivity instead of subtracting it.  The position term keeps
        -- its sign - a retracted rod is still the hot end, otherwise the core
        -- could never be started at all.
        voidBonus = (water / MAX_WATER) * AE.VOID_COEFF
        -- written out rather than via clamp(): clamp() is declared below this
        -- function, and a local is only visible below its own line
        local tempTerm = math.max(-AE.HEAT_HOT,
                         math.min(AE.HEAT_COLD, (AE.HEAT_FLIP - heat) * AE.HEAT_SLOPE))
        local rate = state.heatRate or 0
        if rate > AE.HEAT_RATE_MAX then rate = AE.HEAT_RATE_MAX
        elseif rate < -AE.HEAT_RATE_MAX then rate = -AE.HEAT_RATE_MAX end
        -- rising core = less reactive, falling core = more reactive: the damper
        -- must take away on the way up and give back on the way down, so this is
        -- a subtraction and the coefficient is positive
        heatBonus = tempTerm - rate * AE.HEAT_RATE
        rodTerm = K_ROD * rod * (1 + voidBonus + heatBonus)
        speedTerm = speed * ROD_SPEED_COEFF
    else
        voidBonus = (1 - water / MAX_WATER) * WATER_FISSION_COEFF
        heatBonus = math.max(0, heat - STALL_TEMP) / NOMINAL_LIMIT * HEAT_FISSION_COEFF
        rodTerm = K_ROD * rod * (1 + voidBonus + heatBonus)
        speedTerm = speed * -ROD_SPEED_COEFF
    end
    return voidBonus, heatBonus, rodTerm, speedTerm
end

local function uiPrim(path, tint)
    return Hyperspace.Resources:CreateImagePrimitiveString(
        path, U.REACTOR_X, U.REACTOR_Y, 0,
        tint or Graphics.GL_Color(1, 1, 1, 1), 1, false)
end

local function load_prim_set()
    local t = { arc = {}, btn = {}, status = {}, statusC = {} }
    t.base = uiPrim("systemUI/lily_aux_reactor2_base.png")
    for _, n in ipairs(ARC_KEYS) do
        t.arc[n] = uiPrim("systemUI/lily_aux_reactor2_arc_" .. n .. ".png")
    end
    for _, n in ipairs(STATUS_KEYS) do
        t.status[n] = uiPrim("systemUI/lily_aux_reactor2_status_" .. n .. ".png")
        t.statusC[n] = uiPrim("systemUI/lily_aux_reactor2_status_" .. n .. "_c.png")
    end
    t.waterOff = uiPrim("systemUI/lily_aux_reactor2_waterbar_off.png")
    t.waterOn = uiPrim("systemUI/lily_aux_reactor2_waterbar_on.png")
    t.powerOff = uiPrim("systemUI/lily_aux_reactor2_powerbar_off.png")
    t.powerOn = uiPrim("systemUI/lily_aux_reactor2_powerbar_on.png")
    t.powerPotential = uiPrim("systemUI/lily_aux_reactor2_powerbar_on.png",
        Graphics.GL_Color(0.42, 0.42, 0.42, 1))
    t.rodGauge = uiPrim("systemUI/lily_aux_reactor2_rod_gauge.png")
    t.rodTrack = uiPrim("systemUI/lily_aux_reactor2_rod_track.png")
    t.rodFill = uiPrim("systemUI/lily_aux_reactor2_rod.png")
    t.rodFillAether = uiPrim("systemUI/lily_aux_reactor2_rod_aether.png")
    t.needleBlue = uiPrim("systemUI/lily_aux_reactor2_needle_blue.png")
    t.needleRed = uiPrim("systemUI/lily_aux_reactor2_needle_red.png")
    t.fissionHazard = uiPrim("systemUI/lily_aux_reactor2_fission_hazard.png")
    t.hsCool = uiPrim("systemUI/lily_aux_reactor2_hs_cool.png")
    t.hsBright = uiPrim("systemUI/lily_aux_reactor2_hs_bright.png")
    t.crtOn = uiPrim("systemUI/lily_aux_reactor2_crt_on.png")
    t.crtOff = uiPrim("systemUI/lily_aux_reactor2_crt_off.png")
    t.crtHazard = uiPrim("systemUI/lily_aux_reactor2_crt_hazard.png")
    for _, icon in ipairs(BTN_KEYS) do
        local variants = BTN_TOGGLES[icon] and { "n", "t" } or { "n" }
        for _, var in ipairs(variants) do
            for _, pal in ipairs(BTN_PAL) do
                t.btn[icon .. "_" .. var .. "_" .. pal] =
                    uiPrim("systemUI/lily_aux_reactor2_btn_" .. icon .. "_" .. var .. "_"
                           .. BTN_SUFFIX[pal] .. ".png")
            end
        end
    end
    return t
end

script.on_init(function(newGame)
    loadComplete[0] = false
    loadComplete[1] = false

    PRIM = load_prim_set()
    -- the compact panel is only a shorter frame: it is drawn COMPACT_SHIFT px
    -- lower so the header follows it while every gauge stays exactly in place
    baseCompactPrim = uiPrim("systemUI/lily_aux_reactor2_base_c.png")

    connectCrosshair = Hyperspace.Resources:CreateImagePrimitiveString(
        "misc/crosshairs_placed_lily_aux_reactor_connect.png", -20, -20, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    connectCursorValid = Hyperspace.Resources:GetImageId("mouse/mouse_lily_aux_reactor_connect_valid.png")
    connectCursorInvalid = Hyperspace.Resources:GetImageId("mouse/mouse_lily_aux_reactor_connect.png")

    rcvIndicatorMain = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/aux_reactor_connected_main.png", 0, 0, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    for i = 1, 4 do
        rcvIndicator[i] = Hyperspace.Resources:CreateImagePrimitiveString(
            "systemUI/aux_reactor_connected_" .. i .. ".png", 0, 0, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    end

    roomDormant = Hyperspace.Resources:CreateImagePrimitiveString(
        "ship/interior/room_lily_aux_reactor_dormant.png", -17.5, -17.5, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    roomPerfect = Hyperspace.Resources:CreateImagePrimitiveString(
        "ship/interior/room_lily_aux_reactor_perfect.png", -17.5, -17.5, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    roomDanger = Hyperspace.Resources:CreateImagePrimitiveString(
        "ship/interior/room_lily_aux_reactor_danger.png", -17.5, -17.5, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    roomBroken = Hyperspace.Resources:CreateImagePrimitiveString(
        "ship/interior/room_lily_aux_reactor_broken.png", -17.5, -17.5, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    roomThreatened = Hyperspace.Resources:CreateImagePrimitiveString(
        "ship/interior/room_lily_aux_reactor_threatened.png", -17.5, -17.5, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    for _, o in ipairs({0.25, 0.5, 0.75, 1.0}) do
        roomRadhazard[#roomRadhazard + 1] = Hyperspace.Resources:CreateImagePrimitiveString(
            "ship/interior/room_lily_aux_reactor_radhazard.png", -17.5, -17.5, 0, Graphics.GL_Color(1, 1, 1, o), 1, false)
    end
end)

-- ============================================================
-- UTILITY
-- ============================================================

local function clamp(val, lo, hi)
    if val < lo then return lo end
    if val > hi then return hi end
    return val
end

local function get_room_at_location(shipManager, location, includeWalls)
    return Hyperspace.ShipGraph.GetShipInfo(shipManager.iShipId):GetSelectedRoom(location.x, location.y, includeWalls)
end

local function _state(shipManager)
    return userdata_table(shipManager, "mods.lilyinno.auxreactor")
end

local function hasReactorAug(shipManager, augBase)
    return mods.lilyinno.hasAug(shipManager, augBase) +
           mods.lilyinno.hasAug(shipManager, "EX_" .. augBase:sub(5))
end

-- ============================================================
-- INSTALLED ABILITY
-- ============================================================

-- The key has no setter: the storage menu writes a player variable and the
-- panel reads it, exactly like the infusion bay's fourth slot.  Index order is
-- the menu order below.
local ABILITY_SELECT_VAR = "lily_aux_reactor_ability_select"
local ABILITY_BY_INDEX = { "water", "rad", "surge", "nuke" }

--- @param shipManager Hyperspace.ShipManager
--- @return string installed ability, or "locked"
local function get_installed_ability(shipManager)
    if not shipManager then return "locked" end
    if hasReactorAug(shipManager, AUG_ABILITIES) == 0 then return "locked" end
    local v = Hyperspace.playerVariables[ABILITY_SELECT_VAR]
    local name = v and ABILITY_BY_INDEX[v] or nil
    -- A level-4 housing is not a reason to hide the ability: the key stays
    -- visible and greyed and the tooltip names the level it needs.  Hiding it
    -- reads as "the ability is missing", which is exactly how it was reported.
    if not name then return "locked" end
    return name
end

-- ============================================================
-- HEAT ZONE
-- ============================================================

local function getHeatZone(heat)
    if heat <= 0 then
        return { name = "OFF", color = "blue", id = 0 }
    elseif heat < STALL_TEMP then
        return { name = "Stall", color = "blue", id = 1 }
    elseif heat < HEATING_LIMIT then
        return { name = "Heating", color = "yellow", id = 2 }
    elseif heat < NOMINAL_LIMIT then
        return { name = "Nominal", color = "green", id = 3 }
    elseif heat < WARNING_LIMIT then
        return { name = "Warning", color = "orange", id = 4 }
    elseif heat < DANGER_LIMIT then
        return { name = "Danger", color = "red", id = 5 }
    else
        return { name = "Meltdown", color = "black", id = 6 }
    end
end

-- Heat zone pixel mapping for per-zone stenciling (texture X offsets in heatbar_on.png)
local HEAT_ZONES = {
    { name = "stall",    tMin = 0,    tMax = 100,   px = 16, w = 7 },
    { name = "heating",  tMin = 100,  tMax = 200,   px = 24, w = 7 },
    { name = "nominal",  tMin = 200,  tMax = 400,   px = 32, w = 11 },
    { name = "warning",  tMin = 400,  tMax = 700,   px = 44, w = 6 },
    { name = "danger",   tMin = 700,  tMax = 1400,  px = 51, w = 6 },
    { name = "meltdown", tMin = 1400, tMax = 3000,  px = 58, w = 7 },
}

local function getPowerZoneMultiplier(heat, hasCoolRunning)
    if heat < STALL_TEMP then return 0 end
    if heat < HEATING_LIMIT then
        return (heat - STALL_TEMP) / (HEATING_LIMIT - STALL_TEMP)
    end
    if heat < NOMINAL_LIMIT then return 1.0 end
    if hasCoolRunning then return 1.0 end
    if heat < WARNING_LIMIT then
        return 1.0 + 0.5 * (heat - (NOMINAL_LIMIT + NOMINAL_TEMP) / 2) / (WARNING_LIMIT - (NOMINAL_LIMIT + NOMINAL_TEMP) / 2)
    end
    if heat < MELTDOWN_TEMP then
        return 1.5 -
        0.75 * (heat - WARNING_LIMIT) / (MELTDOWN_TEMP - WARNING_LIMIT)
    end
    return 0.0
end

-- ============================================================
-- COOLING & HEATSINKS
-- ============================================================

local function isHeatsinkActive(heat, shipManager)
    if hasReactorAug(shipManager, AUG_HEATSINKS) == 0 then return false end
    -- the player can cut the loop from the panel; nil counts as connected so
    -- existing saves keep behaving the same
    if _state(shipManager).heatsinkConnected == false then return false end
    return heat >= STALL_TEMP
end

local function getTotalCooling(shipManager, heat)
    local heatFactor = heat ^ COOLING_EXPONENT
    local cooling = PASSIVE_COOLING_RATE * heatFactor
    if isHeatsinkActive(heat, shipManager) then
        -- a hotter sink conducts less: effectiveness falls off as it saturates
        local sat = _state(shipManager).hsSaturation or 0
        cooling = cooling + HS_COOLING_RATE * ((heat - STALL_TEMP) / STALL_TEMP) * (1 - sat / HS_SATURATION)
    end
    return cooling
end

local function updateHeatsink(shipManager, heat, dt)
    if hasReactorAug(shipManager, AUG_HEATSINKS) == 0 then
        _state(shipManager).hsSaturation = 0
        return
    end
    local sat = _state(shipManager).hsSaturation or 0
    if isHeatsinkActive(heat, shipManager) then
        sat = clamp(sat + dt * (1 - sat / HS_SATURATION) * ((heat - STALL_TEMP) / STALL_TEMP), 0, HS_SATURATION)
    else
        sat = clamp(sat - HS_DRAIN_RATE * dt * (sat / HS_SATURATION), 0, HS_SATURATION)
    end
    _state(shipManager).hsSaturation = sat
end

-- ============================================================
-- EXPLOSION / EFFECTS
-- ============================================================

-- Where each reactor effect's top-left sits relative to a room centre: its frame
-- is square and centred except the plume, which is born at the bottom of its
-- frame so the steam emerges from the floor of the room rather than its middle.
mods.lilyinno.auxreactor.animAnchor = {
    lily_aux_reactor_explosion = { dx = -157.5, dy = -157.5 },
    lily_aux_reactor_vent      = { dx = -157.5, dy = -157.5 },
    lily_aux_reactor_arc       = { dx = -64,    dy = -64 },
    lily_aux_reactor_steam     = { dx = -48,    dy = -104 },
}

--- Play a one-shot animation centred on a room of `shipManager`, tracked so the
--- render hook can advance and retire it.  Unknown names and rooms are silent
--- failures on purpose: an effect must never take the system update down.
function mods.lilyinno.auxreactor.spawnAnim(name, shipManager, roomId)
    if not shipManager or not roomId or roomId < 0 then return end
    local anchor = mods.lilyinno.auxreactor.animAnchor[name]
    if not anchor then return end
    local anim = Hyperspace.Animations:GetAnimation(name)
    if not anim then return end
    local c = shipManager:GetRoomCenter(roomId)
    anim.position = Hyperspace.Pointf(c.x + anchor.dx, c.y + anchor.dy)
    anim:Start(false)
    reactAnimations[#reactAnimations + 1] = { anim = anim, id = shipManager.iShipId }
end

local function triggerExplosion(shipManager, fission, heat, roomId, maxed)
    if not roomId or roomId < 0 then return end
    -- containment scrubs most of the ignition risk out of the blast
    local fireMult = hasReactorAug(shipManager, AUG_CONTAINMENT) > 0 and 0.25 or 1
    -- the core's own charge sets the yield; the aether rod fires it at full
    -- charge regardless, which is the only reason the shot can be taken from a
    -- nominal reactor at all
    local intensity = 1.5 * (maxed and 2 or clamp(fission / MAX_FISSION + heat / MAX_HEAT_SOFT, 0.5, 2))
    local hullDmg = math.min(8, 1 + math.floor(intensity * 4))
    local sysDmg  = math.min(8, math.floor(intensity * 4))
    local crewDmg = math.min(8, math.floor(intensity * 4))

    -- Ring 0: reactor room, full all-damage
    local dmg = Hyperspace.Damage()
    dmg.iDamage = hullDmg
    dmg.iSystemDamage = 0
    dmg.iPersDamage = 0
    dmg.fireChance = math.ceil(10 * fireMult)
    dmg.iStun = 10
    shipManager:DamageArea(shipManager:GetRoomCenter(roomId), dmg, true)

    -- Spawn explosion animation at reactor room center
    mods.lilyinno.auxreactor.spawnAnim("lily_aux_reactor_explosion", shipManager, roomId)

    -- Ring 1: adjacent rooms, 50% system + crew, no hull
    local damagedRooms = { [roomId] = true }
    local ring1 = get_adjacent_rooms(shipManager.iShipId, roomId, true)
    for adjRoomId, _ in pairs(ring1) do
        damagedRooms[adjRoomId] = true
        dmg = Hyperspace.Damage()
        dmg.iDamage = 0
        dmg.iSystemDamage = math.ceil(sysDmg * 0.5)
        dmg.iPersDamage = math.ceil(crewDmg * 0.5)
        dmg.fireChance = math.ceil(5 * fireMult)
        dmg.breachChance = 5
        dmg.iStun = 5
        shipManager:DamageArea(shipManager:GetRoomCenter(adjRoomId), dmg, true)
    end

    -- Ring 2: 25% system + crew, no hull
    for adjRoomId, _ in pairs(ring1) do
        local ring2 = get_adjacent_rooms(shipManager.iShipId, adjRoomId, true)
        for r2id, _ in pairs(ring2) do
            if not damagedRooms[r2id] then
                damagedRooms[r2id] = true
                dmg = Hyperspace.Damage()
                dmg.iDamage = 0
                dmg.iSystemDamage = math.floor(sysDmg * 0.25)
                dmg.iPersDamage = math.floor(crewDmg * 0.25)
                dmg.iIonDamage = math.ceil(crewDmg * 0.25)
                dmg.fireChance = math.ceil(1 * fireMult)
                dmg.breachChance = 3
                shipManager:DamageArea(shipManager:GetRoomCenter(r2id), dmg, true)
            end
        end
    end

    mods.lilyinno.auxreactor.cue("shockwave")
end

-- ============================================================
-- CABLE HELPERS
-- ============================================================

local function getCables(shipManager)
    local cables = _state(shipManager).cables
    if not cables then
        cables = { nil, nil, nil, nil }
        _state(shipManager).cables = cables
    end
    return cables
end

-- ============================================================
-- REACTOR SLOT COMPUTATION
-- ============================================================

local function computeReactorSlot(shipManager, roomId)
    local shipGraph = Hyperspace.ShipGraph.GetShipInfo(shipManager.iShipId)
    local roomShape = shipGraph:GetRoomShape(roomId)
    local tilesWide = roomShape.w / 35
    local tilesHigh = roomShape.h / 35

    if tilesWide == 1 and tilesHigh == 1 then
        return 0, false
    end

    local adjacentRooms = get_adjacent_rooms(shipManager.iShipId, roomId, false)
    local topDoorX, bottomDoorX, leftDoorY, rightDoorY = {}, {}, {}, {}

    for _, contactPt in pairs(adjacentRooms) do
        if contactPt.y < roomShape.y then
            topDoorX[contactPt.x] = true
        elseif contactPt.y > roomShape.y + roomShape.h then
            bottomDoorX[contactPt.x] = true
        elseif contactPt.x < roomShape.x then
            leftDoorY[contactPt.y] = true
        elseif contactPt.x > roomShape.x + roomShape.w then
            rightDoorY[contactPt.y] = true
        end
    end

    local bestSlot = 0
    local bestScore = -999999

    for y = 0, tilesHigh - 1 do
        for x = 0, tilesWide - 1 do
            local tx = roomShape.x + x * 35
            local ty = roomShape.y + y * 35
            local doorCheckX = tx + 17
            local doorCheckY = ty + 17

            local n_free, n_walls, n_doors = 0, 0, 0

            if y > 0 then n_free = n_free + 1
            elseif topDoorX[doorCheckX] then n_doors = n_doors + 1
            else n_walls = n_walls + 1 end

            if y < tilesHigh - 1 then n_free = n_free + 1
            elseif bottomDoorX[doorCheckX] then n_doors = n_doors + 1
            else n_walls = n_walls + 1 end

            if x > 0 then n_free = n_free + 1
            elseif leftDoorY[doorCheckY] then n_doors = n_doors + 1
            else n_walls = n_walls + 1 end

            if x < tilesWide - 1 then n_free = n_free + 1
            elseif rightDoorY[doorCheckY] then n_doors = n_doors + 1
            else n_walls = n_walls + 1 end

            local score = - y * tilesWide + x + n_walls * 100 + n_free * 1000 - n_doors * 10000
            if score > bestScore then
                bestScore = score
                bestSlot = y * tilesWide + x
            end
        end
    end

    return bestSlot, true
end

-- ============================================================
-- ============================================================
-- SYSTEM BOX IDENTITY CHECK
-- ============================================================
-- ============================================================

local function is_reactor_box(systemBox)
    if not systemBox or not systemBox.pSystem then return false end
    local sysName = Hyperspace.ShipSystem.SystemIdToName(systemBox.pSystem.iSystemType)
    return sysName == "lily_aux_reactor" and systemBox.bPlayerUI
end

-- ============================================================
-- GET_LEVEL_DESCRIPTION
-- ============================================================

local function get_level_description_reactor(systemId, level, tooltip)
    if systemId ~= SYS_REACTOR then return end
    if not tooltip then
        return string.format("Energy output: %d", level and level * 2 or 2)
    else
        local shipManager = Hyperspace.ships.player
        local state = _state(shipManager)
        local heat = state.heat or 0
        local zone = getHeatZone(heat)
        local output = state.output or 0
        local potentialOutput = state.potentialOutput or 0
        local water = state.water or 0
        local controlRod = state.controlRod or 0
        local fission = state.fission or 0
        local autoMode = state.autoMode or false
        local modeLabel = autoMode and "Auto" or "Manual"
        local _, _, rodTerm, speedTerm = crit_terms(state, hasReactorAug(shipManager, AUG_AETHER) > 0)
        local crit = K_BASE + rodTerm + speedTerm
        local stability = state.stability or STABILITY_MAX
        local stabLine = string.format("Stability: %d%%", math.floor(stability))
        if state.destabilized then
            stabLine = stabLine .. " [DESTABILIZED - MELTDOWN RISK]"
        end
        local hsLine
        if hasReactorAug(shipManager, AUG_HEATSINKS) == 0 then
            hsLine = "Heatsink: not fitted"
        elseif state.heatsinkConnected == false then
            hsLine = "Heatsink: DISCONNECTED"
        else
            hsLine = "Heatsink: connected"
        end
        local abilityLine = "Ability: " .. get_installed_ability(shipManager)
        return string.format(
            "\nHeat: %d (%s)\nOutput: %d/%d\nMode: %s\nWater: %d%%\nRod: %d%%\nFission: %d\nCrit: %.3f\n%s\n%s\n%s",
            math.floor(heat), zone.name,
            math.floor(output), math.floor(potentialOutput),
            modeLabel,
            math.floor(water),
            math.floor(controlRod),
            math.floor(fission),
            crit,
            stabLine,
            hsLine,
            abilityLine
        )
    end
end

script.on_internal_event(Defines.InternalEvents.GET_LEVEL_DESCRIPTION, get_level_description_reactor)

-- ============================================================
-- CONSTRUCT_SYSTEM_BOX
-- ============================================================

local function make_button(systemBox, key, icon, variant, slot)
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

-- The heatsink loop keys are engine buttons like the others: bActive carries
-- "this cannot be pressed right now", so the connect key greys out while the
-- loop is up and the disconnect key greys out while it is cut.
local function make_hs_button(which, rect)
    local btn = Hyperspace.Button()
    btn:OnInit("systemUI/lily_aux_reactor2_hs_btn_" .. which,
        Hyperspace.Point(U.REACTOR_X + rect.x, U.REACTOR_Y + rect.y))
    btn.hitbox.x = 0
    btn.hitbox.y = 0
    btn.hitbox.w = rect.w
    btn.hitbox.h = rect.h
    btn.bActive = true
    return btn
end

local function construct_reactor_box(systemBox)
    if not is_reactor_box(systemBox) then return end
    systemBox.extend.xOffset = U.CANVAS_W + 18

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
    systemBox.table.abilityIcon = "locked"
end

script.on_internal_event(Defines.InternalEvents.CONSTRUCT_SYSTEM_BOX, construct_reactor_box)

-- ============================================================
-- TOOLTIPS
-- ============================================================

-- canvas-space hover rects for the parts that are not Button objects; the
-- header one is the only rect that moves with the compact frame
local TIP_RECTS = {
    { x = 9,  y = 9,   w = 49, h = 12, key = "status", header = true },
    { x = 22, y = 46,  w = 23, h = 15, key = "fission" },
    { x = 9,  y = 37,  w = 49, h = 22, key = "heat" },
    { x = 9,  y = 61,  w = 5,  h = 71, key = "water" },
    { x = 16, y = 61,  w = 5,  h = 71, key = "power" },
    { x = 22, y = 61,  w = 22, h = 57, key = "rod" },
    { x = 24, y = 120, w = 19, h = 12, key = "stability" },
}

local function tip_text(key, state, zone, statusKey)
    local function T(k)
        return Hyperspace.Text:GetText("tooltip_lily_aux_reactor_" .. k)
    end
    if key == "status" then
        return string.format(T("tip_status"), statusKey)
    elseif key == "heat" then
        return string.format(T("tip_heat"), math.floor(state.heat or 0), DANGER_LIMIT,
            zone.name)
    elseif key == "fission" then
        return string.format(T("tip_fission"), math.floor(state.fission or 0), FISSION_DANGER)
    elseif key == "water" then
        return string.format(T("tip_water"),
            math.floor(100 * clamp((state.water or 0) / MAX_WATER, 0, 1)))
    elseif key == "power" then
        return string.format(T("tip_power"), math.floor(state.output or 0),
            math.floor(state.potentialOutput or 0))
    elseif key == "rod" then
        return string.format(T("tip_rod"), math.floor(state.controlRod or 0),
            math.floor(state.rodTarget or 0))
    elseif key == "stability" then
        return string.format(T("tip_stability"), math.floor(state.stability or 0))
    end
    return nil
end

-- ============================================================
-- RENDER
-- ============================================================

-- ============================================================
-- RENDER HELPERS
-- ============================================================

-- heat -> 0..1 sweep on the semicircular gauge. Five zones are marked; anything
-- above the danger limit stays pegged at full.
local function heatArcFraction(heat)
    local prevT = 0
    for i = 1, #ARC_ZONES do
        local z = ARC_ZONES[i]
        if heat < z.tMax or i == #ARC_ZONES then
            local f = clamp((heat - prevT) / (z.tMax - prevT), 0, 1)
            return z.f0 + (z.f1 - z.f0) * f
        end
        prevT = z.tMax
    end
    return 1
end

-- Stencil the swept part of the arc. Each entry of ARC_SEGS is one ring
-- column-run (x, y0, y1, t0, t1): t falls with y on the left arm and rises on
-- the right arm, so the lit part of a run is contiguous from one end.
local function stencil_arc(frac)
    local col = Graphics.GL_Color(1, 1, 1, 1)
    local f = clamp(frac, 0, 1)
    for i = 1, #ARC_SEGS, 5 do
        local x, y0, y1 = ARC_SEGS[i], ARC_SEGS[i + 1], ARC_SEGS[i + 2]
        local t0, t1 = ARC_SEGS[i + 3], ARC_SEGS[i + 4]
        local from, to
        if t0 > t1 then
            if f >= t0 then
                from, to = y0, y1
            elseif f > t1 then
                -- lighting from the bottom of the run up: round the boundary up
                -- so the gauge never shows more heat than it has
                from = math.ceil(y0 + (f - t0) / (t1 - t0) * (y1 - y0))
                to = y1
            end
        else
            if f >= t1 then
                from, to = y0, y1
            elseif f > t0 then
                from = y0
                to = math.floor(y0 + (f - t0) / (t1 - t0) * (y1 - y0))
            end
        end
        if from and to and to >= from then
            ---@diagnostic disable-next-line: param-type-mismatch
            Graphics.CSurface.GL_DrawRect(
                U.REACTOR_X + U.ARC_X + x, U.REACTOR_Y + U.ARC_Y + from,
                1, to - from + 1, col)
        end
    end
end

-- Stability oscillograph in the CRT: a connected trace, 100% at the top of the
-- window and 0% at the bottom, so a healthy core draws a flat high line and any
-- wobble shows as a dip.
local function osc_color(bad)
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
    if broken then
        -- dead core: flatline, so the scope still reads as an instrument
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_DrawRect(U.REACTOR_X + U.CRT_X, U.REACTOR_Y + mid,
            U.CRT_W, 1, Graphics.GL_Color(0.75, 0.18, 0.14, 1))
        return
    end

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
        -- keep the pen inside the glass even at full instability
        local y = clamp(mid - math.floor(v * amp + 0.5),
                        U.CRT_Y + 1, U.CRT_Y + U.CRT_H - 2)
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

-- A toggle ships as two Button objects in the same slot: "<key>_n" is the plain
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

-- palette for a key: grey when it cannot be used, blue while hovered, else white
local function render_reactor_box(systemBox)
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
    local ability = get_installed_ability(shipManager)

    -- no Extra Heatsinks: the panel loses its control row, and only the frame and
    -- header label drop by COMPACT_SHIFT -- the gauges below do not move at all
    local shift = 0
    local P = PRIM

    local reactorSys = systemBox.pSystem
    local canActivate = not broken and reactorSys and not reactorSys:CompletelyDestroyed()
    local tbl = systemBox.table

    tbl.abilityIcon = ability

    -- 1. panel chrome, with the unlit heat ring already in it
    Graphics.CSurface.GL_RenderPrimitive(hasHsAug and P.base or baseCompactPrim)

    -- 2. status ladder: OFFLINE STALL NOMINAL HEATING WARNING DANGER GOODBYE
    -- the label follows the heat zone; fission and stability can push it up a
    -- step.  idle = rod shut, so nothing is being produced at all.
    local statusKey
    if broken or (reactorSys and reactorSys:CompletelyDestroyed()) then
        statusKey = "goodbye"                       -- gone
    elseif zone.id >= 6 then
        statusKey = "goodbye"                       -- meltdown zone: unrecoverable
    elseif controlRod <= 0 and fission < 10 * MIN_FISSION then
        -- rods in and the core is dead: offline reads first, whatever the heat
        -- (only goodbye outranks it)
        statusKey = "offline"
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
    else
        statusKey = "stall"                         -- blue zone, still reacting
    end
    -- danger and beyond turn the scope into the orange alarm screen
    local hazard = statusKey == "danger" or statusKey == "goodbye"
    Graphics.CSurface.GL_RenderPrimitive(hasHsAug and P.status[statusKey] or P.statusC[statusKey])

    -- 3. heat arc, swept to the current heat
    local arcZone = string.lower(zone.name)
    if arcZone == "off" or not P.arc[arcZone] then arcZone = "stall" end
    -- the gauge keeps reading after the reactor dies: the core still holds
    -- heat, and a dead panel with no needle at all is unreadable
    local arcFrac = heatArcFraction(heat)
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
    -- The bar is scaled to this plant's own ceiling, not to a fixed 24: at the
    -- top upgrade level nominal output alone is 32, and a fixed scale clipped
    -- the bar while the tooltip still read "/32" -- the glitch she saw.
    local powerSegments = math.max(24, (state.nominalOutput or 0) * 1.5)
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
    Graphics.CSurface.GL_RenderPrimitive(
        hasReactorAug(shipManager, AUG_AETHER) > 0 and P.rodFillAether or P.rodFill)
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

    -- 9. fission dial: the screen goes orange once heat or fission is past the
    -- safe limit (same rule the previous UI used), then the needle on top
    local fissionDanger = fission >= FISSION_DANGER
        or (heat >= WARNING_LIMIT and fission > 10 * MIN_FISSION)
    if fissionDanger then
        Graphics.CSurface.GL_RenderPrimitive(P.fissionHazard)
    end
    local fissionRatio = 0
    if fission and fission > 0 then
        fissionRatio = clamp(
            math.log(fission / MIN_FISSION, 10) / math.log(MAX_FISSION / MIN_FISSION, 10), 0, 1)
    end
    Graphics.CSurface.GL_PushMatrix()
    Graphics.CSurface.GL_Translate(U.REACTOR_X + U.NEEDLE_X, U.REACTOR_Y + U.NEEDLE_Y, 0)
    Graphics.CSurface.GL_Rotate(90 + fissionRatio * 180, 0, 0, 1)
    Graphics.CSurface.GL_DrawRect(-1, 0, 2, 9, Graphics.GL_Color(0, 0, 0, 1))
    Graphics.CSurface.GL_PopMatrix()

    -- 10. buttons: the engine draws off/on/select2 from bActive/bHover, so each
    -- one is just told whether it is usable and then rendered
    local scram = state.scram or false
    local b

    local tip

    b = pick_btn(tbl, "btnAuto", autoMode)
    if b then
        b.bActive = canActivate and not scram
        b:OnRender()
        if b.bHover then
            tip = Hyperspace.Text:GetText("tooltip_lily_aux_reactor_btn_auto")
        end
    end

    b = pick_btn(tbl, "btnScram", false)
    if b then
        b.bActive = canActivate and not scram
        b:OnRender()
        if b.bHover then
            tip = Hyperspace.Text:GetText("tooltip_lily_aux_reactor_btn_scram")
        end
    end

    local cables = getCables(shipManager)
    -- the cables are frozen for the duration of a surge: unplugging the feed
    -- mid-discharge would dodge its ion penalty
    local surging = state.abilityActive == "surge"
    for i = 1, 4 do
        b = pick_btn(tbl, "cableBtn" .. i, cables[i])
        if b then
            b.bActive = canActivate and not scram and not surging
            b:OnRender()
            if b.bHover then
                tip = string.format(
                    Hyperspace.Text:GetText("tooltip_lily_aux_reactor_btn_cable"), i)
            end
        end
    end

    -- The key greys for the same reason the press would fail, and the tooltip
    -- says which one: "Ready" on a key that cannot be pressed is a lie the
    -- player has no way to argue with.
    local WHY_SLUG = {
        ["locked"] = "locked", ["cooldown"] = "cooldown",
        ["water low"] = "water", ["too cold"] = "cold",
        ["fission low"] = "fission", ["no output"] = "output",
        ["no cables"] = "cables", ["not critical"] = "critical",
        ["no missile"] = "missile",
    }

    local function why_text(why)
        local slug = WHY_SLUG[why] or "locked"
        if why and why:sub(1, 11) == "needs level" then slug = "level" end
        local key = "tooltip_lily_aux_reactor_why_" .. slug
        local text = Hyperspace.Text:GetText(key)
        if not text or text == "" or text == key then
            text = Hyperspace.Text:GetText("tooltip_lily_aux_reactor_why_locked")
        end
        if slug == "level" then text = string.format(text, NUKE_MIN_LEVEL) end
        return text
    end

    for _, icon in ipairs(ABILITY_KEYS) do
        local ab = tbl["abilityBtn_" .. icon .. "_n"]
        if ab then
            if icon == ability then
                -- greyed while the ability is on cooldown, none is fitted, or
                -- the gate itself would refuse the press
                local cd = (state.abilityCooldowns or {})[icon] or 0
                local gateOK, gateWhy = true, nil
                if canActivate and not scram and cd <= 0 and icon ~= "locked" then
                    gateOK, gateWhy = mods.lilyinno.auxreactor.abilityGate(icon, shipManager, state)
                end
                if icon == "locked" then gateOK, gateWhy = false, "locked" end
                ab.bActive = canActivate and not scram and cd <= 0 and gateOK
                ab:OnRender()
                -- meter under the key, the way cloaking draws its own: amber fills
                -- back up through a cooldown, cyan drains through a duration
                local ratio, col = nil, nil
                if state.abilityActive == icon then
                    col = Graphics.GL_Color(0.42, 0.92, 1.0, 0.95)
                    if icon == "water" then
                        ratio = 1     -- burns as long as the tank and the heat allow
                    else
                        ratio = clamp((state.abilityTimer or 0) / math.max(SURGE_DURATION, 1), 0, 1)
                    end
                elseif cd > 0 then
                    col = Graphics.GL_Color(0.95, 0.72, 0.28, 0.95)
                    ratio = clamp(1 - cd / math.max(AB_COOLDOWN[icon] or 1, 1), 0, 1)
                end
                if ratio then
                    -- panel rects are drawn in screen space (U.REACTOR_* offsets),
                    -- unlike the buttons, which carry their own origin
                    local mx = U.REACTOR_X + U.BTN_SPRITE_X + 1
                    local my = U.REACTOR_Y + U.BTN_Y[#U.BTN_Y] + U.BTN_H_TALL + 1
                    Graphics.CSurface.GL_DrawRect(mx, my, U.BTN_W, 3,
                        Graphics.GL_Color(0, 0, 0, 0.7))
                    Graphics.CSurface.GL_DrawRect(mx, my,
                        math.max(1, math.floor(U.BTN_W * ratio + 0.5)), 3, col)
                end
                if ab.bHover then
                    local status
                    if state.abilityActive == icon then
                        if icon == "water" then
                            status = Hyperspace.Text:GetText(
                                "tooltip_lily_aux_reactor_ability_tank")
                        else
                            status = string.format(Hyperspace.Text:GetText(
                                "tooltip_lily_aux_reactor_ability_active"),
                                math.ceil(state.abilityTimer or 0))
                        end
                    elseif cd > 0 then
                        status = string.format(Hyperspace.Text:GetText(
                            "tooltip_lily_aux_reactor_ability_cooldown"), math.ceil(cd))
                    elseif not gateOK then
                        status = why_text(gateWhy)
                    else
                        status = Hyperspace.Text:GetText(
                            "tooltip_lily_aux_reactor_ability_ready")
                    end
                    local nameKey = "tooltip_lily_aux_reactor_abname_" .. icon
                    local descKey = "tooltip_lily_aux_reactor_abdesc_" .. icon
                    local title = Hyperspace.Text:GetText(nameKey)
                    if not title or title == "" or title == nameKey then title = icon end
                    local desc = Hyperspace.Text:GetText(descKey)
                    if not desc or desc == descKey then desc = "" end
                    if icon == "surge" and desc ~= "" then
                        desc = string.format(desc, SURGE_DURATION)
                    end
                    -- Blocks, not a sentence: the name and its description,
                    -- then the cooldown -- the dial's number while the key is
                    -- idle, the live timer while it runs or cools -- and, only
                    -- when there is one, the reason it will not fire, set off
                    -- by a blank line so it reads as a separate message.
                    local function key(name, fallback)
                        local s = Hyperspace.Text:GetText(name)
                        if not s or s == "" or s == name then return fallback end
                        return s
                    end
                    local cost = AB_COOLDOWN[icon] or 0
                    local costLine
                    if cost <= 0 then
                        costLine = key("tooltip_lily_aux_reactor_ability_cd_none",
                            "Cooldown: none")
                    else
                        costLine = string.format(key(
                            "tooltip_lily_aux_reactor_ability_cd",
                            "Cooldown: %s s"), cost)
                    end
                    local active = state.abilityActive == icon
                    local lines = { title, "" }
                    if desc ~= "" then lines[#lines + 1] = desc end
                    if (active or cd > 0) and status and status ~= "" then
                        lines[#lines + 1] = status
                    else
                        lines[#lines + 1] = costLine
                        if not gateOK and status and status ~= "" then
                            lines[#lines + 1] = ""
                            lines[#lines + 1] = status
                        end
                    end
                    local fmt = key("tooltip_lily_aux_reactor_btn_ability", "%s")
                    tip = string.format(fmt, table.concat(lines, "\n"))
                end
            else
                ab.bActive = false
                ab.bHover = false
            end
        end
    end

    -- 11. hover tooltips for the gauges (a hovered button already set `tip`)
    if not tip and state._hsHover then
        local hsKey = "tip_hs_off"
        if not hasHsAug then
            hsKey = "tip_hs_aug"
        elseif state._hsHover == "connect" then
            hsKey = "tip_hs_on"
        end
        tip = Hyperspace.Text:GetText("tooltip_lily_aux_reactor_" .. hsKey)
    end
    if not tip then
        local mx, my = state._lastMouseX, state._lastMouseY
        if mx then
            for _, r in ipairs(TIP_RECTS) do
                local ry = r.y
                if r.header and not hasHsAug then ry = ry + U.COMPACT_SHIFT end
                if mx >= r.x and mx < r.x + r.w and my >= ry and my < ry + r.h then
                    tip = tip_text(r.key, state, zone, statusKey)
                    break
                end
            end
        end
    end
    if tip then
        Hyperspace.Mouse.bForceTooltip = true
        Hyperspace.Mouse.tooltip = tip
    end

    -- 12. heatsink row (full panel only): cut the loop, lit capsule when live
    if hasHsAug then
        -- keys exist only with the augment: the compact frame has no room for them
        local tbl = systemBox.table
        if not tbl.hsBtnConnect then
            tbl.hsBtnConnect = make_hs_button("connect", U.HS_HIT_CONNECT)
            tbl.hsBtnDisconnect = make_hs_button("disconnect", U.HS_HIT_DISCONNECT)
        end
        tbl.hsBtnConnect.bActive = not hsConnected
        tbl.hsBtnDisconnect.bActive = hsConnected
        if not tbl.hsBtnConnect.bActive then tbl.hsBtnConnect.bHover = false end
        if not tbl.hsBtnDisconnect.bActive then tbl.hsBtnDisconnect.bHover = false end
        tbl.hsBtnConnect:OnRender()
        tbl.hsBtnDisconnect:OnRender()

        -- resting copper, then the hot art clipped to the saturation build-up
        local cap = U.HS_CAPSULE
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_RenderPrimitive(P.hsCool)
        local satRatio = clamp((state.hsSaturation or 0) / HS_SATURATION, 0, 1)
        if satRatio > 0 then
            local fillW = math.floor(cap.w * satRatio + 0.5)
            ---@diagnostic disable-next-line: param-type-mismatch
            Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_SET, 1, 1)
            Graphics.CSurface.GL_ClearAll()
            Graphics.CSurface.GL_DrawRect(
                U.REACTOR_X + cap.x, U.REACTOR_Y + cap.y,
                fillW, cap.h, Graphics.GL_Color(1, 1, 1, 1))
            ---@diagnostic disable-next-line: param-type-mismatch
            Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_USE, 1, 1)
            Graphics.CSurface.GL_RenderPrimitive(P.hsBright)
            ---@diagnostic disable-next-line: param-type-mismatch
            Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_IGNORE, 1, 1)
        end
        -- loop state: two fat bars down the sides of the capsule only, so the
        -- colour reads without boxing the whole thing in
        local frame = hsConnected and Graphics.GL_Color(0.30, 0.95, 0.45, 0.85)
            or Graphics.GL_Color(0.95, 0.30, 0.22, 0.85)
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_DrawRect(U.REACTOR_X + cap.x - 3, U.REACTOR_Y + cap.y - 1,
            2, cap.h + 2, frame)
        Graphics.CSurface.GL_DrawRect(U.REACTOR_X + cap.x + cap.w + 1,
            U.REACTOR_Y + cap.y - 1, 2, cap.h + 2, frame)
    end

    mods.lilyinno.profiler.exit("react_render_sysbox")
end

script.on_render_event(Defines.RenderEvents.SYSTEM_BOX,
    function(systemBox, ignoreStatus) return Defines.Chain.CONTINUE end,
    render_reactor_box)

-- ============================================================
-- CONNECTED-SYSTEM INDICATORS
-- ============================================================

script.on_render_event(Defines.RenderEvents.SYSTEM_BOX,
    function(systemBox, ignoreStatus) return Defines.Chain.CONTINUE end,
    function(systemBox, ignoreStatus)
        mods.lilyinno.profiler.enter("react_render_indicators")
        local shipManager
        if systemBox and systemBox.pSystem and systemBox.pSystem._shipObj then
            shipManager = Hyperspace.ships(systemBox.pSystem._shipObj.iShipId)
        end

        if shipManager and mods.lilyinno.hasSystem(shipManager, SYS_REACTOR) then
            local state = _state(shipManager)
            if state.broken or (state.controlRod or 0) == 0 then
                mods.lilyinno.profiler.exit("react_render_indicators")
                return
            end
            local cables = getCables(shipManager)
            local sysId = systemBox.pSystem:GetRoomId()--:GetId()
            local cableNum = 0
            for i = 1, 4 do
                if cables[i] == sysId then
                    cableNum = i
                    break
                end
            end
            if cableNum > 0 then
                Graphics.CSurface.GL_RenderPrimitive(rcvIndicatorMain)
                Graphics.CSurface.GL_RenderPrimitive(rcvIndicator[cableNum])
            end
        end
        mods.lilyinno.profiler.exit("react_render_indicators")
    end)

-- ============================================================
-- MOUSE MOVE
-- ============================================================

local function reactor_mouse_move(systemBox, x, y)
    if not is_reactor_box(systemBox) then return Defines.Chain.CONTINUE end
    local shipManager = Hyperspace.ships.player
    if not shipManager then return Defines.Chain.CONTINUE end
    local state = _state(shipManager)

    local mx, my = x - U.REACTOR_X, y - U.REACTOR_Y
    local mby = my
    local hasHsAug = hasReactorAug(shipManager, AUG_HEATSINKS) > 0
    local tbl = systemBox.table

    -- only the live half of each toggle takes hover; the twin is left inert
    move_btn(pick_btn(tbl, "btnAuto", state.autoMode), 1, x, y)
    move_btn(pick_btn(tbl, "btnScram", false), 2, x, y)
    local cables = getCables(shipManager)
    for i = 1, 4 do
        move_btn(pick_btn(tbl, "cableBtn" .. i, cables[i]), 2 + i, x, y)
    end
    local ability = get_installed_ability(shipManager)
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

    -- heatsink keys are Button objects: MouseMove is what gives them a hover
    -- state, and bActive is what greys them when the press makes no sense
    local hsConn, hsDisc = tbl.hsBtnConnect, tbl.hsBtnDisconnect
    state._hsHover = nil
    if hsConn and hsDisc then
        hsConn:MouseMove(x - U.REACTOR_X - U.HS_HIT_CONNECT.x,
                         y - U.REACTOR_Y - U.HS_HIT_CONNECT.y, false)
        hsDisc:MouseMove(x - U.REACTOR_X - U.HS_HIT_DISCONNECT.x,
                         y - U.REACTOR_Y - U.HS_HIT_DISCONNECT.y, false)
        local connected = state.heatsinkConnected ~= false
        hsConn.bActive = hasHsAug and not connected
        hsDisc.bActive = hasHsAug and connected
        if not hsConn.bActive then hsConn.bHover = false end
        if not hsDisc.bActive then hsDisc.bHover = false end
        if hsConn.bHover then state._hsHover = "connect"
        elseif hsDisc.bHover then state._hsHover = "disconnect" end
    end

    state._lastMouseX = mx
    state._lastMouseY = mby

    if state.rodDragging then
        if mx >= U.HITBOX_ROD.x and mx <= U.HITBOX_ROD.x + U.HITBOX_ROD.w
           and mby >= U.HITBOX_ROD.y and mby <= U.HITBOX_ROD.y + U.HITBOX_ROD.h then
            state.rodTarget = clamp((U.NEEDLE_BASE_Y - mby) / U.NEEDLE_RANGE, 0, 1) * 100
        end
    end

    return Defines.Chain.CONTINUE
end

script.on_internal_event(Defines.InternalEvents.SYSTEM_BOX_MOUSE_MOVE, reactor_mouse_move)

-- ============================================================
-- MOUSE CLICK
-- ============================================================

local function reactor_click(systemBox, shift)
    if not is_reactor_box(systemBox) then return Defines.Chain.CONTINUE end
    local shipManager = Hyperspace.ships.player
    if not shipManager then return Defines.Chain.CONTINUE end
    local state = _state(shipManager)
    if state.broken then return Defines.Chain.CONTINUE end
    local tbl = systemBox.table

    local b = pick_btn(tbl, "btnAuto", state.autoMode)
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
        mods.lilyinno.auxreactor.cue("connect")
        return Defines.Chain.CONTINUE
    end

    if state._hsHover then
        -- cut or restore the heatsink loop; the cooling itself still needs the
        -- Extra Heatsinks augment and heat at or above nominal
        local hsKey = (state._hsHover == "connect") and "hsBtnConnect" or "hsBtnDisconnect"
        local hb = tbl[hsKey]
        if hb and hb.bHover and hb.bActive then
            state.heatsinkConnected = (state._hsHover == "connect")
            mods.lilyinno.auxreactor.cue("connect")
        end
        return Defines.Chain.CONTINUE
    end

    local cables = getCables(shipManager)
    for i = 1, 4 do
        local cb = pick_btn(tbl, "cableBtn" .. i, cables[i])
        if cb and cb.bHover and cb.bActive then
            state.cableSelectMode = i
            return Defines.Chain.CONTINUE
        end
    end

    local ability = get_installed_ability(shipManager)
    local abBtn = tbl["abilityBtn_" .. ability .. "_n"]
    if abBtn and abBtn.bHover and abBtn.bActive then
        mods.lilyinno.auxreactor.useAbility()
        return Defines.Chain.CONTINUE
    end

    local mx = state._lastMouseX or 0
    local my = state._lastMouseY or 0
    if mx >= U.HITBOX_ROD.x and mx <= U.HITBOX_ROD.x + U.HITBOX_ROD.w
       and my >= U.HITBOX_ROD.y and my <= U.HITBOX_ROD.y + U.HITBOX_ROD.h then
        state.autoMode = false
        state.rodTarget = clamp((U.NEEDLE_BASE_Y - my) / U.NEEDLE_RANGE, 0, 1) * 100
        state.rodDragging = true
    end
    return Defines.Chain.CONTINUE
end

script.on_internal_event(Defines.InternalEvents.SYSTEM_BOX_MOUSE_CLICK, reactor_click)

script.on_internal_event(Defines.InternalEvents.ON_MOUSE_L_BUTTON_UP, function(x, y)
    local shipManager = Hyperspace.ships.player
    if not shipManager then return end
    _state(shipManager).rodDragging = nil
end)

-- ============================================================
-- CABLE CONNECTION: right-click cancels + disconnects
-- ============================================================

script.on_internal_event(Defines.InternalEvents.ON_MOUSE_R_BUTTON_DOWN, function(x, y)
    local shipManager = Hyperspace.ships.player
    if not shipManager then return end
    local state = _state(shipManager)
    local mode = state.cableSelectMode
    if not mode then return end
    local cables = getCables(shipManager)
    if cables[mode] then
        cables[mode] = nil
        mods.lilyinno.auxreactor.cue("connect")
    end
    state.cableSelectMode = nil
end)

-- ============================================================
-- CABLE CONNECTION: mouse cursor swap
-- ============================================================

script.on_internal_event(Defines.InternalEvents.ON_TICK, function()
    oscPhase = oscPhase + time_increment() * 6.0
    local shipManager = Hyperspace.ships.player
    if shipManager and _state(shipManager).cableSelectMode then
        if not playerCursorRestore then
            playerCursorRestore = Hyperspace.Mouse.validPointer
            playerCursorRestoreInvalid = Hyperspace.Mouse.invalidPointer
        end
        Hyperspace.Mouse.validPointer = connectCursorValid
        Hyperspace.Mouse.invalidPointer = connectCursorInvalid
    elseif playerCursorRestore then
        Hyperspace.Mouse.validPointer = playerCursorRestore
        Hyperspace.Mouse.invalidPointer = playerCursorRestoreInvalid
        playerCursorRestore = nil
        playerCursorRestoreInvalid = nil
    end
end)

-- ============================================================
-- CABLE CONNECTION: crosshair render on valid system rooms
-- ============================================================

script.on_render_event(Defines.RenderEvents.MOUSE_CONTROL, function()
    local commandGui = Hyperspace.App.gui
    local shipManager = Hyperspace.ships.player
    if not shipManager then return end
    local state = _state(shipManager)
    if not state.cableSelectMode then return end
    if commandGui.event_pause or commandGui.menu_pause then return end

    local mousePos = Hyperspace.Mouse.position
    local mousePosLocal = convertMousePositionToPlayerShipPosition(mousePos)
    local roomAtMouse = get_room_at_location(shipManager, mousePosLocal, true)

    if roomAtMouse > -1 then
        local sys = shipManager:GetSystemInRoom(roomAtMouse)
        if sys and sys:GetId() ~= SYS_REACTOR and sys:GetNeedsPower() then
            Hyperspace.Mouse.valid = true
            local cApp = Hyperspace.Global.GetInstance():GetCApp()
            local playerPosition = cApp.gui.combatControl.playerShipPosition
            local roomc = shipManager:GetRoomCenter(roomAtMouse)
            Graphics.CSurface.GL_PushMatrix()
            Graphics.CSurface.GL_Translate(playerPosition.x, playerPosition.y, 0)
            Graphics.CSurface.GL_Translate(roomc.x, roomc.y, 0)
            Graphics.CSurface.GL_RenderPrimitive(connectCrosshair)
            Graphics.CSurface.GL_PopMatrix()
            return
        end
    end
    Hyperspace.Mouse.valid = false
end, function() end)

-- ============================================================
-- CABLE CONNECTION: left-click connects to system in room
-- ============================================================

script.on_internal_event(Defines.InternalEvents.ON_MOUSE_L_BUTTON_DOWN, function(x, y)
    local commandGui = Hyperspace.App.gui
    local shipManager = Hyperspace.ships.player
    if not shipManager then return Defines.Chain.CONTINUE end
    local state = _state(shipManager)
    local cableIndex = state.cableSelectMode
    if not cableIndex then return Defines.Chain.CONTINUE end
    -- a surge freezes the cable set until it ends (see ability_surge_end)
    if state.abilityActive == "surge" then
        state.cableSelectMode = nil
        return Defines.Chain.CONTINUE
    end
    if commandGui.event_pause or commandGui.menu_pause then return Defines.Chain.CONTINUE end

    local mousePos = Hyperspace.Mouse.position
    local mousePosLocal = convertMousePositionToPlayerShipPosition(mousePos)
    local roomAtMouse = get_room_at_location(shipManager, mousePosLocal, true)

    if roomAtMouse > -1 then
        local sys = shipManager:GetSystemInRoom(roomAtMouse)
        if sys and sys:GetId() ~= SYS_REACTOR and sys:GetNeedsPower() then
            local cables = getCables(shipManager)

            -- Prevent connecting multiple cables to the same system
            local alreadyConnected = false
            for i = 1, 4 do
                if i ~= cableIndex and cables[i] == sys:GetRoomId() then
                    alreadyConnected = true
                    break
                end
            end
            if alreadyConnected then
                return Defines.Chain.CONTINUE
            end

            cables[cableIndex] = sys:GetRoomId()
            mods.lilyinno.auxreactor.cue("connect")
            state.cableSelectMode = nil
        end
    end
    return Defines.Chain.CONTINUE
end)

-- ============================================================
-- POWER DISTRIBUTION
-- ============================================================

script.on_internal_event(Defines.InternalEvents.SET_BONUS_POWER, function(system, amount)
    local shipManager = Hyperspace.ships(system._shipObj.iShipId)
    if not shipManager then return Defines.Chain.CONTINUE, amount end
    if not mods.lilyinno.hasSystem(shipManager, SYS_REACTOR) then
        return Defines.Chain.CONTINUE, amount
    end

    if system:GetId() == SYS_REACTOR then
        return Defines.Chain.CONTINUE, amount
    end

    local state = _state(shipManager)
    local broken = state.broken or false
    if broken or (state.controlRod or 0) == 0 then
        return Defines.Chain.CONTINUE, amount
    end

    local cables = getCables(shipManager)
    local idealAllocation = state.idealAllocation or { 0, 0, 0, 0 }
    local cableIndex = 0
    for i = 1, 4 do
        if cables[i] == system:GetRoomId() then
            cableIndex = i
            break
        end
    end
    if cableIndex == 0 then
        return Defines.Chain.CONTINUE, amount
    end

    local ideal = idealAllocation[cableIndex] or 0
    if ideal <= 0 then
        return Defines.Chain.CONTINUE, amount
    end

    -- Cap at what the system can accept: max level minus already-assigned bonus minus ion locks
    local capacity = system.powerState.second - amount - system.iLockCount
    local delivered = math.max(0, math.min(ideal, capacity))
    -- surge: on top of the cable's share, still bounded by what the system can take
    if state.abilityActive == "surge" and (state.surgeCount or 0) > 0 then
        delivered = delivered + math.max(0, math.min(SURGE_POWER, capacity - delivered))
        -- what this system is actually getting this tick: the stat boosts are
        -- scaled by it, so overdriving a shield gets more than overdriving a
        -- system that only had room for one point
        state.surgeFeed = state.surgeFeed or {}
        state.surgeFeed[system:GetId()] = delivered
    end

    -- Accumulate actual output for water/heat consumption in SHIP_LOOP
    state.actualOutputThisFrame = (state.actualOutputThisFrame or 0) + delivered

    return Defines.Chain.CONTINUE, amount + delivered
end)

-- ============================================================
-- RADIATION
-- ============================================================

---@diagnostic disable-next-line: undefined-field
script.on_internal_event(Defines.InternalEvents.CALCULATE_STAT_PRE, function(crew, stat, def, amount, value)
    ---@cast crew Hyperspace.CrewMember
    if stat ~= Hyperspace.CrewStat.TRUE_HEAL_AMOUNT then return Defines.Chain.CONTINUE, amount, value end
    local rad = currentRadiationAmount[crew.currentShipId] or 0
    if rad > 0 then
        local radShip = Hyperspace.ships(crew.currentShipId)
        if radShip and hasReactorAug(radShip, AUG_CONTAINMENT) > 0 then
            rad = rad * 0.25                    -- containment protocols: 4x less
        end
    end
    if rad <= 0 then return Defines.Chain.CONTINUE, amount, value end
    if crew.iRoomId ~= reactorRoom[crew.currentShipId] then return Defines.Chain.CONTINUE, amount, value end
    if crew:IsDrone() then return Defines.Chain.CONTINUE, amount - math.floor(rad / 10), value end
    return Defines.Chain.CONTINUE, amount - math.floor(rad), value
end)

-- ============================================================
-- REINFORCED CASING (SYSTEM_ADD_DAMAGE)
-- ============================================================

script.on_internal_event(Defines.InternalEvents.SYSTEM_ADD_DAMAGE, function(sys, projectile, amount)
    if not sys then return Defines.Chain.CONTINUE, amount end
    if sys:GetId() ~= SYS_REACTOR then
        return Defines.Chain.CONTINUE, amount
    end
    local ship = Hyperspace.ships(sys._shipObj.iShipId)
    if not ship then return Defines.Chain.CONTINUE, amount end
    local hasCasing = hasReactorAug(ship, AUG_CASING) > 0
    if hasCasing then
        if math.random() < 0.3 then
            amount = 0                          -- outright resisted
        else
            amount = amount * 0.7               -- and the rest lands softer
        end
    end
    if amount > 0 then
        local state = _state(ship)
        local stabDrain = hasCasing and STABILITY_DAMAGE_DRAIN * 0.5 or STABILITY_DAMAGE_DRAIN
        state.stability = math.max(0, (state.stability or STABILITY_MAX) - stabDrain)
        state.controlRod = clamp((state.controlRod or 0) + (math.random() * 2 - 1) * HIT_ROD_JOSTLE, 0, 100)
        state.rodTarget = clamp((state.rodTarget or 0) + (math.random() * 2 - 1) * HIT_ROD_TARGET_JUMP, 0, 100)
        state.heat = clamp((state.heat or 0) + (math.random() < 0.5 and HIT_HEAT_SPIKE or -HIT_HEAT_SPIKE), 0, MAX_HEAT_SOFT)
        state.water = math.max(0, (state.water or 0) - HIT_WATER_LOSS)
        state.rodJitter = HIT_PID_JITTER_TIME
    end
    return Defines.Chain.CONTINUE, amount
end)

-- ============================================================
-- SHIP DAMAGE (mild reactor disturbance)
-- ============================================================

script.on_internal_event(Defines.InternalEvents.DAMAGE_AREA, function(ship, projectile, location, damage, forceHit, shipFriendlyFire)
    if shipFriendlyFire then return Defines.Chain.CONTINUE, forceHit, shipFriendlyFire end
    local shipManager = Hyperspace.ships(ship.iShipId)
        if not shipManager or not mods.lilyinno.hasSystem(shipManager, SYS_REACTOR) then return Defines.Chain.CONTINUE,
        forceHit, shipFriendlyFire end
    local state = _state(shipManager)
    if state.broken then return Defines.Chain.CONTINUE, forceHit, shipFriendlyFire end
    local reactor = shipManager:GetSystem(SYS_REACTOR)
    if not reactor then return Defines.Chain.CONTINUE, forceHit, shipFriendlyFire end
    state.stability = math.max(0, (state.stability or STABILITY_MAX) - STABILITY_SHIPHIT_DRAIN)
    local roomId = ship.ship:GetSelectedRoomId(location.x, location.y, true)
    if roomId ~= reactor.roomId then
        state.controlRod = clamp((state.controlRod or 0) + (math.random() * 2 - 1) * SHIP_HIT_ROD_JOSTLE, 0, 100)
        state.rodJitter = math.max(state.rodJitter or 0, SHIP_HIT_PID_JITTER)
    end
    return Defines.Chain.CONTINUE, forceHit, shipFriendlyFire
end)

-- ============================================================
-- SHIP_LOOP — Main simulation
-- ============================================================

local function reactor_ship_loop(shipManager)
    ---@cast shipManager Hyperspace.ShipManager
    if not mods.lilyinno.hasSystem(shipManager, SYS_REACTOR) then
        if shipManager.iShipId == 0 then
            Hyperspace.playerVariables.lily_aux_reactor = 0
        end
        reactorRoom[shipManager.iShipId] = -1
        return
    end

    mods.lilyinno.profiler.enter("react_ship_loop")

    -- an ejected core's blast is queued by the missile hit and fired here, once,
    -- outside the damage event (and before the broken branch can return)

    if not mods.lilyinno.checkVarsOK() then
        loadComplete[shipManager.iShipId] = false
    end

    ---@type Hyperspace.ShipSystem
    local reactor = shipManager:GetSystem(SYS_REACTOR)
    if not reactor then
        mods.lilyinno.profiler.exit("react_ship_loop")
        return
    end

    local dt = time_increment()
    currentRadiationAmount[shipManager.iShipId] = 0
    reactorRoom[shipManager.iShipId] = reactor.roomId

    local state = _state(shipManager)

    if not state.renderSlot then
        state.renderSlot, state.shouldFillSlot = computeReactorSlot(shipManager, reactor.roomId)
        if state.shouldFillSlot then
            local room = shipManager.ship.vRoomList[reactor.roomId]
            if room then
                room:FillSlot(state.renderSlot, false)
                room:FillSlot(state.renderSlot, true)
            end
        end
    end

    local pwr = reactor:GetEffectivePower()--reactor.powerState.first
    local maxPwr = reactor.powerState.second
    local health = reactor.healthState.first
    local maxHealth = reactor.healthState.second
    local level = reactor.healthState.second

    local suffix = shipManager.iShipId == 0 and "0" or "1"

    -- ===== LOAD STATE =====
    if mods.lilyinno.checkVarsOK() and not loadComplete[shipManager.iShipId] then
        local v = Hyperspace.playerVariables["mods_lilyinno_auxreactor_broken_" .. suffix]
        if v and v > 0 then state.broken = true end
        local hv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_heat_" .. suffix]
        if hv and hv > 0 then state.heat = hv - 1 end
        local wv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_water_" .. suffix]
        if wv and wv > 0 then state.water = wv - 1 end
        local fv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_fission_" .. suffix]
        if fv and fv > 0 then state.fission = fv - 1 end
        local pv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_rod_" .. suffix]
        if pv and pv > 0 then state.controlRod = pv - 1 end
        local rv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_rodtarget_" .. suffix]
        if rv and rv > 0 then state.rodTarget = rv - 1 end
        local av = Hyperspace.playerVariables["mods_lilyinno_auxreactor_auto_" .. suffix]
        if av and av > 0 then state.autoMode = av == 2 end
        local sv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_hssat_" .. suffix]
        if sv and sv > 0 then state.hsSaturation = sv - 1 end
        local stv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_stab_" .. suffix]
        if stv and stv > 0 then
            state.stability = stv - 1
            if state.stability <= 0 then state.destabilized = true end
        end
        local hcv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_hsconn_" .. suffix]
        if hcv then state.heatsinkConnected = (hcv == 2) end
        -- the key has no stored field any more: get_installed_ability() reads the
        -- player variable the storage menu writes
        local cables = getCables(shipManager)
        for i = 1, 4 do
            local cv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_cable" .. i .. "_" .. suffix]
            if cv and cv > 1 then
                cables[i] = cv - 2
                -- if not shipManager:GetSystem(cv - 2) then
                --     cables[i] = nil
                -- end
            end
        end
        loadComplete[shipManager.iShipId] = true
    end

    -- Read local state after load
    local isBroken = state.broken or false
    local water = state.water or 0
    local fission = state.fission or 0
    local heat = state.heat or 0

    if shipManager.iShipId == 0 then
        Hyperspace.playerVariables.lily_aux_reactor = level
    end

    -- ===== BROKEN STATE =====
    -- Decay window for a dead core: criticality is clamped into this band, so
    -- these two numbers ARE the "how fast does a dead core go inert" dial.
    -- k=0.95 -> e-fold 19.5 s (~90 s to 1% fission); k=0.99 -> 100 s.
    -- (defined here, not at the top: the file is already at the 200-local limit
    -- for the main chunk and will not compile with another top-level local)
    local BROKEN_K_MIN, BROKEN_K_MAX = 0.50, 0.95
    if isBroken then
        local rodTarget = state.rodTarget or 0
        local current = state.controlRod or 0
        local err = rodTarget - current
        local maxSpd = 10
        local drift = clamp(err, -maxSpd * dt, maxSpd * dt)
        state.controlRod = clamp(current + drift, 0, 100)
        state.rodSpeed = drift / math.max(dt, 0.001)


        -- ===== VOID / HEAT BONUSES =====
        local voidBonus, heatBonus = crit_terms(state, hasReactorAug(shipManager, AUG_AETHER) > 0)
        -- ===== CRITICALITY =====
        local criticality = K_BASE + K_ROD * (((state.controlRod or 0) + 0.25 * (100 - (state.controlRod or 100))) / 100) * (1 + voidBonus + heatBonus) +
        (state.rodSpeed or 0) * -ROD_SPEED_COEFF
        criticality = clamp(criticality, BROKEN_K_MIN, BROKEN_K_MAX)

        -- ===== FISSION =====
        fission = fission * criticality ^ (FISSION_RATE * dt)
        fission = clamp(fission, MIN_FISSION, MAX_FISSION_REAL)

        -- DECAY HEAT: a dead core keeps making heat from what is left in it, and
        -- only the (degraded, BROKEN_COOLING_RATE) loop takes energy back out.
        -- += decayHeat, -= cooling.  While decay heat is above the cooling curve
        -- the core climbs; once the chain decays under it, it cools on its own.
        local decayHeat = fission * HEAT_PER_FISSION
        local brokenCooling = BROKEN_COOLING_RATE
            * (PASSIVE_COOLING_RATE * (heat > NOMINAL_LIMIT and (pwr + 1) or 1))
            * (heat ^ COOLING_EXPONENT)
        heat = clamp(heat + (decayHeat - brokenCooling) * dt, 0, MAX_HEAT_SOFT)

        if water > 0 and heat > STALL_TEMP then
            local boiloffAmount = WATER_BOILOFF_RATE * ((heat - STALL_TEMP) / (MELTDOWN_TEMP - STALL_TEMP)) * dt
            boiloffAmount = math.min(boiloffAmount, water * 0.3 * dt)
            boiloffAmount = math.min(boiloffAmount, 5.0 * dt)
            if boiloffAmount > 0 then
                water = math.max(0, water - boiloffAmount)
                heat = heat - boiloffAmount * 2.0
            end
        end

        if health >= maxHealth then
            -- a rebuilt core starts from cold: clear the loop locals too, or the
            -- physics below writes the old heat/fission straight back
            state.broken = false
            state.nuked = nil
            water, heat, fission = 0, 0, 0
            state.water = 0
            state.heat = 0
            state.fission = 0
            state.controlRod = 0
            state.rodTarget = 0
            state.stability = STABILITY_MAX
            state.destabilized = nil
            state.scram = false
            state.scramHold = nil
            state.pumpStalled = nil
        else
            if heat > STALL_TEMP then
                local activity = (fission / FISSION_DANGER) ^ 0.5 * (1 - (health / maxHealth))
                currentRadiationAmount[shipManager.iShipId] = activity * RADIATION_CREW_DMG
            end
            -- coolant inventory survives the scram: no pump while broken, so the
            -- only way it goes is boiloff (which dumps heat the whole time)
            state.water = water
            state.fission = fission
            state.heat = heat
            state.heatRate = state.prevHeat and (heat - state.prevHeat) / math.max(dt, 0.001) or 0
            state.prevHeat = heat
            state.output = 0
            state.potentialOutput = 0
            state.idealAllocation = { 0, 0, 0, 0 }
            if mods.lilyinno.checkVarsOK() and loadComplete[shipManager.iShipId] then
                mods.lilyinno.auxreactor.saveState(shipManager, suffix)
            end
            mods.lilyinno.profiler.exit("react_ship_loop")
            return
        end
    end

    -- ===== ABILITIES: cooldowns and the continuous ones =====
    -- (called through the module table: this loop sits above the ability block)
    -- The continuous abilities return this tick's heat and water: `heat`/`water`
    -- were captured from state at the top of the tick and are written back at the
    -- bottom, so an ability that edits state.heat directly would be overwritten a
    -- few lines later by the untouched local.  Water dump is exactly that case.
    heat, water = mods.lilyinno.auxreactor.updateAbilities(shipManager, state, dt, heat, water)
    -- sound bed, alarms and the effects that repeat while an ability is held
    mods.lilyinno.auxreactor.updateFx(shipManager, state, dt, heat, fission)
    if pendingNuke then
        local pn = pendingNuke
        pn.t = (pn.t or 0) + dt
        -- ---- how close is the warhead to where it was aimed ----
        -- Not steering: a shot's miss is an accuracy-versus-evasion roll, not a
        -- bad heading, so the answer is the blueprint's accuracyMod (set to 100,
        -- always hits).  This only measures the gap, to know when to fire.
        local shot = pn.shot
        if shot and not shot.dead then
            pcall(function()
                local pos = shot.position
                local dx, dy = pn.to.x - pos.x, pn.to.y - pos.y
                pn.dist = math.sqrt(dx * dx + dy * dy)
            end)
        end
        -- The blast is ours to fire.  The impact hooks have never raised for a
        -- projectile spawned outside a weapon, so waiting for one means a dud;
        -- arriving inside a hull's width, or running out of patience, is the
        -- trigger.  Detonating through DamageArea also means the warhead is not
        -- stopped by a Zoltan bubble the way a physical impact would be.
        local arrived = (pn.dist or 1e9) < 26
        if arrived or pn.t > NUKE_FLIGHT_MAX then
            if shot then pcall(function() shot.dead = true end) end
            pendingBlast = { heat = pn.heat, fission = pn.fission, room = pn.room, maxed = pn.maxed }
            pendingNuke = nil
            mods.lilyinno.auxreactor.nukeShots = {}
            mods.lilyinno.auxreactor.nukeMark = nil
            mods.lilyinno.auxreactor.nukeTrace(arrived and "detonating on arrival"
                or "detonating on the timer")
        end
    end
    if pendingBlast and shipManager.iShipId == 0 then
        local blast = pendingBlast
        pendingBlast = nil
        local enemyShip = Hyperspace.ships.enemy
        if enemyShip then
            pcall(function() Hyperspace.Sounds:PlaySoundMix("explosionNuke", -1, false) end)
            triggerExplosion(enemyShip, blast.fission, blast.heat, blast.room, blast.maxed)
        end
    end

    -- ===== CORE STABILITY: degradation, recovery & events =====
    local stability = state.stability or STABILITY_MAX
    local rodSpeedAbs = math.abs(state.rodSpeed or 0)
    local aetherStabMult = (hasReactorAug(shipManager, AUG_AETHER) > 0) and 0.5 or 1
    if heat > NOMINAL_LIMIT then
        stability = stability - STABILITY_HEAT_DRAIN * aetherStabMult * (heat - NOMINAL_LIMIT) / (MELTDOWN_TEMP - NOMINAL_LIMIT) * dt
    end
    if fission > FISSION_DANGER then
        stability = stability - STABILITY_FISSION_DRAIN * aetherStabMult * (fission / FISSION_DANGER - 1) * dt
    end
    if rodSpeedAbs > STABILITY_ROD_SHOCK_THRESH then
        stability = stability - STABILITY_ROD_SHOCK_DRAIN * aetherStabMult * (rodSpeedAbs - STABILITY_ROD_SHOCK_THRESH) * dt
    end
    -- A healthy green core holds its stability: no drift either way.  Only
    -- colder-than-green runs heal, and a shut-down reactor heals fastest.
    if heat < HEATING_LIMIT and rodSpeedAbs < STABILITY_ROD_SHOCK_THRESH then
        local rate = STABILITY_RECOVER_RATE
        if (state.controlRod or 0) <= 0 then rate = STABILITY_RECOVER_OFFLINE end
        stability = stability + rate * dt
    end
    stability = clamp(stability, 0, STABILITY_MAX)
    state.stability = stability
    -- 0 = rock steady, 1 = the core is shaking itself apart right now
    local instab = 1 - stability / STABILITY_MAX

    -- Oscillograph history for the CRT: one sample per U.OSCR_SAMPLE seconds,
    -- newest at index 1.  Kept Lua-side (not in the ship userdata) because the
    -- render hook reads it and it never needs to survive a save.
    local hist = stabHist[shipManager.iShipId]
    if not hist then
        hist = {}
        for i = 1, U.OSCR_N do hist[i] = STABILITY_MAX end
        stabHist[shipManager.iShipId] = hist
        state.stabClock = 0
    end
    state.stabClock = (state.stabClock or 0) + dt
    if state.stabClock >= U.OSCR_SAMPLE then
        state.stabClock = 0
        for i = U.OSCR_N, 2, -1 do hist[i] = hist[i - 1] end
        hist[1] = stability
    end

    local destabilized = state.destabilized or false
    if stability <= 0 then
        state.destabilized = true
        destabilized = true
    end

    -- Instability events
    if stability < STABILITY_EVENT_THRESH then
        state.instabTimer = (state.instabTimer or STABILITY_EVENT_MIN_T) - dt
        if state.instabTimer <= 0 then
            state.instabTimer = STABILITY_EVENT_MIN_T + math.random() * (STABILITY_EVENT_MAX_T - STABILITY_EVENT_MIN_T)
            local roll = math.random(4)
            if roll == 1 then
                heat = clamp(heat + 100 + math.random() * 100, 0, MAX_HEAT_SOFT)
            elseif roll == 2 then
                state.outputDip = 4
            elseif roll == 3 then
                currentRadiationAmount[shipManager.iShipId] = (currentRadiationAmount[shipManager.iShipId] or 0) + 8
            else
                state.rodTarget = clamp((state.rodTarget or 0) + (math.random() * 2 - 1) * 25, 0, 100)
            end
        end
    end

    -- ===== WATER =====
    local waterBeforePump = water

    if not state.pumpStalled then
        local pumpDelta = pwr * dt * WATER_PUMP_RATE
        if stability < STABILITY_OUTPUT_THRESH then
            pumpDelta = pumpDelta * (STABILITY_OUTPUT_FLOOR + (1 - STABILITY_OUTPUT_FLOOR) * stability / STABILITY_OUTPUT_THRESH)
        end
        water = clamp(water + pumpDelta, 0, MAX_WATER)

        if waterBeforePump <= 0 and pumpDelta > 0 and heat > WARNING_LIMIT then
            local dmg = Hyperspace.Damage()
            dmg.iDamage = 0
            dmg.iSystemDamage = 2
            dmg.iPersDamage = 2
            shipManager:DamageArea(shipManager:GetRoomCenter(reactor.roomId), dmg, true)
            water = 0
            state.pumpStalled = PUMP_STALL_DURATION
        end
    else
        state.pumpStalled = state.pumpStalled - dt
        if state.pumpStalled <= 0 then state.pumpStalled = nil end
    end

    if water > 0 and heat > STALL_TEMP then
        local boiloffAmount = WATER_BOILOFF_RATE * ((heat - STALL_TEMP) / (MELTDOWN_TEMP - STALL_TEMP)) * dt
        boiloffAmount = math.min(boiloffAmount, water * 0.3 * dt)
        boiloffAmount = math.min(boiloffAmount, 5.0 * dt)
        if boiloffAmount > 0 then
            water = math.max(0, water - boiloffAmount)
            heat = heat - boiloffAmount * 2.0
        end
    end

    -- ===== ROD MOVEMENT: SCRAM drives, otherwise the PID tracks rodTarget =====
    local autoMode = state.autoMode or false
    local rodTarget = state.rodTarget or 0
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

    -- ===== VOID / HEAT BONUSES =====
    local aether = hasReactorAug(shipManager, AUG_AETHER) > 0
    local voidBonus, heatBonus = crit_terms(state, aether)

    -- ===== AUTO MODE: heat -> desired fission -> desired crit -> desired rod =====
    if autoMode and not isBroken and not state.scram then
        local hError = HEAT_AUTO_SETPOINT - heat
        --local desiredFission = clamp(fission + hError * 1, 10 * MIN_FISSION, FISSION_DANGER)
        local desiredFission = clamp((1 / HEAT_PER_FISSION) * (getTotalCooling(shipManager, clamp(heat, NOMINAL_TEMP, NOMINAL_LIMIT)) + math.min(2 * pwr, maxHealth * POWER_PER_LEVEL) * HEAT_PER_POWER_UNIT + hError * FISSION_GAINS_AUTO.kp), 10 * MIN_FISSION, 0.5 * FISSION_DANGER)
        --local targetCrit = (desiredFission / math.max(fission, MIN_FISSION)) ^ (1 / math.max(FISSION_RATE * dt, 0.001))
        local fissionFactor = math.log(desiredFission / fission, 10)
        local prevFissionFactor = state.prevFissionFactor and state.prevFissionFactor or fissionFactor

        local jitterMult = 1
        if state.rodJitter and state.rodJitter > 0 then
            jitterMult = 2 + math.random() * 3
            state.rodJitter = state.rodJitter - dt
        end

        local targetCrit = 10 ^ (CRIT_GAINS_AUTO.kp * jitterMult * fissionFactor - CRIT_GAINS_AUTO.kd * (fissionFactor - prevFissionFactor) * dt)

        state.prevFissionFactor = fissionFactor
        targetCrit = clamp(targetCrit, 0.8, 1.25)

        local bonus = math.max(1 + voidBonus + heatBonus, 0.01)
        local targetRodNorm = (targetCrit - K_BASE) / (K_ROD * bonus)
        state.rodTarget = clamp(targetRodNorm * 100, 10, 90)
        -- a rattled core makes the auto loop hunt: the commanded rod starts
        -- wandering, which then shows up as rod-shock drain and heat swings
        if instab > 0.05 then
            state.rodTarget = clamp(state.rodTarget
                + (math.random() * 2 - 1) * instab * STABILITY_AUTO_JITTER, 0, 100)
        end
    end

    -- ===== CRITICALITY =====
    local _, _, rodTerm, speedTerm = crit_terms(state, aether)
    local criticality = K_BASE + rodTerm + speedTerm
    local fluctuAmount = FLUCTUATION_AMOUNT
    if stability < STABILITY_NOISE_THRESH then
        fluctuAmount = fluctuAmount * (1 + (STABILITY_FLUCT_MULT - 1) * (STABILITY_NOISE_THRESH - stability) / STABILITY_NOISE_THRESH)
    end
    local rawNoise = (math.random() * 2 - 1) * fluctuAmount
    state.noise = state.noise and (state.noise * FLUCTUATION_SMOOTH + rawNoise * (1 - FLUCTUATION_SMOOTH)) or rawNoise
    criticality = criticality + state.noise
    criticality = math.max(criticality, 0.0001)

    -- ===== FISSION =====
    fission = fission *  criticality ^ (FISSION_RATE * dt)
    fission = clamp(fission, MIN_FISSION, MAX_FISSION_REAL)

    -- ===== HEAT =====
    -- Slow organic heat fluctuation (per-run random drifting sines)
    if not state.heatNoiseWaves then
        local waves = {}
        for i = 1, HEAT_FLUCT_WAVES_N do
            waves[i] = {
                period    = HEAT_FLUCT_MIN_PERIOD + math.random() * (HEAT_FLUCT_MAX_PERIOD - HEAT_FLUCT_MIN_PERIOD),
                amp       = 0.03 + math.random() * 0.05,
                phase     = math.random() * 2 * math.pi,
                ampLFO    = HEAT_FLUCT_MIN_LFO + math.random() * (HEAT_FLUCT_MAX_LFO - HEAT_FLUCT_MIN_LFO),
                ampLFOp   = math.random() * 2 * math.pi,
                phaseLFO  = HEAT_FLUCT_MIN_LFO + math.random() * (HEAT_FLUCT_MAX_LFO - HEAT_FLUCT_MIN_LFO),
                phaseLFOp = math.random() * 2 * math.pi,
            }
        end
        state.heatNoiseWaves = waves
    end
    state.heatNoiseT = (state.heatNoiseT or 0) + dt
    local ht = state.heatNoiseT
    local heatNoise, ampSum = 0, 0
    for _, w in ipairs(state.heatNoiseWaves) do
        local curAmp = w.amp * (0.5 + 0.5 * math.sin((2 * math.pi / w.ampLFO) * ht + w.ampLFOp))
        local curPhase = w.phase + 0.5 * math.sin((2 * math.pi / w.phaseLFO) * ht + w.phaseLFOp)
        heatNoise = heatNoise + curAmp * math.sin((2 * math.pi / w.period) * ht + curPhase)
        ampSum = ampSum + curAmp
    end
    heatNoise = heatNoise / math.max(ampSum, 0.001) * HEAT_FLUCT_AMPLITUDE

    local heatFromFission = fission * HEAT_PER_FISSION * dt
    heatFromFission = heatFromFission * (1 + heatNoise * (1 + 2 * instab))

    local heatFissionMult = 1.0
    -- if heat > 60 then
    --     if heat < 65 then
    --         heatFissionMult = 1.0 + 0.10 * (heat - 60) / 5
    --     else
    --         heatFissionMult = 1.10 + math.min(0.10, 0.10 * (heat - 65) / 15)
    --     end
    -- end
    heatFromFission = heatFromFission * heatFissionMult
    local cooling = getTotalCooling(shipManager, heat) * dt
    updateHeatsink(shipManager, heat, dt)

    local cables = getCables(shipManager)
    local cableCount = 0
    for i = 1, 4 do if cables[i] then cableCount = cableCount + 1 end end

    local hasCoolRunning = hasReactorAug(shipManager, AUG_COOLRUNNING) > 0
    local zoneMult = getPowerZoneMultiplier(heat, hasCoolRunning)
    local potentialOutput = maxPwr * POWER_PER_LEVEL * zoneMult

    -- Water cap: 1 water segment = 2 power segments (24 water × 2 = 48 max power)
    potentialOutput = math.min(potentialOutput, water * 0.48)

    -- stability costs output continuously: a steady core runs at full rating, a
    -- shaking one bleeds up to STABILITY_OUTPUT_LOSS of it
    potentialOutput = potentialOutput
        * (1 - STABILITY_OUTPUT_LOSS * (1 - clamp(stability / STABILITY_MAX, 0, 1)))

    -- ===== POWER DISTRIBUTION: split potential output evenly across connected cables =====
    local idealAllocation = { 0, 0, 0, 0 }
    local actualOutput = 0
    if cableCount > 0 then
        local basePerCable = math.floor(potentialOutput / cableCount)
        local remainder = potentialOutput - basePerCable * cableCount
        for i = 1, 4 do
            if cables[i] then
                idealAllocation[i] = basePerCable + (remainder > 0 and 1 or 0)
                if remainder > 0 then remainder = remainder - 1 end
            end
        end

        -- Actual output: capped by what systems can receive (computed in SET_BONUS_POWER)
        actualOutput = math.max(0, (state.actualOutputThisFrame or 0) - (state.outputDip or 0))
        state.actualOutputThisFrame = 0
        state.outputDip = nil
    end

    -- Water/heat consumed proportional to actual delivered power
    local consumedHeat = actualOutput * (HEAT_PER_POWER_UNIT / 1) * dt
    heat = heat + heatFromFission - cooling - consumedHeat
    if destabilized then
        heat = heat + STABILITY_RUNAWAY_RATE * (0.5 + 0.5 * heat / MAX_HEAT_SOFT) * dt
    end
    heat = clamp(heat, 0, MAX_HEAT_SOFT)
    if destabilized and heat < STABILITY_RUNAWAY_EXIT_T and stability >= 1 then
        state.destabilized = nil
    end
    water = clamp(water - actualOutput * WATER_PER_POWER_UNIT * dt, 0, MAX_WATER)

    -- What the pump is actually moving, as a share of its full-power rate.
    -- Power drives it; a full tank caps it at the plant's own consumption rate,
    -- because surplus water past the brim has nowhere to go.  This is the figure
    -- the pump layer's pitch reads (sound scales with throughput, not with the
    -- dial).
    local pumpCap = math.max(maxPwr, 1) * WATER_PUMP_RATE
    local pumpNow = state.pumpStalled and 0 or pwr * WATER_PUMP_RATE
    if water >= MAX_WATER - 0.5 then
        pumpNow = math.min(pumpNow, actualOutput * WATER_PER_POWER_UNIT)
    end
    state.pumpShare = clamp(pumpNow / math.max(pumpCap, 1e-6), 0, 1)
    -- nominal output at this upgrade level: the reference the mains layer reads
    state.nominalOutput = maxPwr * POWER_PER_LEVEL

    state.water = water
    state.fission = fission
    state.heat = heat
    -- Core temperature ramp, K/s: the aether rod's damping term reads this.  It
    -- has to be written HERE, with the heat, because at the top of a tick
    -- state.heat and state.prevHeat hold the same value - sampling there gives 0
    -- forever and the damper does nothing at all.  Written at the end it is the
    -- ramp over the last tick, i.e. one dt (~0.06 s) of lag.
    state.heatRate = state.prevHeat and (heat - state.prevHeat) / math.max(dt, 0.001) or 0
    state.prevHeat = heat
    state.output = math.floor(actualOutput)
    state.potentialOutput = math.floor(potentialOutput)
    state.idealAllocation = idealAllocation

    -- ===== DAMAGE EFFECTS =====
    if health < maxHealth then
        local activity = ((fission / FISSION_DANGER) ^ 0.5) * (1 - (health / maxHealth))
        if activity > 0.05 then
            currentRadiationAmount[shipManager.iShipId] = activity * RADIATION_CREW_DMG
            if not state.broken then
                reactor:PartialDamage(100 * activity * dt * SELF_DEGRADE_RATE)
            end
        end
    else
        currentRadiationAmount[shipManager.iShipId] = 0
    end

    -- Fire: danger zone (700+)
    if heat >= DANGER_LIMIT then
        local fireIntensity = ((heat - WARNING_LIMIT) / (MELTDOWN_TEMP - WARNING_LIMIT))^2
        if fireIntensity * dt * OVERHEAT_FIRE_RATE > math.random() then
            shipManager:StartFire(reactor.roomId)
        end
    end

    -- Damage: meltdown zone (1400+)
    if heat >= MELTDOWN_TEMP then
        local intensity = 1 + ((heat - MELTDOWN_TEMP) / 300)^2
        reactor:PartialDamage(50 * intensity * dt * OVERHEAT_DEGRADE_RATE)
    end

    -- ===== MELTDOWN CHECK =====
    -- the nuke destroys the core by hand; that is not a meltdown and must not
    -- detonate what is left of it on the player's own ship
    if health <= 0 and not state.nuked then
        state.broken = true
        state.controlRod = 0
        state.rodTarget = 0
        state.stability = STABILITY_MAX
        state.destabilized = nil
        if heat > EXPLOSION_THRESHOLD then
            triggerExplosion(shipManager, fission, heat, reactor.roomId)
        end
    end

    -- ===== SAVE STATE =====
    if mods.lilyinno.checkVarsOK() and loadComplete[shipManager.iShipId] then
        mods.lilyinno.auxreactor.saveState(shipManager, suffix)
    end

    mods.lilyinno.profiler.exit("react_ship_loop")
end

script.on_internal_event(Defines.InternalEvents.SHIP_LOOP, reactor_ship_loop)

-- ============================================================
-- EXPLOSION ANIMATION RENDER
-- ============================================================

script.on_render_event(Defines.RenderEvents.SHIP, function() end, function(ship)
    local commandGui = Hyperspace.App.gui
    local finished = nil
    for key, value in pairs(reactAnimations) do
        local anim = value.anim
        if anim and ship.iShipId == value.id then
            Graphics.CSurface.GL_PushMatrix()
            anim:OnRender(1, Graphics.GL_Color(1, 1, 1, 1), false)
            if not (commandGui.bPaused or commandGui.event_pause or commandGui.menu_pause) then
                anim:Update()
            end
            if anim:Done() then
                -- collect, then remove: table.remove inside pairs skips the next
                -- entry, and one finished burst would strand its neighbour
                finished = finished or {}
                finished[#finished + 1] = key
            end
            Graphics.CSurface.GL_PopMatrix()
        end
    end
    if finished then
        for i = #finished, 1, -1 do
            table.remove(reactAnimations, finished[i])
        end
    end
end)

-- ============================================================
-- ROOM GRAPHICS RENDER (below crew)
-- ============================================================

script.on_render_event(Defines.RenderEvents.SHIP_BREACHES, function() end, function(ship)
    local shipManager = Hyperspace.ships(ship.iShipId)
    if not shipManager then return end
    if not mods.lilyinno.hasSystem(shipManager, SYS_REACTOR) then return end

    local state = _state(shipManager)
    local renderSlot = state.renderSlot
    if not renderSlot then return end

    local reactor = shipManager:GetSystem(SYS_REACTOR)
    if not reactor then return end

    local roomId = reactor.roomId
    local shipGraph = Hyperspace.ShipGraph.GetShipInfo(ship.iShipId)
    local roomShape = shipGraph:GetRoomShape(roomId)
    local tilesWide = roomShape.w / 35

    local col = renderSlot % tilesWide
    local row = math.floor(renderSlot / tilesWide)
    local slotCenterX = roomShape.x + col * 35 + 17.5
    local slotCenterY = roomShape.y + row * 35 + 17.5

    local heat = state.heat or 0
    local broken = state.broken or false
    local zone = getHeatZone(heat)

    local stability = state.stability or STABILITY_MAX
    local mainImage
    if broken then
        mainImage = roomBroken
    elseif zone.id == 5 or zone.id == 6 or state.fission > 10 * FISSION_DANGER or stability < STABILITY_DANGER_THRESH or state.destabilized then
        mainImage = roomDanger
    elseif zone.id == 4 or state.fission > FISSION_DANGER or stability < STABILITY_WARN_THRESH then
        mainImage = roomThreatened
    elseif zone.id == 0 or zone.id == 1 or state.fission < 10 * MIN_FISSION then
        mainImage = roomDormant
    else
        mainImage = roomPerfect
    end

    local radAmount = currentRadiationAmount[ship.iShipId] or 0
    if radAmount > 0 and #roomRadhazard > 0 then
        Graphics.CSurface.GL_PushMatrix()
        Graphics.CSurface.GL_Translate(slotCenterX, slotCenterY, 0)
        local idx = clamp(math.ceil((4 * radAmount / RADIATION_CREW_DMG)), 1, 4)
        Graphics.CSurface.GL_RenderPrimitive(roomRadhazard[idx])
        Graphics.CSurface.GL_PopMatrix()
    end

    if mainImage then
        Graphics.CSurface.GL_PushMatrix()
        Graphics.CSurface.GL_Translate(slotCenterX, slotCenterY, 0)
        Graphics.CSurface.GL_RenderPrimitive(mainImage)
        Graphics.CSurface.GL_PopMatrix()
    end
end)

-- ============================================================
-- CONSTRUCT_SHIP_SYSTEM
-- ============================================================

script.on_internal_event(Defines.InternalEvents.CONSTRUCT_SHIP_SYSTEM, function(system)
    if system and system:GetId() == SYS_REACTOR then
        system.bBoostable = false
    end
end)

-- ============================================================
-- JUMP_ARRIVE
-- ============================================================

script.on_internal_event(Defines.InternalEvents.JUMP_ARRIVE, function(shipManager)
    if shipManager and shipManager.iShipId == 0 then

    end
end)

-- ============================================================
-- PUBLIC API
-- ============================================================

--- Save reactor state to playerVariables for persistence across save/load
--- @param shipManager Hyperspace.ShipManager
--- @param suffix string "0" or "1"
function mods.lilyinno.auxreactor.saveState(shipManager, suffix)
    if not mods.lilyinno.checkVarsOK() then return end
    local state = _state(shipManager)
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_broken_" .. suffix] = (state.broken and 1 or 2)
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_heat_" .. suffix] = math.floor(state.heat or 0) + 1
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_water_" .. suffix] = math.floor(state.water or 0) + 1
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_fission_" .. suffix] = math.floor(state.fission or 0) + 1
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_rod_" .. suffix] = math.floor(state.controlRod or 0) + 1
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_rodtarget_" .. suffix] = math.floor(state.rodTarget or 0) + 1
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_auto_" .. suffix] = (state.autoMode and 2 or 1)
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_hssat_" .. suffix] = math.floor(state.hsSaturation or 0) + 1
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_stab_" .. suffix] = math.floor(state.stability or STABILITY_MAX) + 1
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_hsconn_" .. suffix] =
        (state.heatsinkConnected == false) and 1 or 2
    -- the installed ability is a player variable the storage menu owns; do not
    -- mirror it here, or a temporarily unavailable ability (nuke below level 5)
    -- would be silently un-installed by the next save tick
    local cables = getCables(shipManager)
    for i = 1, 4 do
        Hyperspace.playerVariables["mods_lilyinno_auxreactor_cable" .. i .. "_" .. suffix] =
            cables[i] and (cables[i] + 2) or 1
    end
end

function mods.lilyinno.auxreactor.setMode(mode)
    local shipManager = Hyperspace.ships.player
    if not shipManager then return end
    local reactor = shipManager:GetSystem(SYS_REACTOR)
    if not reactor then return end
    local state = _state(shipManager)
    if state.broken then return end
    local rod = clamp(mode, 0, 100)
    state.controlRod = rod
    state.rodTarget = rod
end

-- ============================================================
-- ABILITIES
-- ============================================================

--- Abilities live on the panel key.  Each has a cooldown, a gate and either an
--- instant effect or a per-tick state in `state.abilityActive`.
--- @param name string
--- @return number cooldown seconds left
function mods.lilyinno.auxreactor.abilityCooldown(name)
    local shipManager = Hyperspace.ships.player
    if not shipManager then return 0 end
    local cd = _state(shipManager).abilityCooldowns
    return (cd and cd[name]) or 0
end

--- Can the loaded ability fire right now?  Returns ok, reason.
--- @return boolean, string?
local function ability_gate(name, shipManager, state)
    local heat = state.heat or 0
    local water = state.water or 0
    local fission = state.fission or 0
    local zone = getHeatZone(heat)
    if state.broken then return false, "locked" end
    if (state.abilityCooldowns or {})[name] and state.abilityCooldowns[name] > 0 then
        return false, "cooldown"
    end

    if name == "water" then
        if water < MAX_WATER * WATER_DUMP_FLOOR then return false, "water low" end
        if zone.id < 3 then return false, "too cold" end
    elseif name == "rad" then
        if fission < FISSION_DANGER * VENT_MIN_FISSION then return false, "fission low" end
    elseif name == "surge" then
        if (state.output or 0) <= 0 then return false, "no output" end
        local cables = getCables(shipManager)
        local n = 0
        for i = 1, 4 do if cables[i] then n = n + 1 end end
        if n == 0 then return false, "no cables" end
    elseif name == "nuke" then
        local reactor = shipManager:GetSystem(SYS_REACTOR)
        -- ejecting the core is only possible from a fully upgraded reactor: the
        -- hull of the panel and the warhead itself need the level-5 housing
        if not reactor or (reactor.powerState.second or 0) < NUKE_MIN_LEVEL then
            return false, "needs level " .. NUKE_MIN_LEVEL
        end
        if (shipManager:GetMissileCount() or 0) < NUKE_MISSILES then
            return false, "no missile"
        end
        -- an aether-eaten core keeps its housing intact past the point where a
        -- normal one would be scrap: with the rod fitted the shot is available
        -- from a cold, nominal reactor too (and hits at full strength, see
        -- triggerExplosion)
        if hasReactorAug(shipManager, AUG_AETHER) > 0 then return true end
        if fission < FISSION_DANGER * NUKE_MIN_FISSION and heat < WARNING_LIMIT then
            return false, "not critical"
        end
    end
    return true
end

-- the panel runs above this block, so the check is reached through the module
-- table: the key greys for the same reasons the press would fail
mods.lilyinno.auxreactor.abilityGate = ability_gate

--- Radiation vent: a blue AoE burst around the reactor that hurts crew (enemy
--- boarders included), never rooms, and dumps heat and fission.
local function ability_rad_burst(shipManager, state)
    local fission = state.fission or 0
    local heat = state.heat or 0
    local reactor = shipManager:GetSystem(SYS_REACTOR)
    if not reactor then return end
    local roomId = reactor.roomId

    -- Fission spans 0.01x to 100x of the danger limit, so the dose is read off a
    -- log ladder: 4 persDamage in the reactor room at exactly 1x (60 HP of a
    -- 100 HP crewman), 2 in the ring around it, 1 one deck further out.  Below
    -- 1x it falls away and above 1x it climbs; the floor is 1, because a
    -- persDamage under 1 is nothing at all -- the game spends it in 15 HP steps.
    local lox = clamp(math.log(clamp(fission, FISSION_DANGER * 0.01, FISSION_DANGER * 100) / FISSION_DANGER) / math.log(10), -2.0, 2.0)
    local crewDmg = clamp(math.floor(4.0 * (10 ^ (0.35 * lox)) + 0.5), 1, 15)
    local ion = 0
    if fission >= 4 * FISSION_DANGER then
        ion = clamp(math.floor(2.0 * (10 ^ (0.35 * lox)) + 0.5), 1, 6)
    end

    local hit = { [roomId] = true }
    local dmg = Hyperspace.Damage()
    dmg.iDamage = 0
    dmg.iSystemDamage = 0
    dmg.iPersDamage = crewDmg
    dmg.iIonDamage = ion
    dmg.fireChance = 0
    dmg.iStun = 6
    shipManager:DamageArea(shipManager:GetRoomCenter(roomId), dmg, true)

    local ring1 = get_adjacent_rooms(shipManager.iShipId, roomId, true)
    for adjRoomId, _ in pairs(ring1) do
        hit[adjRoomId] = true
        dmg = Hyperspace.Damage()
        dmg.iDamage = 0
        dmg.iSystemDamage = 0
        dmg.iPersDamage = math.max(1, math.floor(crewDmg * 0.6 + 0.5))
        dmg.iIonDamage = ion
        dmg.iStun = 4
        shipManager:DamageArea(shipManager:GetRoomCenter(adjRoomId), dmg, true)
    end
    for adjRoomId, _ in pairs(ring1) do
        local ring2 = get_adjacent_rooms(shipManager.iShipId, adjRoomId, true)
        for r2id, _ in pairs(ring2) do
            if not hit[r2id] then
                hit[r2id] = true
                dmg = Hyperspace.Damage()
                dmg.iDamage = 0
                dmg.iSystemDamage = 0
                dmg.iPersDamage = math.max(1, math.floor(crewDmg * 0.3 + 0.5))
                dmg.iIonDamage = ion
                shipManager:DamageArea(shipManager:GetRoomCenter(r2id), dmg, true)
            end
        end
    end

    -- the blue burst, not the orange one: orange is the meltdown, and the vent
    -- must not read as "the reactor just blew up"
    mods.lilyinno.auxreactor.spawnAnim("lily_aux_reactor_vent", shipManager, roomId)
    mods.lilyinno.auxreactor.cue("vent")

    state.heat = math.max(0, heat * (1 - VENT_HEAT_SHED))
    state.fission = math.max(MIN_FISSION, fission * (1 - VENT_FISSION_CUT))
end

--- Nuke: eject the core as a live missile at the enemy ship.  The shot carries
--- this reactor's heat/fission and detonates with the meltdown AoE wherever it
--- lands; the reactor itself is spent - broken, one level lighter and reset.
local function ability_nuke(shipManager, state)
    local fission = state.fission or 0
    local heat = state.heat or 0
    local maxed = hasReactorAug(shipManager, AUG_AETHER) > 0
    local reactor = shipManager:GetSystem(SYS_REACTOR)
    local enemy = Hyperspace.ships.enemy
    if not (reactor and enemy and enemy.ship) then return end
    local rooms = enemy.ship.vRoomList
    if not rooms then return end
    local roomCount = rooms:size()
    if roomCount <= 0 then return end

    local from = shipManager:GetRoomCenter(reactor.roomId)
    -- SWIG vectors are 0-based: randomise in [0, size-1]
    local roomId = rooms[math.random(roomCount) - 1].iRoomId
    local to = enemy:GetRoomCenter(roomId)
    local bp = Hyperspace.Blueprints:GetWeaponBlueprint("LILY_AUX_REACTOR_NUKE")
    local space = Hyperspace.App.world.space

    if bp and space then
        -- Lua 5.4 dropped math.atan2; atan(y, x) is the same function
        local heading = math.atan(to.y - from.y, to.x - from.x)
        local shot = space:CreateMissile(bp, from, 0, shipManager.iShipId, to, 1, heading)
        if shot then
            -- the warhead carries its payload: the numbers are stored against the
            -- projectile's id (and its id is branded into hitSolidSound, which is
            -- a plain writable string, so the impact hook can recognise the shot
            -- even if the id lookup ever comes up empty).  The launch sound is
            -- played here too: a projectile created outside a weapon never runs
            -- the weapon's fire path.
            pcall(function()
                local key = shot.selfId or "no-id"
                local mark = "lily-nuke/" .. tostring(key)
                local payload = {
                    heat = heat, fission = fission, room = roomId, maxed = maxed
                }
                mods.lilyinno.auxreactor.nukeShots = mods.lilyinno.auxreactor.nukeShots or {}
                -- filed under both handles: the id if the engine gave us one,
                -- and the brand, so a nil id cannot lose the payload
                mods.lilyinno.auxreactor.nukeShots[key] = payload
                mods.lilyinno.auxreactor.nukeShots[mark] = payload
                mods.lilyinno.auxreactor.nukeMark = mark
                shot.hitSolidSound = mark
                -- accuracy is a roll against the target's evasion: +100 on the
                -- live projectile's custom damage is what makes the warhead
                -- land every time (a blueprint value is not enough -- a shot
                -- spawned outside a weapon can still miss)
                pcall(function()
                    local cd = shot.extend.customDamage
                    cd.accuracyMod = cd.accuracyMod + 100
                end)
                mods.lilyinno.auxreactor.nukeTraceN = 0
                mods.lilyinno.auxreactor.nukeTrace("fired id=" .. tostring(key)
                    .. " room=" .. tostring(roomId))
                Hyperspace.Sounds:PlaySoundMix("nukeMissileLaunch", -1, false)
            end)
            pendingNuke = { heat = heat, fission = fission, room = roomId, t = 0, maxed = maxed,
                            shot = shot, to = to }
        else
            -- the spawn was refused: land the warhead anyway rather than swallow it
            pendingBlast = { heat = heat, fission = fission, room = roomId, maxed = maxed }
        end
    else
        pendingBlast = { heat = heat, fission = fission, room = roomId, maxed = maxed }
    end

    -- the core is out of the housing, so the housing is scrap: no level is
    -- spent and nothing explodes here -- the shot went with the missile.  The
    -- panel reads destroyed (hp zero) and supplies nothing until a crew member
    -- has repaired it, at which point it comes back cold, as a new reactor does.
    mods.lilyinno.auxreactor.cue("scram")
    -- suppress the meltdown branch for this tick: heat is about to be zeroed,
    -- but the tick's own locals still hold the old value and would fire the
    -- meltdown burst on the player's ship a few lines later.  The flags go in
    -- before the system is damaged, so the mod's own damage hooks short-circuit.
    state.nuked = true
    state.broken = true
    if reactor then
        -- healthState/powerState are pair views the other lily mods already write
        -- (fiber liner, bracers), so this is the same operation the damage system
        -- performs, minus a PartialDamage call from inside a UI event
        pcall(function()
            reactor.healthState.first = 0                 -- hp to zero
            reactor.powerState.first = 0                  -- and no output
            reactor.fDamage = reactor.fMaxDamage          -- the damage bar is full
        end)
    end
    state.controlRod = 0
    state.rodTarget = 0
    state.rodSpeed = 0
    state.heat = 0
    state.heatRate = 0
    state.fission = 0
    state.water = 0
    state.output = 0
    state.hsSaturation = 0
    state.stability = STABILITY_MAX
    state.destabilized = nil
    state.abilityActive = nil
    state.abilityTimer = nil
    state.scram = false
    state.scramHold = nil
    state.pumpStalled = nil
end

--- The ejected core detonates where its missile lands.  The blast is queued and
--- fired from the ship loop: calling DamageArea from inside a DAMAGE_AREA hook
--- re-enters the damage system mid-event.
--- Recognise our warhead among the shots landing on a ship and recover the
--- payload stored when it was fired.  Returns the payload (and consumes it) or
--- nil.  Written as a module function so the two impact events can share it.
function mods.lilyinno.auxreactor.nukeImpact(projectile)
    if not projectile then return nil end
    local out = nil
    pcall(function()
        local shots = mods.lilyinno.auxreactor.nukeShots
        if not shots then return end
        local id = projectile.selfId
        local mark = projectile.hitSolidSound
        local data = shots[id]
        if not data and mark then data = shots[mark] end
        if data then
            if id then shots[id] = nil end
            if mark then shots[mark] = nil end
            mods.lilyinno.auxreactor.nukeMark = nil
            out = data
        end
    end)
    return out
end

--- A capped trace of what the impact events actually carry.  The warhead has
--- been landing for one point of damage without a blast, so the interesting
--- question is whether the event fires at all and whether the id and the brand
--- survive to it; twelve lines of log answer both without flooding the file.
function mods.lilyinno.auxreactor.nukeTrace(msg)
    local n = mods.lilyinno.auxreactor.nukeTraceN or 0
    if n >= 12 then return end
    mods.lilyinno.auxreactor.nukeTraceN = n + 1
    print("[lily-aux] nuke: " .. msg)
end

-- DAMAGE_AREA (about to hit) and DAMAGE_AREA_HIT (hit) both carry the projectile;
-- whichever fires first takes the payload and the other finds the table empty.
script.on_internal_event(Defines.InternalEvents.DAMAGE_AREA,
    function(ship, projectile, location, damage, forceHit, shipFriendlyFire)
        if pendingNuke then
            local id, mark = "err", "err"
            pcall(function() id = tostring(projectile and projectile.selfId) end)
            pcall(function() mark = tostring(projectile and projectile.hitSolidSound) end)
            mods.lilyinno.auxreactor.nukeTrace(string.format(
                "AREA ship=%s id=%s mark=%s watch=%s",
                tostring(ship and ship.iShipId), id, mark,
                tostring(mods.lilyinno.auxreactor.nukeMark)))
        end
        if pendingNuke and ship and ship.iShipId == 1 then
            local data = mods.lilyinno.auxreactor.nukeImpact(projectile)
            if data then
                pendingBlast = data
                pendingNuke = nil
            end
        end
        return Defines.Chain.CONTINUE, forceHit, shipFriendlyFire
    end)

script.on_internal_event(Defines.InternalEvents.DAMAGE_AREA_HIT,
    function(ship, projectile, location, damage, shipFriendlyFire)
        if pendingNuke then
            local id, mark = "err", "err"
            pcall(function() id = tostring(projectile and projectile.selfId) end)
            pcall(function() mark = tostring(projectile and projectile.hitSolidSound) end)
            mods.lilyinno.auxreactor.nukeTrace(string.format(
                "HIT ship=%s id=%s mark=%s watch=%s",
                tostring(ship and ship.iShipId), id, mark,
                tostring(mods.lilyinno.auxreactor.nukeMark)))
        end
        if pendingNuke and ship and ship.iShipId == 1 then
            local data = mods.lilyinno.auxreactor.nukeImpact(projectile)
            if data then
                pendingBlast = data
                pendingNuke = nil
            end
        end
        return Defines.Chain.CONTINUE
    end)

--- Surge: shove extra power into every system a cable feeds, for a while, at the
--- cost of shaking the core loose.
local function ability_surge_start(shipManager, state)
    local cables = getCables(shipManager)
    local n = 0
    for i = 1, 4 do if cables[i] then n = n + 1 end end
    -- bonused systems, not raw power: the stat hooks below scale with this
    state.surgeCount = n
    state.abilityActive = "surge"
    state.abilityTimer = SURGE_DURATION
    state.surgeFeed = {}
    -- the cables are locked for the duration: no re-plugging the feed mid-surge
    state.cableSelectMode = nil
    mods.lilyinno.auxreactor.cue("surge")
    -- arcs at the reactor and at every room being overdriven: the discharge is
    -- visible on the receiving end, not just at the box doing it
    local reactor = shipManager:GetSystem(SYS_REACTOR)
    if reactor then
        mods.lilyinno.auxreactor.spawnAnim("lily_aux_reactor_arc", shipManager, reactor.roomId)
    end
    for i = 1, 4 do
        if cables[i] then
            mods.lilyinno.auxreactor.spawnAnim("lily_aux_reactor_arc", shipManager, cables[i])
        end
    end
end

--- One-shot cue at the reactor's own volume.  Falls back to the file's level if
--- the audio module is not loaded: a missing sound script must not silence the
--- machine's cues.
function mods.lilyinno.auxreactor.cue(suffix)
    -- The bed files are named lily_aux_<stem>; the one-shot cues are
    -- lily_aux_reactor_<cue>.  Passing the bare suffix logged "Sound name not
    -- found: lily_aux_rod" five times a second and played nothing.
    local audio = mods.lilyinno.auxreactorAudio
    if audio and audio.play then
        audio.play("reactor_" .. suffix, false)
    else
        Hyperspace.Sounds:PlaySoundMix("lily_aux_reactor_" .. suffix, -1, false)
    end
end

--- Ion lock of a given bar count that lasts a given total time.
--- The engine spends one five-second bar per ion point, so `bars` bars would
--- ordinarily run for 5 * bars seconds.  The discharge is meant to be a short,
--- sharp weight, so each bar is given `seconds / bars` and the lock comes off
--- after `seconds` in total -- two bars, five seconds, which the engine cannot
--- express on its own.
--- A table function, not a local: this chunk is at the 200-local ceiling.
function mods.lilyinno.auxreactor.ionLock(shipManager, roomId, bars, seconds)
    local systems = shipManager.vSystemList
    if not systems or roomId < 0 then return end
    for i = 0, systems:size() - 1 do
        local sys = systems[i]
        if sys and sys.roomId == roomId then
            sys:LockSystem(bars)
            -- The lock alone only stops a bar being *re-powered*: with the
            -- reactor feeding bonus power the system keeps running at full draw
            -- and the discharge reads as nothing.  Force the bars off for real,
            -- so the surge's exit costs two power where she can see it.
            local pulled = pcall(function() sys:ForceDecreasePower(bars) end)
            if not pulled then
                pcall(function()
                    sys.powerState.first = math.max(0, (sys.powerState.first or 0) - bars)
                end)
            end
            local timer = sys.lockTimer
            if timer and seconds then
                local per = seconds / (bars > 0 and bars or 1)
                local ok = pcall(function() timer:Start_Float(per) end)
                if not ok then pcall(function() timer:Start(per) end) end
                timer.currTime = 0
            end
            return
        end
    end
end

local function ability_surge_end(shipManager, state)
    -- The feed is cut: every system that was being overdriven takes the
    -- discharge.  Ion locks are room damage, so this hits the system even though
    -- the surge never added a point of real reactor power to it.
    local cables = getCables(shipManager)
    for i = 1, 4 do
        local roomId = cables[i]
        if roomId and roomId >= 0 then
            mods.lilyinno.auxreactor.ionLock(shipManager, roomId,
                SURGE_BOOST.ion, SURGE_ION_SECONDS)
        end
    end
    mods.lilyinno.auxreactor.cue("surge_down")
    state.surgeCount = nil
    state.surgeFeed = nil
    state.abilityActive = nil
    state.abilityTimer = nil
end

--- How many systems the surge is currently feeding (0 when it is not running).
local function surge_count(shipManager)
    local st = _state(shipManager)
    if st.abilityActive ~= "surge" then return 0 end
    return st.surgeCount or 0
end

--- Power this tick's surge actually delivered to `sysName`, 0 if it is not cabled
--- to the reactor or not being surged.
local function surge_feed(shipManager, sysName)
    local st = _state(shipManager)
    if st.abilityActive ~= "surge" then return 0 end
    local feed = st.surgeFeed
    if not feed then return 0 end
    local id = Hyperspace.ShipSystem.NameToSystemId(sysName)
    if not id then return 0 end
    return feed[id] or 0
end

-- weapon charge rate and shield recharge: same hook the backup battery's Surge
-- Overdrive uses, so the numbers are on the same scale
script.on_internal_event(Defines.InternalEvents.GET_AUGMENTATION_VALUE,
    function(shipManager, augment, value)
        if not shipManager or shipManager ~= Hyperspace.ships.player then
            return Defines.Chain.CONTINUE, value
        end
        if augment == "AUTO_COOLDOWN" then
            value = value + SURGE_BOOST.weapon * surge_feed(shipManager, "weapons")
        elseif augment == "SHIELD_RECHARGE" then
            value = value + SURGE_BOOST.shield * surge_feed(shipManager, "shields")
        end
        return Defines.Chain.CONTINUE, value
    end)

-- evasion: +1.5% per point of power the scheme is flooding into the engines
script.on_internal_event(Defines.InternalEvents.GET_DODGE_FACTOR,
    function(shipManager, value)
        if value <= 0 or not shipManager or shipManager ~= Hyperspace.ships.player then
            return Defines.Chain.CONTINUE, value
        end
        value = value + SURGE_BOOST.dodge * surge_feed(shipManager, "engines")
        return Defines.Chain.CONTINUE, value
    end)

-- ============================================================
-- AUDIO AND REPEATING EFFECTS
-- ============================================================

--- The effects that keep spawning while an ability runs, the rod servo, the
--- dry-loop warning, and the hand-off to the sound bed.
--- The bed itself lives in lily_aux_reactor_audio.lua: five continuous layers
--- on a 4 s cycle, and it owns everything about them (which rung, which
--- cadence, when the alarms fire).  What stays here is what needs the reactor's
--- own physics: the servo gates on rod speed, the dry loop gates on the tank,
--- and each of these is a one-shot on a cadence, so a paused game, a dead core
--- or a destroyed ship simply stops retriggering.
--- The rule all of it follows: the player should be able to forget the reactor
--- exists while it is healthy, and cannot while it is not.
function mods.lilyinno.auxreactor.updateFx(shipManager, state, dt, heat, fission)
    if not shipManager or shipManager.iShipId ~= 0 then return end
    local fx = state.fx
    if not fx then
        fx = {}
        state.fx = fx
    end

    local reactor = shipManager:GetSystem(SYS_REACTOR)
    local roomId = reactor and reactor.roomId or -1
    -- a broken or unpowered core is silent: the absence of the bed is itself the
    -- signal that the reactor has stopped
    local alive = reactor and not state.broken and (reactor.powerState.first or 0) > 0

    -- ---- the effects that run while an ability holds the core ----
    if state.abilityActive == "water" and alive then
        fx.steamT = (fx.steamT or 0) - dt
        if fx.steamT <= 0 then
            fx.steamT = 0.95
            mods.lilyinno.auxreactor.spawnAnim("lily_aux_reactor_steam", shipManager, roomId)
        end
    else
        fx.steamT = nil
    end

    if state.abilityActive == "surge" and alive then
        fx.arcT = (fx.arcT or 0) - dt
        if fx.arcT <= 0 then
            fx.arcT = 1.1
            mods.lilyinno.auxreactor.spawnAnim("lily_aux_reactor_arc", shipManager, roomId)
        end
    else
        fx.arcT = nil
    end

    if not alive then
        fx.rodT, fx.dryT = nil, nil
        if mods.lilyinno.auxreactorAudio then
            mods.lilyinno.auxreactorAudio.stop(state)
        end
        return
    end

    local zoneId = getHeatZone(heat or 0).id or 0

    -- ---- 1. the bed, the counters and the alarms ----
    -- (five layers on one 4 s cycle; the module owns the cadences and the mute)
    -- guarded: a missing sound script must cost the bed, not the ship loop
    local audio = mods.lilyinno.auxreactorAudio
    if audio then
        audio.update(state, dt, {
            pwr = reactor.powerState.first or 0,
            maxPwr = reactor.powerState.second or 0,
            output = state.output or 0,
            nominal = state.nominalOutput or 0,
            health = reactor.healthState.first or 0,
            maxHealth = reactor.healthState.second or 0,
            heat = heat or 0,
            zone = zoneId,
        })
    end

    -- ---- 2. rod drive servo ----
    local rodSpeed = math.abs(state.rodSpeed or 0)
    if rodSpeed > 6 then
        fx.rodT = (fx.rodT or 0.5) - dt
        if fx.rodT <= 0 then
            fx.rodT = rodSpeed > 25 and 0.65 or 1.2
            mods.lilyinno.auxreactor.cue("rod")
        end
    else
        fx.rodT = nil
    end

    -- ---- 3. coolant running dry: the one failure the panel does not announce ----
    if (state.water or 0) < MAX_WATER * 0.1 and zoneId >= 2 then
        fx.dryT = (fx.dryT or 0) - dt
        if fx.dryT <= 0 then
            fx.dryT = 3.4
            Hyperspace.Sounds:PlaySoundMix("airLoss", -1, false)
        end
    else
        fx.dryT = nil
    end
end

--- Per-tick upkeep for the continuous abilities.  Called from the ship loop with
--- the live heat/water of the tick and returns them adjusted, because the loop
--- writes state.heat/state.water from its own locals after this call.
local function update_abilities(shipManager, state, dt, heat, water)
    heat = heat or state.heat or 0
    water = water or state.water or 0
    local cds = state.abilityCooldowns
    if cds then
        for k, v in pairs(cds) do
            if v > 0 then cds[k] = math.max(0, v - dt) end
        end
    end

    local active = state.abilityActive
    if not active then return heat, water end

    if active == "water" then
        local energy = water
        local zone = getHeatZone(heat)
        local stopZone = state.abilityStopZone or 3
        if energy < MAX_WATER * WATER_DUMP_FLOOR or zone.id <= stopZone then
            state.abilityActive = nil
            return heat, water
        end
        local burn = math.min(energy, WATER_DUMP_RATE * dt)
        water = math.max(0, energy - burn)
        heat = math.max(0, heat - burn * WATER_DUMP_HEAT)
        -- mirror the running tally for the panel, which reads state directly
        state.water = water
        state.heat = heat
    elseif active == "surge" then
        state.abilityTimer = (state.abilityTimer or 0) - dt
        state.stability = math.max(0, (state.stability or STABILITY_MAX) - SURGE_STAB_COST * dt)
        if state.abilityTimer <= 0 then
            ability_surge_end(shipManager, state)
        end
    end
    return heat, water
end

mods.lilyinno.auxreactor.updateAbilities = update_abilities

--- Ability key: which ability is currently loaded into the panel.  The UI shows
--- it and the button is live, but the effects themselves are not part of this
--- pass -- register `mods.lilyinno.auxreactor.abilityEffects[name]` and the
--- button will call it.
--- @param name string "locked"|"rad"|"water"|"vent"|"surge"|"nuke"
function mods.lilyinno.auxreactor.setAbility(name)
    if not ABILITY_SET[name] then return false end
    local idx = nil
    for i, k in ipairs(ABILITY_BY_INDEX) do
        if k == name then idx = i break end
    end
    if not idx then
        Hyperspace.playerVariables[ABILITY_SELECT_VAR] = 0
        return true
    end
    -- debug/console path only: the menu writes this variable directly
    Hyperspace.playerVariables[ABILITY_SELECT_VAR] = idx
    return true
end

function mods.lilyinno.auxreactor.getAbility()
    return get_installed_ability(Hyperspace.ships.player)
end

--- Fire the loaded ability.  The panel button is the only caller; a no-op while
--- the key is locked or when no effect has been registered for it.
function mods.lilyinno.auxreactor.useAbility()
    local shipManager = Hyperspace.ships.player
    if not shipManager then return false end
    local state = _state(shipManager)
    if state.broken then return false end
    local name = get_installed_ability(shipManager)
    if name == "locked" then return false end
    if not ability_gate(name, shipManager, state) then return false end

    local cold = 0
    if name == "water" then
        -- water is a burn: it runs until the tank is low or the heat is back in
        -- the green (or yellow, if it was started from green)
        local zone = getHeatZone(state.heat or 0)
        state.abilityStopZone = (zone.id >= 4) and 3 or 2
        state.abilityActive = "water"
        mods.lilyinno.auxreactor.cue("water")
        -- first plume now; updateFx keeps feeding the room while the dump runs
        local reactor = shipManager:GetSystem(SYS_REACTOR)
        if reactor then
            mods.lilyinno.auxreactor.spawnAnim("lily_aux_reactor_steam", shipManager, reactor.roomId)
        end
    elseif name == "rad" then
        ability_rad_burst(shipManager, state)
        cold = AB_COOLDOWN.rad
    elseif name == "surge" then
        ability_surge_start(shipManager, state)
        cold = AB_COOLDOWN.surge
    elseif name == "nuke" then
        ability_nuke(shipManager, state)
        -- the warhead is a missile, not a magic bolt
        if (shipManager:GetMissileCount() or 0) >= NUKE_MISSILES then
            pcall(function() shipManager:ModifyMissileCount(-NUKE_MISSILES) end)
        end
        cold = AB_COOLDOWN.nuke
    end

    if name == "water" then cold = AB_COOLDOWN.water end
    if cold > 0 then
        state.abilityCooldowns = state.abilityCooldowns or {}
        state.abilityCooldowns[name] = cold
    end

    local hook = mods.lilyinno.auxreactor.abilityEffects
        and mods.lilyinno.auxreactor.abilityEffects[name]
    if hook then hook(shipManager, state) end
    return true
end

mods.lilyinno.auxreactor.abilityEffects = mods.lilyinno.auxreactor.abilityEffects or {}

function mods.lilyinno.auxreactor.connectCable(cableIndex, roomId)
    local shipManager = Hyperspace.ships.player
    if not shipManager then return end
    if roomId == SYS_REACTOR then return end
    local cables = getCables(shipManager)
    if cableIndex >= 1 and cableIndex <= 4 then
        cables[cableIndex] = roomId
    end
end

function mods.lilyinno.auxreactor.disconnectCable(cableIndex)
    local shipManager = Hyperspace.ships.player
    if not shipManager then return end
    local cables = getCables(shipManager)
    if cableIndex >= 1 and cableIndex <= 4 then
        cables[cableIndex] = nil
    end
end

function mods.lilyinno.auxreactor.getState()
    local shipManager = Hyperspace.ships.player
    if not shipManager then return {} end
    return _state(shipManager)
end

-- ============================================================
-- SYSTEM ICON
-- ============================================================

mods.multiverse.systemIcons[SYS_REACTOR] = mods.multiverse
    .register_system_icon("lily_aux_reactor")
