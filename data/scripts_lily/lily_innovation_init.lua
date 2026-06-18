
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
--
-- Cache profiling: mods.lilyinno._cacheStats.enabled = true
-- Report: mods.lilyinno.getCacheStats()
-- =============================================================
mods.lilyinno._shipCache = {
    [0] = {},
    [1] = {},
}

mods.lilyinno.resetShipCache = function(shipId)
    mods.lilyinno._shipCache[shipId] = {}
end

mods.lilyinno._cacheStats = {
    enabled = false,
    hits    = 0,
    misses  = 0,
}

local function _cacheHit()
    local s = mods.lilyinno._cacheStats
    s.hits = s.hits + 1
end

local function _cacheMiss()
    local s = mods.lilyinno._cacheStats
    s.misses = s.misses + 1
end

mods.lilyinno.getCacheStats = function()
    local s = mods.lilyinno._cacheStats
    local total = s.hits + s.misses
    local rate = total > 0 and math.floor(s.hits / total * 100 + 0.5) or 0
    return {
        hits = s.hits, misses = s.misses, total = total,
        hitRate = rate,
    }
end

--- Cached HasSystem. Returns true if the ship has the given system.
mods.lilyinno.hasSystem = function(shipManager, sysId)
    if not shipManager then return false end
    local cache = mods.lilyinno._shipCache[shipManager.iShipId]
    if not cache then return shipManager:HasSystem(sysId) end
    local key = "s" .. sysId
    local cached = cache[key]
    if cached ~= nil then
        if mods.lilyinno._cacheStats.enabled then _cacheHit() end
        return cached
    end
    if mods.lilyinno._cacheStats.enabled then _cacheMiss() end
    cache[key] = shipManager:HasSystem(sysId)
    return cache[key]
end

--- Cached HasAugmentation. Returns integer count (0 or more).
mods.lilyinno.hasAug = function(shipManager, augName)
    if not shipManager then return 0 end
    local cache = mods.lilyinno._shipCache[shipManager.iShipId]
    if not cache then return shipManager:HasAugmentation(augName) end
    local key = "a" .. augName
    local cached = cache[key]
    if cached ~= nil then
        if mods.lilyinno._cacheStats.enabled then _cacheHit() end
        return cached
    end
    if mods.lilyinno._cacheStats.enabled then _cacheMiss() end
    cache[key] = shipManager:HasAugmentation(augName)
    return cache[key]
end

--- Cached GetAugmentationValue. Returns float value.
mods.lilyinno.getAugValue = function(shipManager, augName)
    if not shipManager then return 0.0 end
    local cache = mods.lilyinno._shipCache[shipManager.iShipId]
    if not cache then return shipManager:GetAugmentationValue(augName) end
    local key = "v" .. augName
    local cached = cache[key]
    if cached ~= nil then
        if mods.lilyinno._cacheStats.enabled then _cacheHit() end
        return cached
    end
    if mods.lilyinno._cacheStats.enabled then _cacheMiss() end
    cache[key] = shipManager:GetAugmentationValue(augName)
    return cache[key]
end

--- Cached HasEquipment. Returns integer count (0 or more).
mods.lilyinno.hasEquip = function(shipManager, equipName)
    if not shipManager then return 0 end
    local cache = mods.lilyinno._shipCache[shipManager.iShipId]
    if not cache then return shipManager:HasEquipment(equipName) end
    local key = "e" .. equipName
    local cached = cache[key]
    if cached ~= nil then
        if mods.lilyinno._cacheStats.enabled then _cacheHit() end
        return cached
    end
    if mods.lilyinno._cacheStats.enabled then _cacheMiss() end
    cache[key] = shipManager:HasEquipment(equipName)
    return cache[key]
end

-- By-ID variants: take shipId (0 or 1) instead of shipManager.
-- Avoids Hyperspace.ships() call on cache hit -- only fetches shipManager on miss.

mods.lilyinno.hasSystemById = function(shipId, sysId)
    local cache = mods.lilyinno._shipCache[shipId]
    if not cache then return false end
    local key = "s" .. sysId
    local cached = cache[key]
    if cached ~= nil then
        if mods.lilyinno._cacheStats.enabled then _cacheHit() end
        return cached
    end
    if mods.lilyinno._cacheStats.enabled then _cacheMiss() end
    local shipManager = Hyperspace.ships(shipId)
    if not shipManager then cache[key] = false; return false end
    cache[key] = shipManager:HasSystem(sysId)
    return cache[key]
end

mods.lilyinno.hasAugById = function(shipId, augName)
    local cache = mods.lilyinno._shipCache[shipId]
    if not cache then return 0 end
    local key = "a" .. augName
    local cached = cache[key]
    if cached ~= nil then
        if mods.lilyinno._cacheStats.enabled then _cacheHit() end
        return cached
    end
    if mods.lilyinno._cacheStats.enabled then _cacheMiss() end
    local shipManager = Hyperspace.ships(shipId)
    if not shipManager then cache[key] = 0; return 0 end
    cache[key] = shipManager:HasAugmentation(augName)
    return cache[key]
end

mods.lilyinno.getAugValueById = function(shipId, augName)
    local cache = mods.lilyinno._shipCache[shipId]
    if not cache then return 0.0 end
    local key = "v" .. augName
    local cached = cache[key]
    if cached ~= nil then
        if mods.lilyinno._cacheStats.enabled then _cacheHit() end
        return cached
    end
    if mods.lilyinno._cacheStats.enabled then _cacheMiss() end
    local shipManager = Hyperspace.ships(shipId)
    if not shipManager then cache[key] = 0.0; return 0.0 end
    cache[key] = shipManager:GetAugmentationValue(augName)
    return cache[key]
end

mods.lilyinno.hasEquipById = function(shipId, equipName)
    local cache = mods.lilyinno._shipCache[shipId]
    if not cache then return 0 end
    local key = "e" .. equipName
    local cached = cache[key]
    if cached ~= nil then
        if mods.lilyinno._cacheStats.enabled then _cacheHit() end
        return cached
    end
    if mods.lilyinno._cacheStats.enabled then _cacheMiss() end
    local shipManager = Hyperspace.ships(shipId)
    if not shipManager then cache[key] = 0; return 0 end
    cache[key] = shipManager:HasEquipment(equipName)
    return cache[key]
end
-- Wire cache stats into profiler auto-report/reset
if mods.lilyinno.profiler then
    mods.lilyinno.profiler._onReport = function()
        local s = mods.lilyinno.getCacheStats()
        if s.total > 0 then
            print(string.format("[CACHE] hits=%d  misses=%d  total=%d  hit-rate=%d%%",
                s.hits, s.misses, s.total, s.hitRate))
        end
    end
    mods.lilyinno.profiler._onReset = function()
        mods.lilyinno._cacheStats.hits = 0
        mods.lilyinno._cacheStats.misses = 0
    end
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
