-- ============================================================
-- AUX. REACTOR — the sound bed
-- ============================================================
-- The old voice was a pulse: a single sample retriggered every few seconds,
-- which reads as an alarm clock in a room you are supposed to forget.  This
-- one is a continuous machine that happens to be made of five layers:
--
--   core    the fission hum; its pitch is the reactor's pitch
--   mains   the electrical hum of the bus the reactor is feeding
--   flow    coolant moving through the loop
--   pump    the circulation pump's motor, only while it is actually running
--   strain  the structural complaint of a plant outside its envelope
--
-- WHY A LADDER OF FILES.  The engine cannot repitch or re-level a sound that
-- is already playing, so every continuous value is quantised onto a ladder of
-- pre-rendered files (tools/gen_reactor_bed.py).  Each file is exactly one
-- 4.00 s cycle, phase-locked to that period: the Lua picks the nearest rung
-- and retriggers it at its own length, so a layer can appear, vanish or change
-- pitch and the restart lands on the same phase as the layers around it.
-- Because fission spans 0.01x to 100x of FISSION_DANGER, every ladder is
-- log-spaced -- a linear ladder would spend all its rungs in the top decade.
--
-- Volumes are baked into the files.  PlaySoundMix's volume argument lives on
-- the same 0..10 scale as the XML, which is not ours to reinterpret; passing
-- -1 keeps the XML's own value, so the game's SFX slider and the mute toggle
-- both still mean what the player expects.
--
-- Damage.  A failing plant cannot be distorted after the fact -- the engine
-- mixes separate files -- so every stem ships clean and in three damaged
-- twins, and the swap happens at a cycle boundary, where it costs nothing.
-- ============================================================

mods.lilyinno = mods.lilyinno or {}
mods.lilyinno.auxreactorAudio = mods.lilyinno.auxreactorAudio or {}

local AB = mods.lilyinno.auxreactorAudio
local C = (mods.lilyinno.auxreactor and mods.lilyinno.auxreactor.constants) or {}

local DANGER = C.FISSION_DANGER or 5000
local STABILITY_MAX = C.STABILITY_MAX or 100
local MAX_WATER = C.MAX_WATER or 100
local STALL_TEMP = C.STALL_TEMP or 100

local LOG10 = 1 / math.log(10)
local CYCLE = 4.0

AB.PREFIX = "lily_aux_"
AB.CYCLE = CYCLE
AB.MUTE_VAR = "lily_aux_reactor_sounds_disabled"

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-- Rung ladders, in file order.  The marks are the values each rung was
-- rendered at, so picking is "nearest mark" and not a formula that could
-- drift away from the generator.
AB.ladder = {
    core = { "core_0", "core_1", "core_2", "core_3", "core_4", "core_5", "core_6", "core_7" },
    mains = { "mains_0", "mains_1", "mains_2", "mains_3", "mains_4" },
    flow = { "flow_0", "flow_1", "flow_2", "flow_3", "flow_4" },
    pump = { "pump_0", "pump_1", "pump_2", "pump_3", "pump_4" },
    strain = { "strain_0", "strain_1", "strain_2" },
}

AB.marks = {
    -- fission / FISSION_DANGER, 10^(-2 + 4*i/7)
    core = { 0.01, 0.0373, 0.139, 0.518, 1.93, 7.20, 26.8, 100.0 },
    mains = { 0.20, 0.40, 0.60, 0.80, 1.00 },  -- share of available power drawn
    flow = { 0.20, 0.40, 0.60, 0.80, 1.00 },   -- coolant inventory
    pump = { 0.30, 0.475, 0.65, 0.825, 1.00 }, -- pump speed
    strain = { 45.0, 70.0, 95.0 },  -- severity (STABILITY_MAX - stability)
}

--- 1..n.  Mirrors the generator's own rung_index().
--- "nearest" for the two ladders whose rung is a character (the core's pitch,
--- the strain's timbre); "floor" for the three whose rung is only a level --
--- those round down, because a bed that suddenly gets louder than the state it
--- describes is worse than one that lags a rung behind it.
local function pick(stem, value, mode)
    local marks = AB.marks[stem]
    local at = 1
    if mode == "floor" then
        for i = 1, #marks do
            if value >= marks[i] then at = i end
        end
    else
        local best = math.huge
        for i = 1, #marks do
            local d = math.abs(value - marks[i])
            if d < best then
                best, at = d, i
            end
        end
    end
    return AB.ladder[stem][at]
end

--- 0 = healthy, 1..3 = damaged twin to play instead of the clean stem.
--- Minor damage is a tier, not a rounding error: she wanted a hurt core to
--- sound hurt the moment it is hurt.
local function damage_tier(health, maxHealth)
    maxHealth = maxHealth or 1
    if maxHealth <= 0 then return 0 end
    local sev = 1 - (health or maxHealth) / maxHealth
    if sev <= 0.15 then return 0 end
    if sev <= 0.45 then return 1 end
    if sev <= 0.80 then return 2 end
    return 3
end

-- Only the core and the mains ship damaged twins: those are where a failure
-- actually sounds.  The other three layers fall back to their clean rung.
local HAS_TWIN = { core = true, mains = true }

local function withTier(stem, name, tier)
    if tier <= 0 or not HAS_TWIN[stem] then return name end
    return name .. "_d" .. tier
end

local function sound(name)
    Hyperspace.Sounds:PlaySoundMix(AB.PREFIX .. name, -1, false)
end

function AB.muted()
    local v = Hyperspace.metaVariables[AB.MUTE_VAR]
    return v and v > 0
end

--- Reset every timer, so re-entering the bed (unmute, reboot, repower) starts
--- on a clean cycle instead of mid-way through a stale one.
local function reset(a)
    a.bedT, a.geigerT, a.breachT = 0, 0, 0
end

--- Pick the five layers for the cycle that is about to start.
local function pick_layers(state, ctx, tier)
    local ratio = clamp((state.fission or 0) / DANGER, 0.01, 100.0)
    local load = ctx.maxPwr > 0 and clamp(ctx.pwr / ctx.maxPwr, 0.0, 1.0) or 0.0
    local water = clamp((state.water or 0) / MAX_WATER, 0.0, 1.0)
    local stab = state.stability or STABILITY_MAX
    local layers = {
        withTier("core", pick("core", ratio), tier),
        withTier("mains", pick("mains", load, "floor"), tier),
        withTier("flow", pick("flow", water, "floor"), tier),
    }
    if load > 0.05 and not state.pumpStalled then
        layers[#layers + 1] = withTier("pump", pick("pump", load, "floor"), tier)
    end
    if stab < 80 then
        -- the strain ladder's marks are stabilities; severity is what grows
        layers[#layers + 1] = withTier("strain", pick("strain", STABILITY_MAX - stab), tier)
    end
    return layers
end

--- Called once per tick from updateFx, which already knows the tick's heat,
--- fission and danger zone.  Kept in one place so every cadence below is
--- visible together.
--- @param state table reactor state (holds the timers)
--- @param dt number seconds since the last tick
--- @param ctx table { pwr, maxPwr, health, maxHealth, zone }
function AB.update(state, dt, ctx)
    local a = state.audio
    if not a then
        a = {}
        state.audio = a
        reset(a)
    end

    if AB.muted() then
        reset(a)
        return
    end

    local tier = damage_tier(ctx.health, ctx.maxHealth)

    -- ---- the bed: five layers, one cycle ----
    a.bedT = a.bedT - dt
    if a.bedT <= 0 then
        a.bedT = a.bedT + CYCLE
        if a.bedT <= 0 then a.bedT = CYCLE end
        for _, name in ipairs(pick_layers(state, ctx, tier)) do
            sound(name)
        end
    end

    -- ---- the counter: cadence is the fission rate, logarithmically ----
    -- 0.7 s at criticality, ~5.5 s in a cold core, ~0.09 s in a runaway --
    -- clamped so it never becomes a solid tone.
    a.geigerT = a.geigerT - dt
    if a.geigerT <= 0 then
        local ratio = clamp((state.fission or 0) / DANGER, 0.01, 100.0)
        local iv = clamp(0.7 * (10 ^ (-0.45 * math.log(ratio) * LOG10)), 0.03, 6.0)
        a.geigerT = iv * (0.85 + 0.3 * math.random())
        sound("geiger_tick")
    end

    -- ---- the leak: an external survey meter, not the ship's own counter ----
    -- A damaged core that is also hot is emitting into the compartment; the
    -- meter reads that, so it is a different voice at a fixed, pinned rate.
    -- A damaged core is a hazard; a damaged core that is also hot is emitting
    -- into the compartment.  The meter only runs for the second case, because
    -- that is when there is something outside the core to measure.
    local leaking = tier >= 2 or (tier >= 1 and (ctx.heat or 0) > STALL_TEMP)
    a.breachT = a.breachT - dt
    if a.breachT <= 0 then
        if leaking then
            a.breachT = CYCLE
            sound("breach")
        else
            a.breachT = 0.5
        end
    end

    -- ---- alarms: two stages, and both stop the moment the plant is calm ----
    -- 1.52 s warning every 2.4 s; 4.00 s critical every 5.0 s (the file is
    -- 4 s long, so it is separated by a whole second of silence).
    if ctx.zone >= 6 or state.destabilized then
        a.warnGo = 0
        a.critGo = (a.critGo or 0) - dt
        if a.critGo <= 0 then
            a.critGo = 5.0
            sound("crit")
        end
    elseif ctx.zone >= 5 then
        a.warnGo = (a.warnGo or 0) - dt
        if a.warnGo <= 0 then
            a.warnGo = 2.4
            sound("warn")
        end
    else
        a.warnGo, a.critGo = 0, 0
    end
end

--- Explicit silence, used when the core is dead or unpowered: the absence of
--- the bed is the signal.
function AB.stop(state)
    if state and state.audio then reset(state.audio) end
end

return AB
