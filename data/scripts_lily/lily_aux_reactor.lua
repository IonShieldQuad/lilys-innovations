
-- Aux. Compact Reactor — refactored to match system conventions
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
local WATER_FEEDBACK_RANGE   = 2.0
local PUMP_STALL_DURATION    = 3.0

local MAX_FISSION            = 100
local HEAT_FISSION_FEEDBACK  = 0.06
local HEAT_FISSION_FEEDBACK_POW = 1.3
local DANGER_FISSION_BOOST   = 1.0

local HEAT_PER_FISSION       = 0.05
local PASSIVE_COOLING_RATE   = 0.04
local COOLING_EXPONENT       = 0.85
local WATER_PER_POWER_UNIT   = 0.25
local HEAT_PER_POWER_UNIT    = 0.95
local SHUTDOWN_COOLING_RATE  = 0.075

local STALL_TEMP        = 15
local HEATING_LIMIT     = 30
local NOMINAL_TEMP      = 50
local NOMINAL_LIMIT     = 60
local WARNING_LIMIT     = 75
local DANGER_LIMIT      = 90
local MELTDOWN_TEMP     = 90
local MAX_HEAT_SOFT     = 120

local POWER_PER_LEVEL  = 2

local KP                 = 0.8
local KI                 = 0.2
local KD                 = 0.05
local INTEGRAL_LIMIT     = 4
local MAX_FISSION_ACCEL  = 8

local RADIATION_CREW_DMG    = 60.0
local SELF_DEGRADE_RATE     = 1.0
local OVERHEAT_DEGRADE_RATE = 1.0
local OVERHEAT_FIRE_RATE    = 0.2
local BROKEN_COOLDOWN_RATE  = 0.8
local BROKEN_FISSION_DECAY  = 0.6
local EXPLOSION_THRESHOLD   = 50

local HS_COOLING_RATE   = 1.5
local HS_SATURATION     = 20
local HS_DRAIN_RATE     = 0.5

local AUG_COOLRUNNING    = "UPG_LILY_REACTOR_COOLRUNNING"
local AUG_EX_COOLRUNNING = "EX_LILY_REACTOR_COOLRUNNING"
local AUG_CASING         = "UPG_LILY_REACTOR_CASING"
local AUG_EX_CASING      = "EX_LILY_REACTOR_CASING"
local AUG_CONTAINMENT    = "UPG_LILY_REACTOR_CONTAINMENT"
local AUG_EX_CONTAINMENT = "EX_LILY_REACTOR_CONTAINMENT"
local AUG_HEATSINKS      = "UPG_LILY_REACTOR_HEATSINKS"
local AUG_EX_HEATSINKS   = "EX_LILY_REACTOR_HEATSINKS"

-- GUI global anchor 
local REACTOR_X = 36
local REACTOR_Y = -95

-- Image primitives 
local basePrim, heatBg, heatFill, waterBg, waterFill
local powerBg, powerFill, powerPotential
local fissionBg, fissionFill, fissionHazard
local hsOn, hsOff, hsDisabled
local statusOffline, statusStall, statusHeating, statusNominal, statusWarning, statusDanger, statusGoodbye
local arrowOn = {}
local arrowOff = {}

-- Explosion animation tracking
local reactAnimations = {}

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

-- Bar stencil rects (relative to global anchor)
local BAR_HEAT_X,  BAR_HEAT_Y,  BAR_HEAT_W,  BAR_HEAT_H  = 16, 15, 49, 16
local BAR_POWER_X, BAR_POWER_Y, BAR_POWER_W, BAR_POWER_H = 35, 30, 4, 72
local BAR_WATER_X, BAR_WATER_Y, BAR_WATER_W, BAR_WATER_H = 43, 30, 4, 72

-- Fission needle pivot (relative to global anchor)
local NEEDLE_X, NEEDLE_Y = 19.5, 34

-- Mode button hitboxes (relative to global anchor)
local HITBOX_SHUTDOWN  = { x = 10, y = 92, w = 20, h = 19 }
local HITBOX_ON        = { x = 10, y = 67, w = 20, h = 19 }
local HITBOX_OVERDRIVE = { x = 10, y = 42, w = 20, h = 19 }
local HITBOX_CABLE = {
    { x = 52, y = 88, w = 20, h = 12 },
    { x = 52, y = 70, w = 20, h = 12 },
    { x = 52, y = 52, w = 20, h = 12 },
    { x = 52, y = 34, w = 20, h = 12 },
}

local function setHitbox(btn, hb)
    btn.hitbox.x = hb.x
    btn.hitbox.y = hb.y
    btn.hitbox.w = hb.w
    btn.hitbox.h = hb.h
end

script.on_init(function(newGame)
    loadComplete[0] = false
    loadComplete[1] = false

    basePrim = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_base.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)

    heatBg = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_heatbar_off.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    heatFill = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_heatbar_on.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)

    waterBg = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_waterbar_off.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    waterFill = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_waterbar_on.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)

    powerBg = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_powerbar_off.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    powerFill = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_powerbar_on.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    powerPotential = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_powerbar_potential.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)

    fissionBg = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_fission_off.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    fissionFill = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_fission_on.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    fissionHazard = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_fission_hazard.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)

    hsOn = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_heatsink_on.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    hsOff = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_heatsink_off.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    hsDisabled = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_heatsink_disabled.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)

    statusOffline = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_status_offline.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    statusStall = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_status_stall.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    statusHeating = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_status_heating.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    statusNominal = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_status_nominal.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    statusWarning = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_status_warning.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    statusDanger = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_status_danger.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    statusGoodbye = Hyperspace.Resources:CreateImagePrimitiveString(
        "systemUI/lily_aux_reactor_status_goodbye.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)

    for i = 1, 4 do
        arrowOn[i] = Hyperspace.Resources:CreateImagePrimitiveString(
            "systemUI/lily_aux_reactor_arrow_" .. i .. "_on.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
        arrowOff[i] = Hyperspace.Resources:CreateImagePrimitiveString(
            "systemUI/lily_aux_reactor_arrow_" .. i .. "_off.png", REACTOR_X, REACTOR_Y, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
    end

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

local function spow(base, exp)
    if base >= 0 then return base ^ exp end
    local r = (-base) ^ exp
    return -r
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
    { name = "stall",    tMin = 0,   tMax = 15,  px = 16, w = 7 },
    { name = "heating",  tMin = 15,  tMax = 30,  px = 24, w = 7 },
    { name = "nominal",  tMin = 30,  tMax = 60,  px = 32, w = 11 },
    { name = "warning",  tMin = 60,  tMax = 75,  px = 44, w = 6 },
    { name = "danger",   tMin = 75,  tMax = 90,  px = 51, w = 6 },
    { name = "meltdown", tMin = 90,  tMax = 120, px = 58, w = 7 },
}

local function getPowerZoneMultiplier(heat, hasCoolRunning)
    if heat < STALL_TEMP then return 0 end
    if heat < HEATING_LIMIT then
        return (heat - STALL_TEMP) / (HEATING_LIMIT - STALL_TEMP)
    end
    if heat < NOMINAL_LIMIT then return 1.0 end
    if hasCoolRunning then return 1.0 end
    if heat < WARNING_LIMIT then
        return 1.0 + 0.5 * (heat - NOMINAL_LIMIT) / (WARNING_LIMIT - NOMINAL_LIMIT)
    end
    return 1.5
end

-- ============================================================
-- PID CONTROLLER
-- ============================================================

local function pid_update(setpoint, current, dt, integral, prevError, deadzone)
    local error = setpoint - current
    if deadzone and math.abs(error) < deadzone then
        error = 0
    end
    local integral2 = clamp(integral + error * dt, -INTEGRAL_LIMIT, INTEGRAL_LIMIT)
    local derivative = (error - (prevError or 0)) / (dt + 0.001)
    local output = KP * error + KI * integral + KD * derivative
    if output >= MAX_FISSION_ACCEL then
        integral = math.min(integral, integral2)
    elseif output <= -MAX_FISSION_ACCEL then
        integral = math.max(integral, integral2)
    else
        integral = integral2
    end
    return clamp(output, -MAX_FISSION_ACCEL, MAX_FISSION_ACCEL), integral, error
end

-- ============================================================
-- SETPOINT & COOLING
-- ============================================================

local function getSetpoint(mode, shipManager)
    if mode == 0 then
        return 0
    elseif mode == 2 then
        if hasReactorAug(shipManager, AUG_COOLRUNNING) > 0 then
            return 25
        end
        return (WARNING_LIMIT * 2 + NOMINAL_LIMIT) / 3
    else
        if hasReactorAug(shipManager, AUG_COOLRUNNING) > 0 then
            return NOMINAL_TEMP
        end
        return NOMINAL_TEMP
    end
end

local function isHeatsinkActive(mode, heat, shipManager)
    if hasReactorAug(shipManager, AUG_HEATSINKS) == 0 then return false end
    if mode == 2 and hasReactorAug(shipManager, AUG_COOLRUNNING) == 0 then
        return heat >= WARNING_LIMIT
    end
    return heat >= NOMINAL_LIMIT
end

local function getTotalCooling(shipManager, mode, heat)
    local heatFactor = heat ^ COOLING_EXPONENT
    local cooling = PASSIVE_COOLING_RATE * heatFactor
    if mode == 0 then
        cooling = SHUTDOWN_COOLING_RATE * heatFactor
    end
    if isHeatsinkActive(mode, heat, shipManager) then
        local sat = _state(shipManager).hsSaturation or 0
        cooling = cooling + HS_COOLING_RATE * (sat / HS_SATURATION)
    end
    return cooling
end

local function updateHeatsink(shipManager, mode, heat, dt)
    if hasReactorAug(shipManager, AUG_HEATSINKS) == 0 then
        _state(shipManager).hsSaturation = 0
        return
    end
    local sat = _state(shipManager).hsSaturation or 0
    if isHeatsinkActive(mode, heat, shipManager) then
        sat = clamp(sat + dt * (1 - sat / HS_SATURATION), 0, HS_SATURATION)
    else
        sat = clamp(sat - HS_DRAIN_RATE * dt * (sat / HS_SATURATION), 0, HS_SATURATION)
    end
    _state(shipManager).hsSaturation = sat
end

-- ============================================================
-- EXPLOSION
-- ============================================================

local function triggerExplosion(shipManager, heat, roomId)
    if not roomId or roomId < 0 then return end
    local hullDmg = math.min(8, 1 + math.floor(heat / 10))
    local sysDmg  = math.min(8, math.floor(heat / 15))
    local crewDmg = math.min(8, math.floor(heat / 15))

    -- Ring 0: reactor room, full all-damage
    local dmg = Hyperspace.Damage()
    dmg.iDamage = hullDmg
    dmg.iSystemDamage = sysDmg
    dmg.iPersDamage = crewDmg
    dmg.fireChance = 10
    dmg.iStun = 10
    shipManager:DamageArea(shipManager:GetRoomCenter(roomId), dmg, true)

    -- Spawn explosion animation at reactor room center
    local roomCenter = shipManager:GetRoomCenter(roomId)
    local anim = Hyperspace.Animations:GetAnimation("lily_aux_reactor_explosion")
    anim.position = Hyperspace.Pointf(roomCenter.x - 157.5, roomCenter.y - 157.5)
    anim:Start(false)
    table.insert(reactAnimations, { anim = anim, id = shipManager.iShipId })

    -- Ring 1: adjacent rooms, 50% system + crew, no hull
    local damagedRooms = { [roomId] = true }
    local ring1 = get_adjacent_rooms(shipManager.iShipId, roomId, true)
    for adjRoomId, _ in pairs(ring1) do
        damagedRooms[adjRoomId] = true
        dmg = Hyperspace.Damage()
        dmg.iDamage = 0
        dmg.iSystemDamage = math.ceil(sysDmg * 0.5)
        dmg.iPersDamage = math.ceil(crewDmg * 0.5)
        dmg.fireChance = 5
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
                dmg.fireChance = 1
                dmg.breachChance = 3
                shipManager:DamageArea(shipManager:GetRoomCenter(r2id), dmg, true)
            end
        end
    end

    Hyperspace.Sounds:PlaySoundMix("lily_aux_reactor_shockwave", -1, false)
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

            local score = y * tilesWide + x + n_walls * 100 + n_free * 1000 - n_doors * 10000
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
        local fission = state.fission or 0
        local modename = "Off"
        if state.mode == 0 then modename = "Shutdown"
        elseif state.mode == 1 then modename = "Online"
        elseif state.mode == 2 then
            if hasReactorAug(shipManager, AUG_COOLRUNNING) > 0 then
                modename = "Underdrive"
            else
                modename = "Overdrive"
            end
        end
        if state.broken then
            modename = "Broken: Repair needed"
        end
        return string.format(
            "\nHeat: %d (%s)\nOutput: %d/%d\nMode: %s\nWater: %d%%\nFission: %d%%",
            math.floor(heat), zone.name,
            math.floor(output), math.floor(potentialOutput),
            modename,
            math.floor(water),
            math.floor(fission)
        )
    end
end

script.on_internal_event(Defines.InternalEvents.GET_LEVEL_DESCRIPTION, get_level_description_reactor)

-- ============================================================
-- CONSTRUCT_SYSTEM_BOX
-- ============================================================

local function construct_reactor_box(systemBox)
    if not is_reactor_box(systemBox) then return end
    systemBox.extend.xOffset = 96

    local btnShutdown = Hyperspace.Button()
    btnShutdown:OnInit("systemUI/lily_aux_reactor_button_shutdown",
        Hyperspace.Point(REACTOR_X, REACTOR_Y))
    setHitbox(btnShutdown, HITBOX_SHUTDOWN)
    systemBox.table.btnShutdown = btnShutdown

    local btnOn = Hyperspace.Button()
    btnOn:OnInit("systemUI/lily_aux_reactor_button_online",
        Hyperspace.Point(REACTOR_X, REACTOR_Y))
    setHitbox(btnOn, HITBOX_ON)
    systemBox.table.btnOn = btnOn

    local btnOverdrive = Hyperspace.Button()
    btnOverdrive:OnInit("systemUI/lily_aux_reactor_button_overdrive",
        Hyperspace.Point(REACTOR_X, REACTOR_Y))
    setHitbox(btnOverdrive, HITBOX_OVERDRIVE)
    systemBox.table.btnOverdrive = btnOverdrive

    local btnCoolrunning = Hyperspace.Button()
    btnCoolrunning:OnInit("systemUI/lily_aux_reactor_button_coolrunning",
        Hyperspace.Point(REACTOR_X, REACTOR_Y))
    setHitbox(btnCoolrunning, HITBOX_OVERDRIVE)
    systemBox.table.btnCoolrunning = btnCoolrunning

    for i = 1, 4 do
        local cb = Hyperspace.Button()
        cb:OnInit("systemUI/lily_aux_reactor_button_" .. i,
            Hyperspace.Point(REACTOR_X, REACTOR_Y))
        setHitbox(cb, HITBOX_CABLE[i])
        systemBox.table["cableBtn" .. i] = cb
    end
end

script.on_internal_event(Defines.InternalEvents.CONSTRUCT_SYSTEM_BOX, construct_reactor_box)

-- ============================================================
-- RENDER
-- ============================================================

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
    local mode = state.mode or 0
    local broken = state.broken or false
    local fission = state.fission or 0
    local zone = getHeatZone(heat)
    local hasCoolRunning = hasReactorAug(shipManager, AUG_COOLRUNNING) > 0
    local hasHsAug = hasReactorAug(shipManager, AUG_HEATSINKS) > 0

    -- bActive
    local reactorSys = systemBox.pSystem
    local canActivate = not broken and reactorSys and not reactorSys:CompletelyDestroyed()
    systemBox.table.btnShutdown.bActive = canActivate
    systemBox.table.btnOn.bActive = canActivate
    systemBox.table.btnCoolrunning.bActive = canActivate and hasCoolRunning
    systemBox.table.btnOverdrive.bActive = canActivate and not hasCoolRunning
    for i = 1, 4 do
        local cb = systemBox.table["cableBtn" .. i]
        if cb then cb.bActive = canActivate end
    end

    -- 1. Base panel
    Graphics.CSurface.GL_RenderPrimitive(basePrim)

    -- 2. Bar backgrounds
    Graphics.CSurface.GL_RenderPrimitive(heatBg)
    Graphics.CSurface.GL_RenderPrimitive(waterBg)
    Graphics.CSurface.GL_RenderPrimitive(powerBg)
    Graphics.CSurface.GL_RenderPrimitive(fissionBg)

    -- 3. Heat bar fill (per-zone stencil)
    if heat > 0 then
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_SET, 1, 1)
        for _, z in ipairs(HEAT_ZONES) do
            if heat <= z.tMin then break end
            local fillW
            if heat >= z.tMax then
                fillW = z.w
            else
                fillW = z.w * (heat - z.tMin) / (z.tMax - z.tMin)
            end
            if fillW > 0 then
                Graphics.CSurface.GL_DrawRect(
                    REACTOR_X + z.px, REACTOR_Y + BAR_HEAT_Y,
                    fillW, BAR_HEAT_H,
                    Graphics.GL_Color(1, 1, 1, 1))
            end
        end
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_USE, 1, 1)
        Graphics.CSurface.GL_RenderPrimitive(heatFill)
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_IGNORE, 1, 1)
    end

    -- 4. Water bar fill (vertical bottom-up, stenciled)
    local waterRatio = clamp(water / MAX_WATER, 0, 1)
    if waterRatio > 0 then
        local fillH = BAR_WATER_H * waterRatio
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_SET, 1, 1)
        Graphics.CSurface.GL_ClearAll()
        Graphics.CSurface.GL_DrawRect(
            REACTOR_X + BAR_WATER_X,
            REACTOR_Y + BAR_WATER_Y + BAR_WATER_H - fillH,
            BAR_WATER_W, fillH,
            Graphics.GL_Color(1, 1, 1, 1))
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_USE, 1, 1)
        Graphics.CSurface.GL_RenderPrimitive(waterFill)
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_IGNORE, 1, 1)
    end

    -- 5. Power bar (24 segments × 3px = 72px bar, bottom-up)
    local potentialOutput = state.potentialOutput or 0
    local actualOutput = state.output or 0
    local maxSegments = 24
    local segSize = 3

    if potentialOutput > 0 then
        local potSegs = math.min(potentialOutput, maxSegments)
        local potH = potSegs * segSize
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_SET, 1, 1)
        Graphics.CSurface.GL_ClearAll()
        Graphics.CSurface.GL_DrawRect(
            REACTOR_X + BAR_POWER_X,
            REACTOR_Y + BAR_POWER_Y + BAR_POWER_H - potH,
            BAR_POWER_W, potH,
            Graphics.GL_Color(1, 1, 1, 1))
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_USE, 1, 1)
        Graphics.CSurface.GL_RenderPrimitive(powerPotential)
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_IGNORE, 1, 1)
    end

    if actualOutput > 0 then
        local outSegs = math.min(actualOutput, maxSegments)
        local outH = outSegs * segSize
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_SET, 1, 1)
        Graphics.CSurface.GL_ClearAll()
        Graphics.CSurface.GL_DrawRect(
            REACTOR_X + BAR_POWER_X,
            REACTOR_Y + BAR_POWER_Y + BAR_POWER_H - outH,
            BAR_POWER_W, outH,
            Graphics.GL_Color(1, 1, 1, 1))
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_USE, 1, 1)
        Graphics.CSurface.GL_RenderPrimitive(powerFill)
        ---@diagnostic disable-next-line: param-type-mismatch
        Graphics.CSurface.GL_SetStencilMode(Graphics.STENCIL_IGNORE, 1, 1)
    end

    -- 6. Fission gauge background (on/off/hazard)
    local fissionDanger = fission >= MAX_FISSION * 0.90 or heat >= WARNING_LIMIT
    if mode == 0 or broken then
        Graphics.CSurface.GL_RenderPrimitive(fissionBg)
    elseif fissionDanger then
        Graphics.CSurface.GL_RenderPrimitive(fissionHazard)
    else
        Graphics.CSurface.GL_RenderPrimitive(fissionFill)
    end

    -- 7. Fission needle
    local fissionRatio = clamp(fission / MAX_FISSION, 0, 1)
    local needleAngle = 90 + fissionRatio * 180
    Graphics.CSurface.GL_PushMatrix()
    Graphics.CSurface.GL_Translate(REACTOR_X + NEEDLE_X, REACTOR_Y + NEEDLE_Y, 0)
    Graphics.CSurface.GL_Rotate(needleAngle, 0, 0, 1)
    Graphics.CSurface.GL_DrawRect(-1, 0, 2, 9,
        Graphics.GL_Color(0.0, 0.0, 0.0, 1.0))
    Graphics.CSurface.GL_PopMatrix()

    -- 8. Status icon
    if broken then
        Graphics.CSurface.GL_RenderPrimitive(statusOffline)
    elseif heat <= 0 then
        Graphics.CSurface.GL_RenderPrimitive(statusOffline)
    elseif heat < STALL_TEMP then
        Graphics.CSurface.GL_RenderPrimitive(statusStall)
    elseif heat < HEATING_LIMIT then
        Graphics.CSurface.GL_RenderPrimitive(statusHeating)
    elseif heat < NOMINAL_LIMIT then
        Graphics.CSurface.GL_RenderPrimitive(statusNominal)
    elseif heat < WARNING_LIMIT then
        Graphics.CSurface.GL_RenderPrimitive(statusWarning)
    elseif heat < DANGER_LIMIT then
        Graphics.CSurface.GL_RenderPrimitive(statusDanger)
    else
        Graphics.CSurface.GL_RenderPrimitive(statusGoodbye)
    end

    -- 9. Heatsink indicator
    if not hasHsAug then
        Graphics.CSurface.GL_RenderPrimitive(hsDisabled)
    elseif isHeatsinkActive(mode, heat, shipManager) then
        Graphics.CSurface.GL_RenderPrimitive(hsOn)
    else
        Graphics.CSurface.GL_RenderPrimitive(hsOff)
    end

    -- 10. Mode buttons
    systemBox.table.btnShutdown:OnRender()
    systemBox.table.btnOn:OnRender()
    if hasCoolRunning then
        systemBox.table.btnCoolrunning:OnRender()
    else
        systemBox.table.btnOverdrive:OnRender()
    end

    -- 11. Cable buttons + arrows
    local cables = getCables(shipManager)
    for i = 1, 4 do
        local cb = systemBox.table["cableBtn" .. i]
        if cb then cb:OnRender() end
        if cables[i] then
            Graphics.CSurface.GL_RenderPrimitive(arrowOn[i])
        else
            Graphics.CSurface.GL_RenderPrimitive(arrowOff[i])
        end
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
            if state.broken or state.mode == 0 then
                mods.lilyinno.profiler.exit("react_render_indicators")
                return
            end
            local cables = getCables(shipManager)
            local sysId = systemBox.pSystem:GetId()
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
    local btns = { systemBox.table.btnShutdown, systemBox.table.btnOn,
                   systemBox.table.btnOverdrive, systemBox.table.btnCoolrunning }
    for i = 1, 4 do btns[#btns + 1] = systemBox.table["cableBtn" .. i] end
    for _, btn in ipairs(btns) do
        if btn then btn:MouseMove(x - REACTOR_X, y - REACTOR_Y, false) end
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

    if systemBox.table.btnShutdown.bHover and systemBox.table.btnShutdown.bActive then
        state.mode = 0
    elseif systemBox.table.btnOn.bHover and systemBox.table.btnOn.bActive then
        state.mode = 1
    elseif (systemBox.table.btnOverdrive.bHover and systemBox.table.btnOverdrive.bActive) or
           (systemBox.table.btnCoolrunning.bHover and systemBox.table.btnCoolrunning.bActive) then
        state.mode = 2
    else
        for i = 1, 4 do
            local cb = systemBox.table["cableBtn" .. i]
            if cb and cb.bHover and cb.bActive then
                state.cableSelectMode = i
                break
            end
        end
    end
    return Defines.Chain.CONTINUE
end

script.on_internal_event(Defines.InternalEvents.SYSTEM_BOX_MOUSE_CLICK, reactor_click)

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
        Hyperspace.Sounds:PlaySoundMix("lily_aux_reactor_connect", -1, false)
    end
    state.cableSelectMode = nil
end)

-- ============================================================
-- CABLE CONNECTION: mouse cursor swap
-- ============================================================

script.on_internal_event(Defines.InternalEvents.ON_TICK, function()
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
        if sys and sys:GetId() ~= SYS_REACTOR then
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
    if commandGui.event_pause or commandGui.menu_pause then return Defines.Chain.CONTINUE end

    local mousePos = Hyperspace.Mouse.position
    local mousePosLocal = convertMousePositionToPlayerShipPosition(mousePos)
    local roomAtMouse = get_room_at_location(shipManager, mousePosLocal, true)

    if roomAtMouse > -1 then
        local sys = shipManager:GetSystemInRoom(roomAtMouse)
        if sys and sys:GetId() ~= SYS_REACTOR then
            local cables = getCables(shipManager)

            -- Prevent connecting multiple cables to the same system
            local alreadyConnected = false
            for i = 1, 4 do
                if i ~= cableIndex and cables[i] == sys:GetId() then
                    alreadyConnected = true
                    break
                end
            end
            if alreadyConnected then
                return Defines.Chain.CONTINUE
            end

            cables[cableIndex] = sys:GetId()
            Hyperspace.Sounds:PlaySoundMix("lily_aux_reactor_connect", -1, false)
            state.cableSelectMode = nil
        end
    end
    return Defines.Chain.CONTINUE
end)

-- ============================================================
-- POWER DISTRIBUTION (SET_BONUS_POWER callback)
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
    local mode = state.mode or 0
    if broken or mode == 0 then
        return Defines.Chain.CONTINUE, amount
    end

    local cables = getCables(shipManager)
    local idealAllocation = state.idealAllocation or { 0, 0, 0, 0 }
    local cableIndex = 0
    for i = 1, 4 do
        if cables[i] == system:GetId() then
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

    -- Accumulate actual output for water/heat consumption in SHIP_LOOP
    state.actualOutputThisFrame = (state.actualOutputThisFrame or 0) + delivered

    return Defines.Chain.CONTINUE, amount + delivered
end)

-- ============================================================
-- RADIATION (CALCULATE_STAT)
-- ============================================================

---@diagnostic disable-next-line: undefined-field
script.on_internal_event(Defines.InternalEvents.CALCULATE_STAT_PRE, function(crew, stat, def, amount, value)
    ---@cast crew Hyperspace.CrewMember
    if stat ~= Hyperspace.CrewStat.TRUE_HEAL_AMOUNT then return Defines.Chain.CONTINUE, amount, value end
    local rad = currentRadiationAmount[crew.currentShipId] or 0
    if rad <= 0 then return Defines.Chain.CONTINUE, amount, value end
    if crew.iRoomId ~= reactorRoom[crew.currentShipId] then return Defines.Chain.CONTINUE, amount, value end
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
    local hasCasing = hasReactorAug(ship, AUG_CASING)
    if hasCasing > 0 then
        local resisted = math.random() < 0.3
        if resisted then
            amount = 0
        end
    end
    return Defines.Chain.CONTINUE, amount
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
            end
        end
    end

    local pwr = reactor.powerState.first
    local maxPwr = reactor.powerState.second
    local health = reactor.healthState.first
    local maxHealth = reactor.healthState.second
    local level = reactor:GetEffectivePower()

    local suffix = shipManager.iShipId == 0 and "0" or "1"

    -- ===== LOAD STATE =====
    if mods.lilyinno.checkVarsOK() and not loadComplete[shipManager.iShipId] then
        local v = Hyperspace.playerVariables["mods_lilyinno_auxreactor_state_" .. suffix]
        if v and v > 0 then
            v = v - 1
            state.broken = math.floor(v / 10) > 0
            state.mode = v % 10
        end
        local hv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_heat_" .. suffix]
        if hv and hv > 0 then state.heat = hv - 1 end
        local wv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_water_" .. suffix]
        if wv and wv > 0 then state.water = wv - 1 end
        local fv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_fission_" .. suffix]
        if fv and fv > 0 then state.fission = fv - 1 end
        local pv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_pidintegral_" .. suffix]
        if pv and pv > 0 then state.pidIntegral = (pv - 401) / 100 end
        local sv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_hssat_" .. suffix]
        if sv and sv > 0 then state.hsSaturation = sv - 1 end
        local cables = getCables(shipManager)
        for i = 1, 4 do
            local cv = Hyperspace.playerVariables["mods_lilyinno_auxreactor_cable" .. i .. "_" .. suffix]
            if cv and cv > 1 then
                cables[i] = cv - 2
                if not shipManager:GetSystem(cv - 2) then
                    cables[i] = nil
                end
            end
        end
        loadComplete[shipManager.iShipId] = true
    end

    -- Read local state after load
    local isBroken = state.broken or false
    local mode = state.mode or 0
    local water = state.water or 0
    local fission = state.fission or 0
    local heat = state.heat or 0

    if shipManager.iShipId == 0 then
        Hyperspace.playerVariables.lily_aux_reactor = level
    end

    -- ===== BROKEN STATE =====
    if isBroken then
        heat = clamp(heat - BROKEN_COOLDOWN_RATE * dt, 0, MELTDOWN_TEMP)
        fission = clamp(fission - BROKEN_FISSION_DECAY * dt, 0, MAX_FISSION)

        if health >= maxHealth then
            state.broken = false
            state.mode = 0
            state.water = 0
            state.heat = 0
            state.fission = 0
            state.pumpStalled = nil
        else
            if heat > STALL_TEMP then
                local activity = ((fission / 100) ^ 1.5) * (1 - (health / maxHealth))
                currentRadiationAmount[shipManager.iShipId] = activity * RADIATION_CREW_DMG
            end
            state.water = 0
            state.fission = fission
            state.heat = heat
            state.output = 0
            state.potentialOutput = 0
            state.idealAllocation = { 0, 0, 0, 0 }
            -- Save and exit
            if mods.lilyinno.checkVarsOK() and loadComplete[shipManager.iShipId] then
                mods.lilyinno.auxreactor.saveState(shipManager, suffix)
            end
            mods.lilyinno.profiler.exit("react_ship_loop")
            return
        end
    end

    -- ===== WATER =====
    local waterBeforePump = water

    if not state.pumpStalled then
        local pumpDelta = pwr * dt * WATER_PUMP_RATE
        water = clamp(water + pumpDelta, 0, MAX_WATER)

        if waterBeforePump <= 0 and pumpDelta > 0 and heat > WARNING_LIMIT then
            local dmg = Hyperspace.Damage()
            dmg.iDamage = 3
            dmg.iSystemDamage = 3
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
        if boiloffAmount > 0 then
            water = math.max(0, water - boiloffAmount)
            heat = heat - boiloffAmount * 1.0
        end
    end

    -- ===== FISSION =====
    local waterFeedback = 1.0 + (1 - water / MAX_WATER) * WATER_FEEDBACK_RANGE
    local setpoint = getSetpoint(mode, shipManager)
    local integral = state.pidIntegral or 0
    local prevError = state.pidPrevError or 0
    local dz = nil
    if mode == 1 then dz = 5 end
    local fissionAccel, newIntegral, error = pid_update(setpoint, heat, dt, integral, prevError, dz)
    state.pidIntegral = newIntegral
    state.pidPrevError = error

    local heatFeedback = waterFeedback * spow(heat - NOMINAL_TEMP, HEAT_FISSION_FEEDBACK_POW) * HEAT_FISSION_FEEDBACK
    heatFeedback = math.max(heatFeedback, 0.5 - MAX_FISSION_ACCEL)
    -- Soft cap: normal and shutdown modes try to stay below 80% fission
    -- (overdrive + heat-feedback can still push past)
    if mode ~= 2 and fission >= 0.8 * MAX_FISSION then
        fissionAccel = math.min(fissionAccel, -1)
    end
    if mode == 0 and fissionAccel < 0 then
        fissionAccel = fissionAccel * 1.5
    end

    fission = fission + (fissionAccel + heatFeedback) * dt

    if heat >= DANGER_LIMIT and mode > 0 then
        fission = fission + DANGER_FISSION_BOOST * dt * (heat - DANGER_LIMIT) ^ 2
    end
    fission = clamp(fission, 0, MAX_FISSION)

    -- ===== HEAT =====
    local heatFromFission = fission * HEAT_PER_FISSION * dt

    -- High heat amplifies fission heat output: +10% at heat=65, +20% at heat=80
    local heatFissionMult = 1.0
    if heat > 60 then
        if heat < 65 then
            heatFissionMult = 1.0 + 0.10 * (heat - 60) / 5
        else
            heatFissionMult = 1.10 + math.min(0.10, 0.10 * (heat - 65) / 15)
        end
    end
    heatFromFission = heatFromFission * heatFissionMult
    local cooling = getTotalCooling(shipManager, mode, heat) * dt
    updateHeatsink(shipManager, mode, heat, dt)

    local cables = getCables(shipManager)
    local cableCount = 0
    for i = 1, 4 do if cables[i] then cableCount = cableCount + 1 end end

    local hasCoolRunning = hasReactorAug(shipManager, AUG_COOLRUNNING) > 0
    local zoneMult = getPowerZoneMultiplier(heat, hasCoolRunning)
    local potentialOutput = maxPwr * POWER_PER_LEVEL * zoneMult

    -- Water cap: 1 water segment = 2 power segments (24 water × 2 = 48 max power)
    potentialOutput = math.min(potentialOutput, water * 0.48)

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
        actualOutput = state.actualOutputThisFrame or 0
        state.actualOutputThisFrame = 0
    end

    -- Water/heat consumed proportional to actual delivered power
    local consumedHeat = actualOutput * (HEAT_PER_POWER_UNIT / maxHealth) * dt
    heat = heat + heatFromFission - cooling - consumedHeat
    heat = clamp(heat, 0, MAX_HEAT_SOFT)
    water = clamp(water - actualOutput * WATER_PER_POWER_UNIT * dt, 0, MAX_WATER)

    state.water = water
    state.fission = fission
    state.heat = heat
    state.output = math.floor(actualOutput)
    state.potentialOutput = math.floor(potentialOutput)
    state.idealAllocation = idealAllocation

    -- ===== DAMAGE EFFECTS =====
    if health < maxHealth then
        local activity = ((fission/100) ^ 1.5) * (1 - (health / maxHealth))
        if activity > 0.01 then
            currentRadiationAmount[shipManager.iShipId] = activity * RADIATION_CREW_DMG
            if not state.broken then
                reactor:PartialDamage(100 * activity * dt * SELF_DEGRADE_RATE)
            end
        end
    else
        currentRadiationAmount[shipManager.iShipId] = 0
    end
    if heat > MELTDOWN_TEMP - 10 then
        local intensity = ((heat - (MELTDOWN_TEMP - 10)) / 5)^2
        reactor:PartialDamage(50 * intensity * dt * OVERHEAT_DEGRADE_RATE)
        if intensity * dt * OVERHEAT_FIRE_RATE > math.random() then
            shipManager:StartFire(reactor.roomId)
        end
    end

    -- ===== MELTDOWN CHECK =====
    if health <= 0 then
        state.broken = true
        state.mode = 0
        if heat > EXPLOSION_THRESHOLD then
            triggerExplosion(shipManager, heat, reactor.roomId)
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
    for key, value in pairs(reactAnimations) do
        local anim = value.anim
        if anim and ship.iShipId == value.id then
            Graphics.CSurface.GL_PushMatrix()
            anim:OnRender(1, Graphics.GL_Color(1, 1, 1, 1), false)
            if not (commandGui.bPaused or commandGui.event_pause or commandGui.menu_pause) then
                anim:Update()
            end
            if anim:Done() then
                table.remove(reactAnimations, key)
            end
            Graphics.CSurface.GL_PopMatrix()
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
    local mode = state.mode or 0
    local zone = getHeatZone(heat)

    local mainImage
    if broken then
        mainImage = roomBroken
    elseif zone.id == 0 or zone.id == 1 then
        mainImage = roomDormant
    elseif zone.id == 2 or zone.id == 3 then
        mainImage = roomPerfect
    elseif zone.id == 4 then
        mainImage = roomThreatened
    elseif zone.id == 5 or zone.id == 6 then
        mainImage = roomDanger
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
    local broken = (state.broken and 1 or 0)
    local mode = state.mode or 0
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_state_" .. suffix] = broken * 10 + mode + 1
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_heat_" .. suffix] = math.floor(state.heat or 0) + 1
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_water_" .. suffix] = math.floor(state.water or 0) + 1
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_fission_" .. suffix] = math.floor(state.fission or 0) + 1
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_pidintegral_" .. suffix] = math.floor((state.pidIntegral or 0) * 100 + 0.5) + 401
    Hyperspace.playerVariables["mods_lilyinno_auxreactor_hssat_" .. suffix] = math.floor(state.hsSaturation or 0) + 1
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
    state.mode = mode
end

function mods.lilyinno.auxreactor.connectCable(cableIndex, systemId)
    local shipManager = Hyperspace.ships.player
    if not shipManager then return end
    if systemId == SYS_REACTOR then return end
    local cables = getCables(shipManager)
    if cableIndex >= 1 and cableIndex <= 4 then
        cables[cableIndex] = systemId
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
