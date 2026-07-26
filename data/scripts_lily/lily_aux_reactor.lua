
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

-- Per-frame power tracking (reset in SHIP_LOOP)
local powerConsumedThisFrame = {}
local currentRadiationAmount = {}
local reactorRoom = {}
powerConsumedThisFrame[0] = 0
powerConsumedThisFrame[1] = 0
currentRadiationAmount[0] = 0
currentRadiationAmount[1] = 0
reactorRoom[0] = -1
reactorRoom[1] = -1

-- Save/load state
local loadComplete = {}
loadComplete[0] = false
loadComplete[1] = false


script.on_init(function(newGame)
    loadComplete[0] = false
    loadComplete[1] = false
end)

-- ============================================================
-- CONSTANTS
-- ============================================================

local WATER_PUMP_RATE        = 0.3
local MAX_WATER              = 100

local MAX_FISSION            = 100
local HEAT_FISSION_FEEDBACK  = 0.05
local DANGER_FISSION_BOOST   = 1.0

local HEAT_PER_FISSION       = 0.05
local PASSIVE_COOLING_RATE   = 0.05
local COOLING_EXPONENT       = 0.85
local POWER_CONVERSION_RATE  = 0.1
local POWER_EFFICIENCY       = 0.5
local WATER_PER_POWER_UNIT   = 0.1
local HEAT_PER_POWER_UNIT    = 0.2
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
local OVERDRIVE_MULT   = 1.5

local KP                 = 0.8
local KI                 = 0.2
local KD                 = 0.05
local INTEGRAL_LIMIT     = 4
local MAX_FISSION_ACCEL  = 8

local RADIATION_CREW_DMG    = 0.5
local SELF_DEGRADE_RATE     = 0.1
local BROKEN_COOLDOWN_RATE  = 0.2
local BROKEN_FISSION_DECAY  = 0.3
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

-- GUI button offsets
local BTN_SHUTDOWN_X  = 10
local BTN_SHUTDOWN_Y  = -20
local BTN_ON_X        = 10
local BTN_ON_Y        = -50
local BTN_OVERDRIVE_X = 10
local BTN_OVERDRIVE_Y = -80
local CABLE_BTN_X     = { 50, 80, 50, 80 }
local CABLE_BTN_Y     = { -20, -20, -50, -50 }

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
        return { name = "OFF", color = "blue" }
    elseif heat < STALL_TEMP then
        return { name = "Stall", color = "blue" }
    elseif heat < HEATING_LIMIT then
        return { name = "Heating", color = "yellow" }
    elseif heat < NOMINAL_LIMIT then
        return { name = "Nominal", color = "green" }
    elseif heat < WARNING_LIMIT then
        return { name = "Warning", color = "orange" }
    elseif heat < DANGER_LIMIT then
        return { name = "Danger", color = "red" }
    else
        return { name = "Meltdown", color = "black" }
    end
end

-- ============================================================
-- PID CONTROLLER
-- ============================================================

local function pid_update(setpoint, current, dt, integral, prevError)
    local error = setpoint - current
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
    local radius = math.min(4, 1 + math.floor(heat / 25))
    local hullDmg = math.min(8, 1 + math.floor(heat / 10))
    local sysDmg  = math.min(8, math.floor(heat / 15))
    local crewDmg = math.min(8, math.floor(heat / 15))
    local roomCenter = shipManager:GetRoomCenter(roomId)
    if roomCenter then
        shipManager:DamageArea(roomCenter, radius, hullDmg, sysDmg, crewDmg, true)
    end
    Hyperspace.Sounds:PlaySoundMix("explosion", -1, false)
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
-- SYSTEM BOX IDENTITY CHECK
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
        if state.broken then
            return Hyperspace.Text:GetText("tooltip_lily_aux_reactor_broken")
        end
        local heat = state.heat or 0
        local zone = getHeatZone(heat)
        local output = state.output or 0
        local maxOutput = state.maxOutput or 0
        local water = state.water or 0
        local fission = state.fission or 0
        return string.format(
            "Heat: %d (%s)\nOutput: %d/%d\nWater: %d%%\nFission: %d%%",
            math.floor(heat), zone.name,
            math.floor(output), math.floor(maxOutput),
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
    systemBox.extend.xOffset = 80

    local btnShutdown = Hyperspace.Button()
    btnShutdown:OnInit("", Hyperspace.Point(BTN_SHUTDOWN_X, BTN_SHUTDOWN_Y))
    btnShutdown.hitbox.w = 24; btnShutdown.hitbox.h = 20
    systemBox.table.btnShutdown = btnShutdown

    local btnOn = Hyperspace.Button()
    btnOn:OnInit("", Hyperspace.Point(BTN_ON_X, BTN_ON_Y))
    btnOn.hitbox.w = 24; btnOn.hitbox.h = 20
    systemBox.table.btnOn = btnOn

    local btnOverdrive = Hyperspace.Button()
    btnOverdrive:OnInit("", Hyperspace.Point(BTN_OVERDRIVE_X, BTN_OVERDRIVE_Y))
    btnOverdrive.hitbox.w = 24; btnOverdrive.hitbox.h = 20
    systemBox.table.btnOverdrive = btnOverdrive

    for i = 1, 4 do
        local cb = Hyperspace.Button()
        cb:OnInit("", Hyperspace.Point(CABLE_BTN_X[i], CABLE_BTN_Y[i]))
        cb.hitbox.w = 20; cb.hitbox.h = 20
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
    local output = state.output or 0
    local maxOut = math.max(1, state.maxOutput or 1)
    local mode = state.mode or 0
    local broken = state.broken or false
    local fission = state.fission or 0
    local zone = getHeatZone(heat)

    -- bActive: buttons clickable when not broken and not destroyed
    local reactorSys = systemBox.pSystem
    local canActivate = not broken and reactorSys and not reactorSys:CompletelyDestroyed()
    systemBox.table.btnShutdown.bActive = canActivate
    systemBox.table.btnOn.bActive = canActivate
    systemBox.table.btnOverdrive.bActive = canActivate
    for i = 1, 4 do
        local cb = systemBox.table["cableBtn" .. i]
        if cb then cb.bActive = canActivate end
    end

    local barX = -40
    local barY = -130
    local barW = 16
    local barH = 120
    local fillRatio = clamp(heat / MELTDOWN_TEMP, 0, 1)

    Graphics.CSurface.GL_DrawRect(barX, barY, barW, barH,
        Graphics.GL_Color(0.15, 0.15, 0.15, 0.85))
    if fillRatio > 0 then
        local c
        if zone.color == "blue" then c = Graphics.GL_Color(0.2, 0.4, 1.0, 0.9)
        elseif zone.color == "yellow" then c = Graphics.GL_Color(1.0, 1.0, 0.2, 0.9)
        elseif zone.color == "green" then c = Graphics.GL_Color(0.2, 1.0, 0.2, 0.9)
        elseif zone.color == "orange" then c = Graphics.GL_Color(1.0, 0.6, 0.0, 0.9)
        elseif zone.color == "red" then c = Graphics.GL_Color(1.0, 0.1, 0.1, 0.9)
        else c = Graphics.GL_Color(0.5, 0.0, 0.5, 0.9) end
        Graphics.CSurface.GL_DrawRect(barX, barY + barH - barH * fillRatio, barW, barH * fillRatio, c)
    end

    local watX = barX + barW + 6
    local watFill = clamp(water / MAX_WATER, 0, 1)
    Graphics.CSurface.GL_DrawRect(watX, barY, 10, barH,
        Graphics.GL_Color(0.15, 0.15, 0.15, 0.85))
    Graphics.CSurface.GL_DrawRect(watX, barY + barH - barH * watFill, 10, barH * watFill,
        Graphics.GL_Color(0.3, 0.6, 1.0, 0.85))

    local fissY = barY - 16
    local fissFill = clamp(fission / MAX_FISSION, 0, 1)
    Graphics.CSurface.GL_DrawRect(barX, fissY, barW + 16, 10,
        Graphics.GL_Color(0.15, 0.15, 0.15, 0.85))
    Graphics.CSurface.GL_DrawRect(barX, fissY, (barW + 16) * fissFill, 10,
        Graphics.GL_Color(1.0, 0.5, 0.0, 0.85))

    local powY = barY + barH + 8
    local powFill = clamp(output / maxOut, 0, 1)
    Graphics.CSurface.GL_DrawRect(barX, powY, barW + 16, 10,
        Graphics.GL_Color(0.15, 0.15, 0.15, 0.85))
    Graphics.CSurface.GL_DrawRect(barX, powY, (barW + 16) * powFill, 10,
        Graphics.GL_Color(0.9, 0.9, 0.3, 0.85))

    local function btnColor(btn, bx, by)
        local r = broken and 0.3 or (btn.bHover and 0.9 or (btn.bActive and 0.6 or 0.4))
        local g = broken and 0.1 or (btn.bHover and 0.9 or (btn.bActive and 0.4 or 0.3))
        local b = broken and 0.1 or (btn.bHover and 0.5 or (btn.bActive and 0.3 or 0.4))
        Graphics.CSurface.GL_DrawRect(bx, by, btn.hitbox.w, btn.hitbox.h,
            Graphics.GL_Color(r, g, b, 0.8))
    end

    btnColor(systemBox.table.btnShutdown,  BTN_SHUTDOWN_X,  BTN_SHUTDOWN_Y)
    btnColor(systemBox.table.btnOn,        BTN_ON_X,        BTN_ON_Y)
    btnColor(systemBox.table.btnOverdrive, BTN_OVERDRIVE_X, BTN_OVERDRIVE_Y)

    local cables = getCables(shipManager)
    for i = 1, 4 do
        local cb = systemBox.table["cableBtn" .. i]
        if cb then
            local cx = CABLE_BTN_X[i]
            local cy = CABLE_BTN_Y[i]
            local r, g, b2 = 0.3, 0.3, 0.3
            if cables[i] then r, g, b2 = 0.9, 0.9, 0.2 end
            if cb.bHover then r, g, b2 = 1.0, 1.0, 0.6 end
            Graphics.CSurface.GL_DrawRect(cx, cy, cb.hitbox.w, cb.hitbox.h,
                Graphics.GL_Color(r, g, b2, 0.8))
        end
    end
    mods.lilyinno.profiler.exit("react_render_sysbox")
end

script.on_render_event(Defines.RenderEvents.SYSTEM_BOX,
    function(systemBox, ignoreStatus) return Defines.Chain.CONTINUE end,
    render_reactor_box)

-- ============================================================
-- MOUSE MOVE
-- ============================================================

local function reactor_mouse_move(systemBox, x, y)
    if not is_reactor_box(systemBox) then return Defines.Chain.CONTINUE end
    local btns = { systemBox.table.btnShutdown, systemBox.table.btnOn, systemBox.table.btnOverdrive }
    for i = 1, 4 do btns[#btns + 1] = systemBox.table["cableBtn" .. i] end
    for _, btn in ipairs(btns) do
        if btn then btn:MouseMove(x - btn.position.x, y - btn.position.y, false) end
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
    elseif systemBox.table.btnOverdrive.bHover and systemBox.table.btnOverdrive.bActive then
        state.mode = 2
    else
        for i = 1, 4 do
            local cb = systemBox.table["cableBtn" .. i]
            if cb and cb.bHover and cb.bActive then
                -- Cable cycling is handled externally via connectCable/disconnectCable API
                break
            end
        end
    end
    return Defines.Chain.CONTINUE
end

script.on_internal_event(Defines.InternalEvents.SYSTEM_BOX_MOUSE_CLICK, reactor_click)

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

    local cables = getCables(shipManager)
    local connected = false
    for i = 1, 4 do
        if cables[i] == system:GetId() then
            connected = true
            break
        end
    end
    if not connected then
        return Defines.Chain.CONTINUE, amount
    end

    local state = _state(shipManager)
    local maxPower = state.maxOutput or 0
    local mode = state.mode or 0
    local broken = state.broken or false

    if broken or mode == 0 then
        return Defines.Chain.CONTINUE, amount
    end

    local ionLocks = system.iLockCount
    if ionLocks > 0 then
        maxPower = math.max(0, maxPower - ionLocks)
    end
    if maxPower <= 0 then
        return Defines.Chain.CONTINUE, amount
    end

    local remainingPower = maxPower - powerConsumedThisFrame
    if remainingPower <= 0 then
        return Defines.Chain.CONTINUE, amount
    end

    local add = math.min(1, remainingPower)
    powerConsumedThisFrame = powerConsumedThisFrame + add
    return Defines.Chain.CONTINUE, amount + add
end)

-- ============================================================
-- RADIATION (CALCULATE_STAT)
-- ============================================================

---@diagnostic disable-next-line: undefined-field
script.on_internal_event(Defines.InternalEvents.CALCULATE_STAT_PRE, function(crew, stat, def, amount, value)
    ---@cast crew Hyperspace.CrewMember
    if stat ~= Hyperspace.CrewStat.TRUE_HEAL_AMOUNT then return Defines.Chain.CONTINUE, value end
    local rad = currentRadiationAmount[crew.currentShipId]
    if rad <= 0 then return Defines.Chain.CONTINUE, value end
    if crew.iRoomId ~= reactorRoom[crew.currentShipId] then return Defines.Chain.CONTINUE, value end
    return Defines.Chain.CONTINUE, value - math.floor(rad)
end)

-- ============================================================
-- REINFORCED CASING (SYSTEM_ADD_DAMAGE)
-- ============================================================

script.on_internal_event(Defines.InternalEvents.SYSTEM_ADD_DAMAGE, function(sys, projectile, amount)
    if not sys then return Defines.Chain.CONTINUE, amount end
    if Hyperspace.ShipSystem.SystemIdToName(sys:GetId()) ~= "lily_aux_reactor" then
        return Defines.Chain.CONTINUE, amount
    end
    local ship = Hyperspace.ships(sys._shipObj.iShipId)
    if not ship then return Defines.Chain.CONTINUE, amount end
    local hasCasing = hasReactorAug(ship, AUG_CASING)
    if hasCasing > 0 then
        local resist = math.floor(amount * 0.3)
        amount = amount - resist
    end
    return Defines.Chain.CONTINUE, amount
end)

-- ============================================================
-- SHIP_LOOP — Main simulation
-- ============================================================

local function reactor_ship_loop(shipManager)
    if not mods.lilyinno.hasSystem(shipManager, SYS_REACTOR) then
        if shipManager.iShipId == 0 then
            Hyperspace.playerVariables.lily_aux_reactor = 0
        end
        return
    end

    mods.lilyinno.profiler.enter("react_ship_loop")

    if not mods.lilyinno.checkVarsOK() then
        loadComplete[shipManager.iShipId] = false
    end

    local reactor = shipManager:GetSystem(SYS_REACTOR)
    if not reactor then
        mods.lilyinno.profiler.exit("react_ship_loop")
        return
    end

    local dt = time_increment()
    currentRadiationAmount[shipManager.iShipId] = 0
    powerConsumedThisFrame[shipManager.iShipId] = 0

    local pwr = reactor.powerState.first
    local maxPwr = reactor.powerState.second
    local health = reactor.healthState.first
    local maxHealth = reactor.healthState.second
    local level = reactor:GetEffectivePower()

    local state = _state(shipManager)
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
            if cv and cv > 0 then
                cables[i] = cv - 1
                -- Verify the system still exists; clear if not
                if not shipManager:GetSystem(cv - 1) then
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
        else
            if heat > STALL_TEMP then
                currentRadiationAmount = (heat / NOMINAL_TEMP) * RADIATION_CREW_DMG
            end
            state.water = 0
            state.fission = fission
            state.heat = heat
            state.output = 0
            state.maxOutput = 0
            -- Save and exit
            if mods.lilyinno.checkVarsOK() and loadComplete[shipManager.iShipId] then
                mods.lilyinno.auxreactor.saveState(shipManager, suffix)
            end
            mods.lilyinno.profiler.exit("react_ship_loop")
            return
        end
    end

    -- ===== WATER =====
    local pumpDelta = (pwr / maxHealth) * dt * WATER_PUMP_RATE
    water = clamp(water + pumpDelta, 0, MAX_WATER)

    -- ===== FISSION =====
    local setpoint = getSetpoint(mode, shipManager)
    local integral = state.pidIntegral or 0
    local prevError = state.pidPrevError or 0
    local fissionAccel, newIntegral, error = pid_update(setpoint, heat, dt, integral, prevError)
    state.pidIntegral = newIntegral
    state.pidPrevError = error

    local heatFeedback = spow(heat - NOMINAL_TEMP, 1.5) * HEAT_FISSION_FEEDBACK
    fission = fission + (fissionAccel + heatFeedback) * dt

    if heat >= DANGER_LIMIT and mode > 0 then
        fission = fission + DANGER_FISSION_BOOST * dt * (heat - DANGER_LIMIT) ^ 2
    end
    fission = clamp(fission, 0, MAX_FISSION)

    -- ===== HEAT =====
    local heatFromFission = fission * HEAT_PER_FISSION * dt
    local cooling = getTotalCooling(shipManager, mode, heat) * dt
    updateHeatsink(shipManager, mode, heat, dt)

    local cables = getCables(shipManager)
    local cableCount = 0
    for i = 1, 4 do if cables[i] then cableCount = cableCount + 1 end end

    local maxConversion = math.min(water / MAX_WATER, heat / NOMINAL_TEMP) * maxPwr * POWER_PER_LEVEL * dt * POWER_CONVERSION_RATE
    local actualConversion = math.min(maxConversion, cableCount)

    heat = heat + heatFromFission - cooling - actualConversion * HEAT_PER_POWER_UNIT
    heat = clamp(heat, 0, MAX_HEAT_SOFT)
    water = clamp(water - actualConversion * WATER_PER_POWER_UNIT, 0, MAX_WATER)

    -- ===== POWER OUTPUT =====
    local maxOutput = math.floor(maxPwr * POWER_PER_LEVEL)
    if mode == 2 then
        maxOutput = math.floor(maxOutput * OVERDRIVE_MULT)
    end
    local output = math.min(math.floor(actualConversion * POWER_EFFICIENCY + 0.5), maxOutput)

    state.water = water
    state.fission = fission
    state.heat = heat
    state.output = output
    state.maxOutput = maxOutput

    -- ===== DAMAGE EFFECTS =====
    if health < maxHealth and mode ~= 0 then
        local activity = (heat ^ 1.5) * (1 - (health / maxHealth))
        if activity > 0.05 then
            currentRadiationAmount = activity * RADIATION_CREW_DMG
            reactor:PartialDamage(activity * dt * SELF_DEGRADE_RATE)
        end
    end

    -- ===== MELTDOWN CHECK =====
    if health <= 0 then
        state.broken = true
        state.mode = -1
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
-- CONSTRUCT_SHIP_SYSTEM — prevent boostable power
-- ============================================================

script.on_internal_event(Defines.InternalEvents.CONSTRUCT_SHIP_SYSTEM, function(system)
    if system and system:GetId() == SYS_REACTOR then
        system.bBoostable = false
    end
end)

-- ============================================================
-- JUMP_ARRIVE — state persists naturally through userdata_table
-- ============================================================

script.on_internal_event(Defines.InternalEvents.JUMP_ARRIVE, function(shipManager)
    if shipManager and shipManager.iShipId == 0 then
        -- State lives in userdata_table, persists across jumps automatically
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
        local cv = cables[i] or 0
        Hyperspace.playerVariables["mods_lilyinno_auxreactor_cable" .. i .. "_" .. suffix] = cv + 1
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
