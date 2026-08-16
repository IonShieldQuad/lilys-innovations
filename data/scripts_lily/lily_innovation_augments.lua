local userdata_table = mods.multiverse.userdata_table
local vter = mods.multiverse.vter

--[[
script.on_internal_event(Defines.InternalEvents.CONSTRUCT_SPACEDRONE, function(drone)
    print("CONSTRUCTED")
    print(drone.blueprint.name)
    print("Deployed: " .. tostring(drone.deployed))
    print("ID: " .. tostring(drone.iShipId))
    print("Boarder: " .. (drone:GetBoardingDrone() and "true" or "false"))
    local importantSystemList = {}
    importantSystemList["weapons"] = true
    importantSystemList["shields"] = true
    importantSystemList["cloaking"] = true
    
    if drone:GetBoardingDrone() then
        local tspace = drone.destinationSpace
        local otherShipManager = Hyperspace.ships(tspace)
        print("Target: " .. (drone.destinationLocation and (drone.destinationLocation.x .. "/" .. drone.destinationLocation.y) or "nil"))
        print("DestRoom: " ..
            tostring(otherShipManager.ship:GetSelectedRoomId(drone.destinationLocation.x,
                drone.destinationLocation.y, false)))

        local targets = {}
        local targets2 = {}

        local systems = otherShipManager.vSystemList

        for system in vter(systems) do
            ---@type Hyperspace.ShipSystem
            system = system
            if importantSystemList[system.name] then
                targets[#targets + 1] = system:GetRoomId()
            else
                targets2[#targets2 + 1] = system:GetRoomId()
            end
        end

        local target = nil
        if #targets > 0 then
            target = targets[math.random(#targets)]
        elseif #targets2 > 0 then
            target = targets2[math.random(#targets2)]
        end


        if target then
            drone.destinationLocation = otherShipManager:GetRoomCenter(target)
        end

        print("NewTarget: " .. (drone.destinationLocation and (drone.destinationLocation.x .. "/" .. drone.destinationLocation.y) or "nil"))
        print("NewDestRoom: " ..
            tostring(otherShipManager.ship:GetSelectedRoomId(drone.destinationLocation.x,
                drone.destinationLocation.y, false)))
    end
end)
--]]

local sun = false


script.on_game_event("BLUE_GIANT", false, function() sun = true end)
script.on_game_event("BLUE_GIANT_FLARE", false, function() sun = true end)

script.on_internal_event(Defines.InternalEvents.JUMP_LEAVE, function() sun = false end)

script.on_internal_event(Defines.InternalEvents.SHIP_LOOP, function(shipManager)
    if shipManager.cloneSystem and shipManager.cloneSystem.healthState.second > 0 then
        if mods.lilyinno.hasAug(shipManager, "UPG_LILY_CLONEBAY_REGEN") > 0 or mods.lilyinno.hasAug(shipManager, "EX_LILY_CLONEBAY_REGEN") > 0 then
            shipManager.cloneSystem:PartialRepair(0.25, true)
        end
    end

    if mods.lilyinno.hasAug(shipManager, "UPG_CREW_OXYGEN") > 0 or mods.lilyinno.hasAug(shipManager, "CREW_OXYGEN") > 0 then
        local mult = 0.8 * (mods.lilyinno.hasAug(shipManager, "UPG_CREW_OXYGEN") + mods.lilyinno.hasAug(shipManager, "CREW_OXYGEN"))

        local rooms = shipManager.ship.vRoomList

        for room in vter(rooms) do
            ---@type Hyperspace.Room
            room = room
            local numFires = shipManager:GetFireCount(room.iRoomId)

            if numFires > 0 then
                local o2sys = shipManager.oxygenSystem
                local vals = { 0, 0.3, 0.9, 1.8, 2.7, 4, 4, 4, 4, 4, 4, 4, 4, 4}
                if mods.lilyinno.hasSystem(shipManager, Hyperspace.ShipSystem.NameToSystemId("oxygen")) and o2sys then
                    o2sys:ModifyRoomOxygen(room.iRoomId, -vals[o2sys:GetEffectivePower() + 1] * mult )
                end
            end
        end
    end
    if mods.lilyinno.hasAug(shipManager, "UPG_LILY_OXYGEN_BACKUP") > 0 or mods.lilyinno.hasAug(shipManager, "EX_LILY_OXYGEN_BACKUP") > 0 then
        if mods.lilyinno.hasSystem(shipManager, Hyperspace.ShipSystem.NameToSystemId("oxygen")) then
            local o2sys = shipManager.oxygenSystem
            if (o2sys:CompletelyDestroyed() or o2sys:GetEffectivePower() == 0) and shipManager:GetFireCount(o2sys.roomId) == 0 then
                o2sys:ModifyRoomOxygen(o2sys.roomId, 0.12)
            end
        end
    end

    if mods.lilyinno.hasAug(shipManager, "UPG_LILY_DOORS_FAILSAFE") > 0 or mods.lilyinno.hasAug(shipManager, "EX_LILY_DOORS_FAILSAFE") > 0 then
        if mods.lilyinno.hasSystem(shipManager, Hyperspace.ShipSystem.NameToSystemId("doors")) then
            ---@type Hyperspace.ShipSystem
            local doorSys = shipManager:GetSystem(Hyperspace.ShipSystem.NameToSystemId("doors"))
            if (not shipManager:DoorsFunction() or doorSys:CompletelyDestroyed())then
                local ship = shipManager.ship
                for door in vter(ship.vDoorList) do
                    ---@type Hyperspace.Door
                    door = door
                    door.bOpen = false
                end
                for door in vter(ship.vOuterAirlocks) do
                    ---@type Hyperspace.Door
                    door = door
                    door.bOpen = false
                end
            end
        end
    end

    if mods.lilyinno.hasAug(shipManager, "UPG_LILY_INN_PILOT") > 0 or mods.lilyinno.hasAug(shipManager, "EX_LILY_INN_PILOT") > 0 then
        local sys = shipManager:GetSystem(Hyperspace.ShipSystem.NameToSystemId("pilot"))
        if sys and not sys:CompletelyDestroyed() then
            sys.bManned = true
            sys.iActiveManned = math.max(sys.iActiveManned, 1)
        end

    end
    if mods.lilyinno.hasAug(shipManager, "UPG_LILY_INN_SENSORS") > 0 or mods.lilyinno.hasAug(shipManager, "EX_LILY_INN_SENSORS") > 0 then
        local sys = shipManager:GetSystem(Hyperspace.ShipSystem.NameToSystemId("sensors"))
        if sys then
            sys.bManned = true
            sys.iActiveManned = math.max(sys.iActiveManned, 1)
        end
    end
    if mods.lilyinno.hasAug(shipManager, "UPG_LILY_INN_DOORS") > 0 or mods.lilyinno.hasAug(shipManager, "EX_LILY_INN_DOORS") > 0 then
        local sys = shipManager:GetSystem(Hyperspace.ShipSystem.NameToSystemId("doors"))
        if sys and sys:Functioning() then
            sys.bManned = true
            sys.iActiveManned = math.max(sys.iActiveManned, 1)
        end
    end

    if mods.lilyinno.hasAug(shipManager, "UPG_LILY_BATTERY_SURGE_OVERDRIVE") > 0 or mods.lilyinno.hasAug(shipManager, "EX_LILY_BATTERY_SURGE_OVERDRIVE") > 0 then
        local battery = shipManager.batterySystem
        if battery and battery.lockTimer then
            local deionizationBoost = -0.20
            battery.lockTimer.currTime = battery.lockTimer.currTime + Hyperspace.FPS.SpeedFactor / 16 * deionizationBoost
        end
    end
    if mods.lilyinno.hasAug(shipManager, "UPG_LILY_BATTERY_SOLAR_POWER") > 0 or mods.lilyinno.hasAug(shipManager, "EX_LILY_BATTERY_SOLAR_POWER") > 0 then
        local battery = shipManager.batterySystem
        local space = Hyperspace.App.world.space
        sun = sun or space.sunLevel
        if battery and sun then
            if battery.lockTimer then
                battery.lockTimer.currTime = battery.lockTimer.currGoal

            end

        end
    end

    --]]
    --[[
            ---@type Hyperspace.Room
            local o2room = shipManager.ship.vRoomList(shipManager.oxygenSystem.roomId)
            local graph = Hyperspace.ShipGraph.GetShipInfo(shipManager.iShipId)
            if (shipManager:GetFireCount(shipManager.oxygenSystem.roomId) > 0) then
                for i = 1, o2room.rect.w, 1 do
                    for j = 1, o2room.rect.h, 1 do
                        shipManager.fire                    end
                end
            end
        end
    
--]]


    if mods.lilyinno.hasAug(shipManager, "UPG_LILY_DRONE_BOARDING_SMART") > 0 or mods.lilyinno.hasAug(shipManager, "EX_LILY_DRONE_BOARDING_SMART") > 0 then
        local spaceManager = Hyperspace.App.world.space
        local otherShipManager = Hyperspace.ships(1 - shipManager.iShipId)
        if spaceManager and otherShipManager then
            local spacedrones = spaceManager.drones
            if spacedrones then
                for drone in vter(spacedrones) do
                    ---@type Hyperspace.SpaceDrone
                    drone = drone
                    if drone.deployed then

                        --print(drone.blueprint.name)
                        --print("Deployed: " .. tostring(drone.deployed))
                        --print("ID: " .. tostring(drone.iShipId))
                        --print("Boarder: " .. (drone:GetBoardingDrone() and "true" or "false"))
                        --print("Target: " .. (drone.destinationLocation and (drone.destinationLocation.x .. "/" .. drone.destinationLocation.y) or "nil"))
                        if drone:GetBoardingDrone() then
                            local boarder = drone:GetBoardingDrone()
                            --print("Location: " .. drone.currentLocation.x .. "/" .. drone.currentLocation.y)
                            --local otherShipManager = Hyperspace.ships(drone.destinationSpace)
                            local room = otherShipManager and otherShipManager.ship:GetSelectedRoomId(drone.currentLocation.x,
                                drone.currentLocation.y, false) or -1
                            --print("Room: " .. tostring(room))
                            --print("DestRoom: " .. tostring(otherShipManager.ship:GetSelectedRoomId(drone.destinationLocation.x, drone.destinationLocation.y, false)))

                            --If target is not set yet
                            if room == -1 and (not userdata_table(drone, "mods.lilyinno.dronetarget").target) then
                                --First, prioritize important rooms
                                local importantSystemList = {}
                                importantSystemList["weapons"] = true
                                importantSystemList["shields"] = true
                                importantSystemList["cloaking"] = true


                                local targets = {}
                                local targets2 = {}

                                local systems = otherShipManager.vSystemList

                                for system in vter(systems) do
                                    ---@type Hyperspace.ShipSystem
                                    system = system
                                    if importantSystemList[system.name] and not system:CompletelyDestroyed() then
                                        targets[#targets + 1] = system:GetRoomId()
                                    else
                                        targets2[#targets2 + 1] = system:GetRoomId()
                                    end
                                end

                                --room id
                                local target = nil
                                if #targets > 0 then
                                    target = targets[math.random(#targets)]
                                elseif #targets2 > 0 then
                                    target = targets2[math.random(#targets2)]
                                end

                                --local sys = otherShipManager:GetSystemInRoom(target or -1)
                                --print("SYSTEM1: " .. (sys and sys.name or "nil"))

                                --Check if other drones in flight have targets too and sync with them
                                for odrone in vter(spacedrones) do
                                    ---@type Hyperspace.SpaceDrone
                                    odrone = odrone
                                    if odrone ~= drone and odrone.deployed and
                                    odrone:GetBoardingDrone() and
                                    otherShipManager.ship:GetSelectedRoomId(odrone.currentLocation.x, odrone.currentLocation.y, false) == -1 and
                                    (userdata_table(odrone, "mods.lilyinno.dronetarget").target) then
                                        if userdata_table(odrone, "mods.lilyinno.dronetarget").target > -1 then
                                            target = userdata_table(odrone, "mods.lilyinno.dronetarget").target
                                        end

                                    end
                                end

                                --local sys = otherShipManager:GetSystemInRoom(target or -1)
                                --print("SYSTEM2: " .. (sys and sys.name or "nil"))

                                -- Sync with crew already on enemy ship
                                for crew in vter(otherShipManager.vCrewList) do
                                    ---@type Hyperspace.CrewMember
                                    crew = crew
                                    --print(crew.species, crew.iShipId, shipManager.iShipId)
                                    if crew.iShipId == shipManager.iShipId then
                                        if crew.iRoomId > -1 then
                                            for _, tgt in pairs(targets) do
                                                if tgt == crew.iRoomId then
                                                    target = crew.iRoomId
                                                end
                                            end
                                        end
                                    end
                                end
                                --]]

                                if target then
                                    drone.destinationLocation = otherShipManager:GetRoomCenter(target)
                                    local sys = otherShipManager:GetSystemInRoom(target)
                                    --print("SYSTEM: " .. (sys and sys.name or "nil"))
                                end


                                ---@diagnostic disable-next-line: need-check-nil
                                userdata_table(drone, "mods.lilyinno.dronetarget").target = target

                                --print("NewTarget: " .. (drone.destinationLocation and (drone.destinationLocation.x .. "/" .. drone.destinationLocation.y) or "nil"))
                                --print("NewDestRoom: " .. tostring(otherShipManager.ship:GetSelectedRoomId(drone.destinationLocation.x, drone.destinationLocation.y, false)))

                            end
                            if room == -1 and userdata_table(drone, "mods.lilyinno.dronetarget").target then
                                local target = userdata_table(drone, "mods.lilyinno.dronetarget").target
                                if target then
                                    drone.destinationLocation = otherShipManager:GetRoomCenter(target)
                                    drone.targetLocation = drone.destinationLocation
                                    drone.pointTarget = drone.destinationLocation
                                    if drone.currentSpace == drone.destinationSpace then
                                        local velocity = drone.speedVector
                                        local speed = math.sqrt(velocity.x * velocity.x + velocity.y + velocity.y)
                                        local pos = drone.currentLocation
                                        local tgt = drone.destinationLocation
                                        ---@type Hyperspace.Pointf
                                        local aim = tgt - pos
                                        aim = aim:Normalize()
                                        aim.x = aim.x * speed
                                        aim.y = aim.y * speed
                                        drone.speedVector = aim
                                    end
                                end
                                --print("NewTarget: " .. (drone.destinationLocation and (drone.destinationLocation.x .. "/" .. drone.destinationLocation.y) or "nil"))
                                --print("NewDestRoom: " .. tostring(otherShipManager.ship:GetSelectedRoomId(drone.destinationLocation.x, drone.destinationLocation.y, false)))
                            end
                        end
                    else
                        if drone:GetBoardingDrone() then
                            userdata_table(drone, "mods.lilyinno.dronetarget").target = nil
                        end
                    end

                end
            end
        end
    end
end)



script.on_internal_event(Defines.InternalEvents.GET_AUGMENTATION_VALUE, function(shipManager, augment, value)
    if shipManager and (augment == "AUTO_COOLDOWN" or augment == "SHIELD_RECHARGE") and (mods.lilyinno.hasAug(shipManager, "UPG_LILY_BATTERY_SURGE_OVERDRIVE") > 0 or mods.lilyinno.hasAug(shipManager, "EX_LILY_BATTERY_SURGE_OVERDRIVE") > 0) then
        mods.lilyinno.profiler.enter("aug_aug_val")
        local battery = shipManager.batterySystem
        if battery and battery.bTurnedOn then
            local level = battery.healthState.first
            if augment == "AUTO_COOLDOWN" then
                value = value + level * 0.075
            else
                value = value + level * 0.15
            end
        end
        mods.lilyinno.profiler.exit("aug_aug_val")
    end
    return Defines.Chain.CONTINUE, value
end)


script.on_internal_event(Defines.InternalEvents.GET_DODGE_FACTOR, function(shipManager, value)
    if value == 0 then
        return Defines.Chain.CONTINUE, value
    end
    if shipManager and (mods.lilyinno.hasAug(shipManager, "UPG_LILY_BATTERY_SURGE_OVERDRIVE") > 0 or mods.lilyinno.hasAug(shipManager, "EX_LILY_BATTERY_SURGE_OVERDRIVE") > 0) then
        local battery = shipManager.batterySystem

        if battery and battery.bTurnedOn then
            local level = battery.healthState.first

            if value > 0 then
                value = value + level * 5
            end

        end
    end
    return Defines.Chain.CONTINUE, value
end)

-- ============================================================
-- EARLY WARNING SYSTEM (sensors augment)
-- Displays edge-of-screen arrows showing the direction from which
-- incoming enemy projectiles will arrive before they reach the ship.
-- ============================================================

local SYS_SENSORS = Hyperspace.ShipSystem.NameToSystemId("sensors")

local EW_VISIBLE_W = 1280
local EW_VISIBLE_H = 720
local ewRealVisibleW = EW_VISIBLE_W
local threatArrow = nil

local function ew_hasAug(shipManager)
    return mods.lilyinno.hasAug(shipManager, "UPG_LILY_SENSORS_EARLYWARNING") > 0
        or mods.lilyinno.hasAug(shipManager, "EX_LILY_SENSORS_EARLYWARNING") > 0
end

local function ew_sensorsLevelOK(shipManager)
    if not mods.lilyinno.hasSystem(shipManager, SYS_SENSORS) then return false end
    local sys = shipManager:GetSystem(SYS_SENSORS)
    if not sys or sys:CompletelyDestroyed() then return false end
    return sys.healthState.second >= 2
end

-- Center of the ship in ship-local coordinates (bounding box of all rooms).
-- Cached per ship instance since room geometry is static during a battle.
local function ew_getShipCenterLocal(shipManager)
    local cached = userdata_table(shipManager, "mods.lilyinno.earlywarning")
    if cached.centerX ~= nil and cached.centerY ~= nil then
        return cached.centerX, cached.centerY
    end
    local graph = Hyperspace.ShipGraph.GetShipInfo(shipManager.iShipId)
    local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
    for room in vter(shipManager.ship.vRoomList) do
        ---@type Hyperspace.Room
        room = room
        local shape = graph:GetRoomShape(room.iRoomId)
        if shape.x < minX then minX = shape.x end
        if shape.y < minY then minY = shape.y end
        if shape.x + shape.w > maxX then maxX = shape.x + shape.w end
        if shape.y + shape.h > maxY then maxY = shape.y + shape.h end
    end
    local cx, cy = 0, 0
    if maxX >= minX and maxY >= minY then
        cx = (minX + maxX) * 0.5
        cy = (minY + maxY) * 0.5
    end
    cached.centerX = cx
    cached.centerY = cy
    return cx, cy
end

-- Where a ray from (ox,oy) toward (dx,dy) (normalized) exits the visible box
local function ew_rayExit(ox, oy, dx, dy)
    local tx = math.huge
    if dx > 0 then tx = (ewRealVisibleW - ox) / dx
    elseif dx < 0 then tx = (0 - ox) / dx end
    local ty = math.huge
    if dy > 0 then ty = (EW_VISIBLE_H - oy) / dy
    elseif dy < 0 then ty = (0 - oy) / dy end
    local t = math.min(tx, ty)
    if t == math.huge or t <= 0 then return nil end
    return ox + t * dx, oy + t * dy
end

local function ew_getArrowColor(proj)
    if userdata_table(proj, "mods.lilyinno.earlywarning").isDrone then
        return Graphics.GL_Color(1, 0.2, 1, 1)
    end
    local pType = proj:GetType()
    if pType == 3 then
        return Graphics.GL_Color(1, 0.25, 0.25, 1)
    elseif pType == 1 then
        return Graphics.GL_Color(1, 0.55, 0.15, 1)
    elseif pType == 6 then
        return Graphics.GL_Color(1, 0.85, 0.2, 1)
    elseif pType == 4 then
        return Graphics.GL_Color(0.75, 0.15, 1, 1)
    end
    return Graphics.GL_Color(1, 1, 1, 1)
end

local function ew_drawPrimitive(ex, ey, angleDeg, color)
    if not threatArrow then
        threatArrow = Hyperspace.Resources:CreateImagePrimitiveString("statusUI/lily_threat_arrow.png", -16, -16, 0, Graphics.GL_Color(1, 1, 1, 1), 1, false)
        threatArrow.textureAntialias = true
    end
    Graphics.CSurface.GL_PushMatrix()
    Graphics.CSurface.GL_Translate(ex, ey, 0)
    Graphics.CSurface.GL_Rotate(angleDeg + 180, 0, 0, 1)
    Graphics.CSurface.GL_SetColorTint(color)
    Graphics.CSurface.GL_RenderPrimitive(threatArrow)
    Graphics.CSurface.GL_RemoveColorTint()
    Graphics.CSurface.GL_PopMatrix()
end
local function ew_drawArrow(ex, ey, angleDeg, color)
    local outlineColor = Graphics.GL_Color(0.0, 0.0, 0.0, 1)
    local width = 6
    local shaftLen = 24
    local chevronLen = 16
    Graphics.CSurface.GL_PushMatrix()
    Graphics.CSurface.GL_Translate(ex, ey, 0)
    Graphics.CSurface.GL_Rotate(angleDeg + 180, 0, 0, 1)
    -- Shaft
    Graphics.CSurface.GL_DrawRect(-1, -(width / 2) - 1, shaftLen + 2, width + 2, outlineColor)
    -- Chevron head
    Graphics.CSurface.GL_PushMatrix()
    Graphics.CSurface.GL_Translate(shaftLen + width, 0, 0)
    Graphics.CSurface.GL_Rotate(-45 + 180, 0, 0, 1)
    Graphics.CSurface.GL_DrawRect(-1, -1, chevronLen + 2, width + 2, outlineColor)
    Graphics.CSurface.GL_Rotate(90, 0, 0, 1)
    Graphics.CSurface.GL_DrawRect(-1, -width - 1, chevronLen + 2, width + 2, outlineColor)
    Graphics.CSurface.GL_PopMatrix()
    -- Shaft
    Graphics.CSurface.GL_DrawRect(0, -(width / 2), shaftLen, width, color)
    -- Chevron head
    Graphics.CSurface.GL_PushMatrix()
    Graphics.CSurface.GL_Translate(shaftLen + width, 0, 0)
    Graphics.CSurface.GL_Rotate(-45 + 180, 0, 0, 1)
    Graphics.CSurface.GL_DrawRect(0, 0, chevronLen, width, color)
    Graphics.CSurface.GL_Rotate(90, 0, 0, 1)
    Graphics.CSurface.GL_DrawRect(0, -width, chevronLen, width, color)
    Graphics.CSurface.GL_PopMatrix()
    Graphics.CSurface.GL_PopMatrix()
end

-- Debug: long ray from the ship center toward the projectile's direction
local function ew_drawRay(originX, originY, angleDeg, color, length)
    Graphics.CSurface.GL_PushMatrix()
    Graphics.CSurface.GL_Translate(originX, originY, 0)
    Graphics.CSurface.GL_Rotate(angleDeg, 0, 0, 1)
    Graphics.CSurface.GL_DrawRect(0, -1, length, 2, color)
    Graphics.CSurface.GL_PopMatrix()
end

-- Tag drone-fired projectiles so they can be colored differently
script.on_internal_event(Defines.InternalEvents.DRONE_FIRE, function(projectile, spacedrone)
    if projectile then
        userdata_table(projectile, "mods.lilyinno.earlywarning").isDrone = true
    end
end)

local function intersect_ray_with_rect(origin, angle_rad, rect, offset)
    offset = offset or 0.0

    local x0, y0 = origin.x, origin.y
    local xmin, ymin, xmax, ymax = rect.xmin, rect.ymin, rect.xmax, rect.ymax

    local dx = math.cos(angle_rad)
    local dy = math.sin(angle_rad)

    local candidates = {}
    local eps = 1e-9

    -- Check Left Edge (x = xmin)
    if math.abs(dx) > eps then
        local t = (xmin - x0) / dx
        if t >= 0 then
            local y_hit = y0 + t * dy
            if y_hit >= ymin and y_hit <= ymax then
                table.insert(candidates, {t = t, x = xmin, y = y_hit})
            end
        end
    end

    -- Check Right Edge (x = xmax)
    if math.abs(dx) > eps then
        local t = (xmax - x0) / dx
        if t >= 0 then
            local y_hit = y0 + t * dy
            if y_hit >= ymin and y_hit <= ymax then
                table.insert(candidates, {t = t, x = xmax, y = y_hit})
            end
        end
    end

    -- Check Bottom Edge (y = ymax)
    if math.abs(dy) > eps then
        local t = (ymax - y0) / dy
        if t >= 0 then
            local x_hit = x0 + t * dx
            if x_hit >= xmin and x_hit <= xmax then
                table.insert(candidates, {t = t, x = x_hit, y = ymax})
            end
        end
    end

    -- Check Top Edge (y = ymin)
    if math.abs(dy) > eps then
        local t = (ymin - y0) / dy
        if t >= 0 then
            local x_hit = x0 + t * dx
            if x_hit >= xmin and x_hit <= xmax then
                table.insert(candidates, {t = t, x = x_hit, y = ymin})
            end
        end
    end

    -- No intersection
    if #candidates == 0 then
        return nil, nil
    end

    -- Sort by distance (smallest t = closest intersection)
    table.sort(candidates, function(a, b)
        return a.t < b.t
    end)

    local hit = candidates[1]
    local t_hit = hit.t
    local x_hit = hit.x
    local y_hit = hit.y

    -- Apply offset towards the origin
    if offset > 0 then
        local t_offset = t_hit - offset
        if t_offset < 0 then
            t_offset = 0  -- clamp to origin so we don't overshoot
        end
        x_hit = x0 + t_offset * dx
        y_hit = y0 + t_offset * dy
    end

    return x_hit, y_hit
end

script.on_render_event(Defines.RenderEvents.MOUSE_CONTROL, function()
    mods.lilyinno.profiler.enter("ew_render")
    local commandGui = Hyperspace.App.gui
    local shipManager = Hyperspace.ships.player
    if shipManager and ew_hasAug(shipManager) and ew_sensorsLevelOK(shipManager)
        and not (commandGui.event_pause or commandGui.menu_pause) then

        local spaceManager = Hyperspace.App.world.space
        if spaceManager and spaceManager.projectiles then
            local cApp = Hyperspace.Global.GetInstance():GetCApp()
            local combatControl = cApp.gui.combatControl
            -- Projectiles in spaceManager are positioned in the player's ship-space.
            -- Screen coords = ship-space + playerShipPosition.
            local playerOriginX = combatControl.playerShipPosition.x
            local playerOriginY = combatControl.playerShipPosition.y
            local centerLocalX, centerLocalY = ew_getShipCenterLocal(shipManager)
            local playerCenterX = playerOriginX + centerLocalX
            local playerCenterY = playerOriginY + centerLocalY
            local sensorLevel = shipManager:GetSystem(SYS_SENSORS):GetEffectivePower()
            ewRealVisibleW = EW_VISIBLE_W
            if Hyperspace.ships.enemy then
                ewRealVisibleW = combatControl.position.x +  0.5 * combatControl.targetPosition.x
            end

            -- DEBUG
            --print(string.format("[EW] lvl=%d origin=(%.1f,%.1f) centerLocal=(%.1f,%.1f) playerCenter=(%.1f,%.1f)",
            --    sensorLevel, playerOriginX, playerOriginY, centerLocalX, centerLocalY, playerCenterX, playerCenterY))
            if sensorLevel >= 2 then
                for proj in vter(spaceManager.projectiles) do
                    ---@type Hyperspace.Projectile
                    proj = proj
                    if proj and proj.position and proj.ownerId ~= shipManager.iShipId
                        and proj.destinationSpace == shipManager.iShipId then
                        if proj:GetType() == 5 then
                            -- DEBUG
                            --print("[EW] skipped beam (type=5)")
                        else
                            local inEnemySpace = proj.currentSpace == (1 - shipManager.iShipId)
                            local px = proj.position.x + playerOriginX
                            local py = proj.position.y + playerOriginY
                            local inVisibleBox = px >= 0 and px <= ewRealVisibleW and py >= 0 and py <= EW_VISIBLE_H
                            local show = inEnemySpace or (proj.currentSpace == shipManager.iShipId and not inVisibleBox and not (proj.passedTarget or proj.missed))
                            -- DEBUG
                            --print(string.format("[EW] proj type=%d owner=%d cur=%d dest=%d pos=(%.1f,%.1f) screen=(%.1f,%.1f) heading=%s entryAngle=%s target=(%s,%s) inEnemy=%s inBox=%s show=%s",
                                -- proj:GetType(), proj.ownerId, proj.currentSpace, proj.destinationSpace,
                                -- proj.position.x, proj.position.y, px, py,
                                -- tostring(proj.heading), tostring(proj.entryAngle),
                                -- proj.target and tostring(proj.target.x) or "nil",
                                -- proj.target and tostring(proj.target.y) or "nil",
                                -- tostring(inEnemySpace), tostring(inVisibleBox), tostring(show)))
                            if show then
                                -- Origin: ship center at lvl 2, impact point at lvl 3+
                                local originX, originY
                                if sensorLevel >= 3 and proj.target then
                                    originX = playerOriginX + proj.target.x
                                    originY = playerOriginY + proj.target.y
                                else
                                    originX = playerCenterX
                                    originY = playerCenterY
                                end

                                -- Direction: atan in player space, entryAngle in enemy space
                                local angleDeg
                                if proj.currentSpace == shipManager.iShipId then
                                    local dx = px - originX
                                    local dy = py - originY
                                    local len = math.sqrt(dx * dx + dy * dy)
                                    if len > 0.001 then
                                        angleDeg = math.atan(dy, dx) * 180 / math.pi
                                    end
                                else
                                    if proj.entryAngle == -1 then
                                        proj.entryAngle = math.random(360)
                                    end
                                    angleDeg = proj.entryAngle
                                end

                                local originOnScreen = originX > 0 and originX < ewRealVisibleW and originY > 0 and originY < EW_VISIBLE_H
                                if originOnScreen then
                                    local angleRad = math.rad(angleDeg)
                                    local dx = math.cos(angleRad)
                                    local dy = math.sin(angleRad)
                                    local origin = {x = originX, y = originY}
                                    local rect = {xmin = 0, ymin = 0, xmax = ewRealVisibleW, ymax = EW_VISIBLE_H}

                                    local xhit, yhit = intersect_ray_with_rect(origin, angleRad, rect, 30)

                                    --print(originX, originY, angleRad, xhit, yhit)

                                    if angleDeg and xhit and yhit then
                                        -- DEBUG
                                        -- print(string.format("[EW] origin=(%.1f,%.1f) angle=%.1fdeg",
                                        -- originX, originY, angleDeg))
                                        ew_drawPrimitive(xhit, yhit, angleDeg, ew_getArrowColor(proj))
                                        -- if sensorLevel >= 3 then
                                        --     ew_drawArrow(originX, originY, angleDeg, ew_getArrowColor(proj))
                                        -- else
                                        --     local rad = math.rad(angleDeg)
                                        --     local ex, ey = ew_rayExit(originX, originY, math.cos(rad), math.sin(rad))
                                        --     if ex then
                                        --         local rayLen = math.sqrt((ex - originX) ^ 2 + (ey - originY) ^ 2)
                                        --         ew_drawRay(originX, originY, angleDeg, ew_getArrowColor(proj), rayLen)
                                        --     end
                                        -- end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    mods.lilyinno.profiler.exit("ew_render")
end, function() end)
