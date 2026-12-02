-- aux reactor sound bed: five layers, each a ladder of pre-rendered loops
-- the engine can't repitch a playing channel; loop="true" in sounds.xml is the only real loop

mods.lilyinno = mods.lilyinno or {}
mods.lilyinno.auxreactorAudio = mods.lilyinno.auxreactorAudio or {}

local AB = mods.lilyinno.auxreactorAudio
local C = (mods.lilyinno.auxreactor and mods.lilyinno.auxreactor.constants) or {}

local DANGER = C.FISSION_DANGER or 5000
local STABILITY_MAX = C.STABILITY_MAX or 100
local MAX_WATER = C.MAX_WATER or 100
local STALL_TEMP = C.STALL_TEMP or 100
local MIN_FISSION = C.MIN_FISSION or 0.1

-- fission -> clicks a second
local GEIGER_RUNGS = {
    { 100,   10 },
    { 500,   12 },
    { 1500,  14 },
    { 4000,  16 },
    { 7000,  24 },
    { 15000, 60 },
    { 30000, 140 },
    { 50000, 400 },
}
local GEIGER_CONTINUOUS = GEIGER_RUNGS[1][1]   -- where the trains take over from single clicks

local GEIGER_TICK_GAIN = 0.72      -- single clicks: audible, not an alarm
local GEIGER_QUIET = 0.72          -- first train, level with the tick it replaces
local GEIGER_BAND = 600            -- where the counter has settled into a rate
local GEIGER_TRIM = 0.10           -- calibrated against the bed at its own level
local GEIGER_WORKING = 0.40        -- gain across the band the plant is expected to hold
local GEIGER_WORK_TOP = 4000
local GEIGER_SCREAM = 50000        -- full voice
local GEIGER_LOUD = 1.00

local ALARM_STAB = 40              -- stability: the label ladder's warning line
local ALARM_STAB_CRIT = 25
local ALARM_FISSION = 1.00         -- share of FISSION_DANGER that trips the horn (1.0 = the safe limit)
local ALARM_FISSION_CRIT = 4.00
local ALARM_ZONE = 5               -- heat zone id: 5 = red/danger, 6 = meltdown
local ALARM_COOLDOWN = 5.5         -- seconds between one-shot alarms

local LOG10 = 1 / math.log(10)
local CYCLE = 4.0

AB.PREFIX = "lily_aux_"
AB.CYCLE = CYCLE
AB.VOLUME_VAR = "lily_aux_reactor_volume"   -- 0..11, 10 = the calibrated level
AB.VOLUME_MAX = 11
AB.VOLUME_DEFAULT = 10
AB.GEIGER_VOLUME_VAR = "lily_aux_geiger_volume"
AB.GEIGER_SCALE_VAR = "lily_aux_geiger_scale"
AB.GEIGER_VOLUME_MAX = 11
AB.GEIGER_VOLUME_DEFAULT = 10

-- the harness reads these from here rather than keeping a second copy
AB.GEIGER_TRIM = GEIGER_TRIM
AB.ALARM = {
    danger = DANGER,
    stab = ALARM_STAB,
    stabCrit = ALARM_STAB_CRIT,
    fission = ALARM_FISSION,
    fissionCrit = ALARM_FISSION_CRIT,
    zone = ALARM_ZONE,
    cooldown = ALARM_COOLDOWN,
}

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-- marks are what each rung was rendered at: picking is nearest mark, not a formula
AB.ladder = {
    core = { "core_0", "core_1", "core_2", "core_3", "core_4", "core_5", "core_6", "core_7" },
    mains = { "mains_0", "mains_1", "mains_2", "mains_3", "mains_4" },
    flow = { "flow_0", "flow_1", "flow_2", "flow_3", "flow_4" },
    pump = { "pump_0", "pump_1", "pump_2", "pump_3", "pump_4" },
    strain = { "strain_0", "strain_1", "strain_2" },
    breach = { "breach_0", "breach_1", "breach_2", "breach_3" },
}

AB.marks = {
    -- fission / FISSION_DANGER, 10^(-2 + 4*i/7)
    core = { 0.01, 0.0373, 0.139, 0.518, 1.93, 7.20, 26.8, 100.0 },
    mains = { 0.20, 0.40, 0.60, 0.80, 1.00 },
    flow = { 0.20, 0.40, 0.60, 0.80, 1.00 },
    pump = { 0.30, 0.475, 0.65, 0.825, 1.00 },
    strain = { 45.0, 70.0, 95.0 },  -- severity (STABILITY_MAX - stability)
    -- sqrt(fission ratio) * damage share, the number the glow and the crew damage read
    breach = { 0.05, 0.20, 0.80, 3.00 },
}

--- 1..n, mirrors the generator's rung_index()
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

--- 0 = healthy, 1..3 = damaged twin
local function damage_tier(health, maxHealth)
    maxHealth = maxHealth or 1
    if maxHealth <= 0 then return 0 end
    local sev = 1 - (health or maxHealth) / maxHealth
    if sev <= 0.15 then return 0 end
    if sev <= 0.45 then return 1 end
    if sev <= 0.80 then return 2 end
    return 3
end

local HAS_TWIN = { core = true, mains = true }

local function withTier(stem, name, tier)
    if tier <= 0 or not HAS_TWIN[stem] then return name end
    return name .. "_d" .. tier
end

function AB.volume()
    local v = Hyperspace.metaVariables[AB.VOLUME_VAR]
    if v == nil then
        Hyperspace.metaVariables[AB.VOLUME_VAR] = AB.VOLUME_DEFAULT
        return AB.VOLUME_DEFAULT
    end
    v = math.floor((tonumber(v) or AB.VOLUME_DEFAULT) + 0.5)
    if v < 0 then return 0 end
    if v > AB.VOLUME_MAX then return AB.VOLUME_MAX end
    return v
end

function AB.geigerVolume()
    local v = Hyperspace.metaVariables[AB.GEIGER_VOLUME_VAR]
    if v == nil or Hyperspace.metaVariables[AB.GEIGER_SCALE_VAR] ~= 1 then
        v = AB.GEIGER_VOLUME_DEFAULT
        Hyperspace.metaVariables[AB.GEIGER_VOLUME_VAR] = v
        Hyperspace.metaVariables[AB.GEIGER_SCALE_VAR] = 1
        return v
    end
    v = math.floor((tonumber(v) or AB.GEIGER_VOLUME_DEFAULT) + 0.5)
    if v < 0 then return 0 end
    if v > AB.GEIGER_VOLUME_MAX then return AB.GEIGER_VOLUME_MAX end
    return v
end

function AB.geigerTrim()
    return AB.geigerVolume() / 10
end

--- play a sound at the current volume; returns the channel so a caller can fade it
function AB.play(name, loop, gain)
    local v = AB.volume()
    if v <= 0 then return end
    -- must be a real bool: nil throws and aborts the whole SHIP_LOOP tick
    loop = (loop == true)
    -- ten passes -1 (file's own level via the SFX slider); anything else pins a gain as v/20
    local vol = (v == 10) and -1 or (v / 20)
    if gain then
        local base = (v == 10) and 0.5 or (v / 20)
        vol = clamp(base * gain, 0.0, 1.0)
        if vol <= 0.001 then return end
    end
    return Hyperspace.Sounds:PlaySoundMix(AB.PREFIX .. name, vol, loop)
end

--- StopChannel takes exactly 3 args (self, channel, fadeMs)
local function stop_now(ch)
    return pcall(function() Hyperspace.Sounds:StopChannel(ch, 0) end)
end

--- fade one channel out, guarded; not AB.stop, which is the public bed silencer
function AB.fade(channel, fadeMs)
    -- channel handles are negative, so only nil and 0 mean "no channel"
    if channel == nil or channel == 0 then return end
    local ok, err = pcall(function() Hyperspace.Sounds:StopChannel(channel, fadeMs or 0) end)
    if ok then return end
    if stop_now(channel) then return end
    AB.stuck = AB.stuck or {}
    AB.stuck[#AB.stuck + 1] = { ch = channel, tries = 0, err = tostring(err) }
end

function AB.sweepStuck()
    local parked = AB.stuck
    if not parked or #parked == 0 then return end
    local keep = {}
    for i = 1, #parked do
        local e = parked[i]
        if stop_now(e.ch) then
            AB.recovered = (AB.recovered or 0) + 1
        elseif e.tries >= 3 then
            AB.fadeFailures = (AB.fadeFailures or 0) + 1
        else
            e.tries = e.tries + 1
            keep[#keep + 1] = e
        end
    end
    AB.stuck = keep
end

local function sound(name)
    AB.play(name, false)
end

function AB.muted()
    return AB.volume() <= 0
end

local function reset(a)
    a.bedT, a.geigerT, a.breachT = 0, 0, 0
    a.alarmCd = nil
end

--- 420 ms is the fade; must stay above its users (a later local resolves to a nil global)
local BED_FADE_MS = 420
local REPICK = 0.25

--- fade out every layer; looped channels never end on their own
local function drop_bed(a)
    local layers = a.layers
    if layers then
        for _, ch in pairs(layers) do AB.fade(ch, BED_FADE_MS) end
        a.layers = nil
    end
    -- the counter's looped channel is not in `layers`, so stop it here too
    if a.geigerCh then
        AB.fade(a.geigerCh, BED_FADE_MS)
        a.geigerCh, a.geigerName, a.geigerGain, a.geigerRung = nil, nil, nil, nil
    end
end

--- fission sits on MIN_FISSION with the rod home, so the floor is what "shut down" means
local function shut_down(state)
    return (state.fission or 0) <= MIN_FISSION * 1.0001
end

--- mains follows delivered power, pump follows state.pumpShare
local function pick_layers(state, ctx, tier)
    local ratio = clamp((state.fission or 0) / DANGER, 0.01, 100.0)
    local load = ctx.maxPwr > 0 and clamp(ctx.pwr / ctx.maxPwr, 0.0, 1.0) or 0.0
    local nominal = (ctx.nominal or 0) > 0 and ctx.nominal or (ctx.maxPwr or 1) * 2
    local out = clamp((ctx.output or 0) / nominal, 0.0, 1.0)
    local pumpShare = clamp(state.pumpShare or (state.pumpStalled and 0 or load), 0.0, 1.0)
    local water = clamp((state.water or 0) / MAX_WATER, 0.0, 1.0)
    local stab = state.stability or STABILITY_MAX
    local off = shut_down(state)
    local broken = ctx.broken and true or false
    local layers = {}
    if not off and not broken then
        layers[#layers + 1] = withTier("core", pick("core", ratio), tier)
        layers[#layers + 1] = withTier("mains", pick("mains", out, "floor"), tier)
    end
    if pumpShare > 0.02 then
        layers[#layers + 1] = withTier("pump", pick("pump", pumpShare, "floor"), tier)
    end
    local heatLoad = clamp((ctx.heat or 0) / (C.NOMINAL_LIMIT or 400), 0.0, 1.0)
    local flowShare = pumpShare * (0.30 + 0.70 * heatLoad)
    if flowShare > 0.03 then
        layers[#layers + 1] = withTier("flow", pick("flow", flowShare, "floor"), tier)
    end
    if stab < 80 then
        layers[#layers + 1] = withTier("strain", pick("strain", STABILITY_MAX - stab), tier)
    end
    return layers
end

local function rad_activity(state, ctx)
    local ratio = clamp((state.fission or 0) / DANGER, 0.0, 100.0)
    local maxH = (ctx.maxHealth or 0) > 0 and ctx.maxHealth or 1
    local sev = 1 - (ctx.health or maxH) / maxH
    return math.sqrt(ratio) * clamp(sev, 0.0, 1.0)
end

--- counter loudness, quantised: a step change restarts the train
local function geiger_gain(fission)
    local g
    if fission <= GEIGER_BAND then
        local t = clamp((fission - GEIGER_CONTINUOUS) / (GEIGER_BAND - GEIGER_CONTINUOUS), 0.0, 1.0)
        g = GEIGER_QUIET + (GEIGER_WORKING - GEIGER_QUIET) * t
    elseif fission <= GEIGER_WORK_TOP then
        g = GEIGER_WORKING
    else
        local t = clamp(math.log(fission / GEIGER_WORK_TOP) / math.log(GEIGER_SCREAM / GEIGER_WORK_TOP), 0.0, 1.0)
        g = GEIGER_WORKING + (GEIGER_LOUD - GEIGER_WORKING) * t
    end
    return math.floor(g / 0.04 + 0.5) * 0.04
end

--- rung for this fission, with hysteresis, so a drifting needle doesn't restart the train
--- @param current number 1..n, the rung already playing (nil at first pick)
local function geiger_rung(fission, current)
    local at = 1
    for i = 2, #GEIGER_RUNGS do
        local edge = GEIGER_RUNGS[i][1]
        if current then
            if i > current then edge = edge * 1.15 else edge = edge * 0.85 end
        end
        if fission >= edge then at = i end
    end
    return at
end

--- called once per tick from updateFx
--- @param state table reactor state (holds the timers)
--- @param dt number seconds since the last tick
--- @param ctx table { pwr, maxPwr, health, maxHealth, zone }
function AB.update(state, dt, ctx)
    AB.sweepStuck()
    local a = state.audio
    if not a then
        a = {}
        state.audio = a
        reset(a)
    end

    if AB.muted() then
        drop_bed(a)
        reset(a)
        return
    end

    local tier = damage_tier(ctx.health, ctx.maxHealth)
    local fission = state.fission or 0

    -- nothing here is on a clock: every REPICK diffs the wanted set against the playing one
    a.bedT = a.bedT - dt
    if a.bedT <= 0 then
        a.bedT = REPICK
        local vol = AB.volume()
        if vol ~= a.vol then
            -- the engine cannot re-level a playing channel, so a volume change restarts the set
            a.vol = vol
            drop_bed(a)
        end
        local want = pick_layers(state, ctx, tier)
        local have = a.layers
        if not have then
            have = {}
            a.layers = have
        end
        local keep = {}
        for i = 1, #want do
            local name = want[i]
            local ch = have[name]
            if not ch then ch = AB.play(name, true) end
            if ch then keep[name] = ch end
        end
        for name, ch in pairs(have) do
            if not keep[name] then AB.fade(ch, BED_FADE_MS) end
        end
        a.layers = keep
    end

    -- below 100 fission the interval is logarithmic, so the hand-over to the trains is seamless
    a.geigerT = a.geigerT - dt
    local trim = AB.geigerTrim()
    if trim <= 0 then
        if a.geigerCh then
            AB.fade(a.geigerCh, 260)
            a.geigerCh, a.geigerName, a.geigerGain, a.geigerRung = nil, nil, nil, nil
        end
    elseif fission >= GEIGER_CONTINUOUS then
        local at = geiger_rung(fission, a.geigerRung)
        local name = "geiger_r" .. (at - 1)
        local gain = geiger_gain(fission) * trim * GEIGER_TRIM
        -- a gain step is a restart, so it is quantised above
        if a.geigerName ~= name or a.geigerGain ~= gain then
            if a.geigerCh then AB.fade(a.geigerCh, 260) end
            a.geigerCh = AB.play(name, true, gain)
            a.geigerName, a.geigerGain = name, gain
        end
        a.geigerRung = at
        a.geigerT = 0
    else
        if a.geigerCh then
            AB.fade(a.geigerCh, 260)
            a.geigerCh, a.geigerName, a.geigerGain, a.geigerRung = nil, nil, nil, nil
        end
        if a.geigerT <= 0 then
            local iv = clamp(10.0 / math.max(fission, 1.0), 0.1, 10.0)
            a.geigerT = iv * (0.9 + 0.2 * math.random())
            AB.play("geiger_tick", false, GEIGER_TICK_GAIN * trim * GEIGER_TRIM)
        end
    end

    local activity = rad_activity(state, ctx)
    local leaking = tier >= 1 and activity > 0 and (ctx.heat or 0) > STALL_TEMP
    a.breachT = a.breachT - dt
    if a.breachT <= 0 then
        if leaking then
            a.breachT = CYCLE
            sound(pick("breach", activity))
        else
            a.breachT = 0.5
        end
    end

    -- warning and crit are independent; each re-sounds every ALARM_COOLDOWN while it holds
    local stability = state.stability or STABILITY_MAX
    local fission = state.fission or 0
    local zone = ctx.zone or 0
    local warnNow = fission >= DANGER * ALARM_FISSION
        or stability < ALARM_STAB
        or state.destabilized
        or zone >= ALARM_ZONE
    local critNow = fission >= DANGER * ALARM_FISSION_CRIT
        or stability <= ALARM_STAB_CRIT
        or zone > ALARM_ZONE
    if type(a.alarmCd) ~= "table" then a.alarmCd = { warn = 0, crit = 0 } end
    local cd = a.alarmCd
    cd.warn = math.max(0, cd.warn - dt)
    cd.crit = math.max(0, cd.crit - dt)
    if warnNow then
        if cd.warn <= 0 then
            cd.warn = ALARM_COOLDOWN
            AB.play("warn", false)
        end
    else
        cd.warn = 0
    end
    if critNow then
        if cd.crit <= 0 then
            cd.crit = ALARM_COOLDOWN
            AB.play("crit", false)
        end
    else
        cd.crit = 0
    end
end

--- explicit silence: the absence of the bed is the signal
function AB.stop(state)
    local a = state and state.audio
    if a then
        -- forgetting the table isn't stopping it: looped channels wrap until StopChannel
        drop_bed(a)
        reset(a)
    end
end

return AB
