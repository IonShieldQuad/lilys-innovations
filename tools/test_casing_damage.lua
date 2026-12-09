-- Harness: does Reinforced Casing touch repairs?
-- Loads the real lily_aux_reactor.lua against a stub engine, then fires the
-- SYSTEM_ADD_DAMAGE handler with a negative amount (a repair) and a positive one.
-- Prints the distribution of returned amounts with and without the casing augment.

local ROOT = "H:/Misc/lilys-innovations/data/scripts_lily/lily_aux_reactor.lua"

local handlers = {}

-- Defines: every key resolves to a stable, distinct number
local function enumTable()
    local t, n = {}, 0
    return setmetatable(t, { __index = function(tbl, k)
        n = n + 1
        tbl[k] = n
        return n
    end })
end

Defines = {
    InternalEvents = enumTable(),
    RenderEvents = enumTable(),
    CrewStat = enumTable(),
    Chain = { CONTINUE = 0 },
}

local function noop() end
local function stubTable()
    return setmetatable({}, { __index = function() return noop end, __newindex = function(t, k, v) rawset(t, k, v) end })
end

local HAS_CASING = false
local shared_state = { stability = 100, controlRod = 50, rodTarget = 50, heat = 300, water = 100 }

mods = {
    multiverse = {
        userdata_table = function() return shared_state end,
        time_increment = function() return 0.016 end,
        vter = function(x) return x end,
        systemIcons = {},
        register_system_icon = function() return {} end,
    },
    lilyinno = {
        hasSystem = function() return true end,
        hasAug = function(_, name)
            if not HAS_CASING then return 0 end
            if name == "UPG_LILY_REACTOR_CASING" or name == "EX_LILY_REACTOR_CASING" then return 1 end
            return 0
        end,
        profiler = { enter = noop, exit = noop },
        checkVarsOK = function() return false end,
        getAugValue = function() return 0 end,
    },
}

Hyperspace = setmetatable({
    ShipSystem = { NameToSystemId = function() return 21 end },
    playerVariables = {},
    ships = function() return { iShipId = 0 } end,
    Blueprints = stubTable(),
    Sounds = stubTable(),
    Point = function(x, y) return { x = x, y = y } end,
    Pointf = function(x, y) return { x = x, y = y } end,
}, { __index = function() return noop end })

script = {
    on_internal_event = function(ev, fn) handlers[ev] = fn end,
    on_render_event = function() end,
    on_init = function() end,
}

Graphics = stubTable()
Sound = stubTable()

assert(loadfile(ROOT))()

local addDamage = handlers[Defines.InternalEvents.SYSTEM_ADD_DAMAGE]
assert(addDamage, "SYSTEM_ADD_DAMAGE handler did not register")

local function fakeSys()
    return {
        GetId = function() return 21 end,
        _shipObj = { iShipId = 0 },
    }
end

-- count how each amount survives the handler
local function sweep(amount, trials)
    local zero, scaled, other = 0, 0, 0
    for _ = 1, trials do
        shared_state.stability = 100
        local chain, got = addDamage(fakeSys(), nil, amount)
        assert(chain == Defines.Chain.CONTINUE, "handler broke the chain")
        if got == 0 then zero = zero + 1
        elseif got == amount * 0.7 then scaled = scaled + 1
        elseif got == amount then other = other + 1
        else zero = zero or 0; other = other + 1 end
    end
    return zero, scaled, other
end

local TRIALS = 2000
print(string.format("%-8s %-8s | %6s %6s %6s", "casing", "amount", "zeroed", "x0.7", "asis"))
for _, casing in ipairs({ false, true }) do
    HAS_CASING = casing
    for _, amount in ipairs({ -40, 40 }) do
        local z, s, a = sweep(amount, TRIALS)
        print(string.format("%-8s %-8s | %6d %6d %6d", tostring(casing), tostring(amount), z, s, a))
    end
end
