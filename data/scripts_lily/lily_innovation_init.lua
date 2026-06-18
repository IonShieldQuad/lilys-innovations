
if not mods.lilyinno then
    mods.lilyinno = {}
end

local time_increment = mods.multiverse.time_increment

mods.lilyinno.varsOK = false
mods.lilyinno.startOk = false
mods.lilyinno.startTimer = 0

mods.lilyinno.checkVarsOK = function ()
    if mods.lilyinno.varsOK then return true end
    if Hyperspace.playerVariables and Hyperspace.playerVariables["mods_lilyinno_init_check"] == 1 then
        mods.lilyinno.varsOK = true
        return true
    end
    return false
end

mods.lilyinno.checkStartOK = function()
    return mods.lilyinno.startOk
end

script.on_init(function(newGame)
    mods.lilyinno.varsOK = false
    if newGame then
        Hyperspace.playerVariables["mods_lilyinno_init_check"] = 1
    end
    mods.lilyinno.startOk = false
    mods.lilyinno.startTimer = 0
end)

-- =============================================================
-- Centralized ship cache for expensive C++ bridge calls
-- Reset each SHIP_LOOP per ship. Lazy population on first access.
-- =============================================================
mods.lilyinno._shipCache = {
    [0] = {},
    [1] = {},
}

mods.lilyinno.resetShipCache = function(shipId)
    mods.lilyinno._shipCache[shipId] = {}
end

--- Cached HasSystem. Returns true if the ship has the given system.
mods.lilyinno.hasSystem = function(shipManager, sysId)
    if not shipManager then return false end
    local cache = mods.lilyinno._shipCache[shipManager.iShipId]
    if not cache then return shipManager:HasSystem(sysId) end
    local key = "s" .. sysId
    if cache[key] ~= nil then return cache[key] end
    cache[key] = shipManager:HasSystem(sysId)
    return cache[key]
end

--- Cached HasAugmentation. Returns integer count (0 or more).
mods.lilyinno.hasAug = function(shipManager, augName)
    if not shipManager then return 0 end
    local cache = mods.lilyinno._shipCache[shipManager.iShipId]
    if not cache then return shipManager:HasAugmentation(augName) end
    local key = "a" .. augName
    if cache[key] ~= nil then return cache[key] end
    cache[key] = shipManager:HasAugmentation(augName)
    return cache[key]
end

--- Cached GetAugmentationValue. Returns float value.
mods.lilyinno.getAugValue = function(shipManager, augName)
    if not shipManager then return 0.0 end
    local cache = mods.lilyinno._shipCache[shipManager.iShipId]
    if not cache then return shipManager:GetAugmentationValue(augName) end
    local key = "v" .. augName
    if cache[key] ~= nil then return cache[key] end
    cache[key] = shipManager:GetAugmentationValue(augName)
    return cache[key]
end

--- Cached HasEquipment. Returns integer count (0 or more).
mods.lilyinno.hasEquip = function(shipManager, equipName)
    if not shipManager then return 0 end
    local cache = mods.lilyinno._shipCache[shipManager.iShipId]
    if not cache then return shipManager:HasEquipment(equipName) end
    local key = "e" .. equipName
    if cache[key] ~= nil then return cache[key] end
    cache[key] = shipManager:HasEquipment(equipName)
    return cache[key]
end


script.on_internal_event(Defines.InternalEvents.SHIP_LOOP, function(shipManager)
    -- Reset per-ship cache at the start of each frame
    if shipManager then
        mods.lilyinno.resetShipCache(shipManager.iShipId)
    end

    --print("ok", mods.lilyinno.checkStartOK())
    --print("t", mods.lilyinno.startTimer.currTime)
    if mods.lilyinno.profiler and mods.lilyinno.profiler.enabled and shipManager and shipManager.iShipId == 0 then mods.lilyinno.profiler.tick() end
    if shipManager and shipManager.iShipId == 0 and mods.lilyinno.checkVarsOK() and mods.lilyinno.startOk == false then
        mods.lilyinno.startTimer = (mods.lilyinno.startTimer or 0) + time_increment()

        if mods.lilyinno.startTimer > 0.5 then
            mods.lilyinno.startOk = true
        end
    end

end)

---Source: https://gist.github.com/cpeosphoros/0aa286c6b39c1e452d9aa15d7537ac95
mods.lilyinno.deepCopy = function(value, cache, promises, copies)
    cache    = cache or {}
    promises = promises or {}
    copies   = copies or {}
    local copy
    if type(value) == 'table' then
        if (cache[value]) then
            copy = cache[value]
        else
            promises[value] = promises[value] or {}
            copy = {}
            for k, v in next, value, nil do
                local nKey     = promises[k] or mods.lilyinno.deepCopy(k, cache, promises, copies)
                local nValue   = promises[v] or mods.lilyinno.deepCopy(v, cache, promises, copies)
                copies[nKey]   = type(k) == "table" and k or nil
                copies[nValue] = type(v) == "table" and v or nil
                copy[nKey]     = nValue
            end
            local mt = getmetatable(value)
            if mt then
                setmetatable(copy, mt.__immutable and mt or mods.lilyinno.deepCopy(mt, cache, promises, copies))
            end
            cache[value] = copy
        end
    else -- number, string, boolean, etc
        copy = value
    end
    for k, v in pairs(copies) do
        if k == cache[v] then
            copies[k] = nil
        end
    end
    local function correctRec(tbl)
        if type(tbl) ~= "table" then return tbl end
        if copies[tbl] and cache[copies[tbl]] then
            return cache[copies[tbl]]
        end
        local new = {}
        for k, v in pairs(tbl) do
            local oldK = k
            k, v = correctRec(k), correctRec(v)
            if k ~= oldK then
                tbl[oldK] = nil
                new[k] = v
            else
                tbl[k] = v
            end
        end
        for k, v in pairs(new) do
            tbl[k] = v
        end
        return tbl
    end
    correctRec(copy)
    return copy
end
--return mods.lilyinno.deepCopy
