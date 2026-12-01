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
-- pre-rendered files (tools/gen_reactor_bed.py).  Each file is one 4.00 s
-- period of a steady machine, rendered periodic, and shipped with
-- loop="true" so the engine loops it in hardware: the Lua picks the nearest
-- rung, starts it, and stops it when the value leaves that rung.
-- Because fission spans 0.01x to 100x of FISSION_DANGER, every ladder is
-- log-spaced -- a linear ladder would spend all its rungs in the top decade.
--
-- Volumes are baked into the files, and PlaySoundMix's volume argument is a
-- gain multiplier, not a level: vertical mixing is not available.  Passing -1
-- plays at the file's own level *through the player's SFX slider*, which is
-- what the dial's default of ten does; any other value pins the sound as a
-- multiple of unity (see AB.play).
--
-- The loop flag is dead code in this build -- every sound is a one-shot -- so
-- the cycle is retriggered from here, and the retrigger is the seam: it starts
-- LEAD early and fades the previous copy out underneath (see the bed block).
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
local MIN_FISSION = C.MIN_FISSION or 0.1

-- The counter never stops being a counter.  Below 100 fission the clicks are
-- scheduled one at a time; from 100 up they are too fast to count, so they are
-- played from pre-rendered click trains at five fixed rates (10, 25, 60, 150
-- and 400 clicks a second -- her scale: 100 fission is ten a second, and a
-- runaway's 4000 would be four hundred, which no engine will schedule as
-- individual sounds).  A hiss was the first attempt and it read as escaping
-- steam; a fused train of real clicks reads as radiation.
local GEIGER_CONTINUOUS = 100
local GEIGER_MARKS = { 100, 250, 600, 1500, 4000 }   -- fission -> train rung

-- Loudness of the counter, which is not the same curve as its rate.  A single
-- click at low fission has to be audible; the continuous band should sit
-- *behind* the plant while the core is healthy and come back up only as it runs
-- at its safe limit.  Two numbers: DEFAULT volume in the nominal band, CEILING
-- at and past the danger limit.
local GEIGER_NOMINAL = 1000        -- top of the healthy band, fission
local GEIGER_QUIET = 0.30          -- gain while the core is nominal
local GEIGER_LOUD = 1.00           -- gain at the safe limit and beyond
local GEIGER_TICK_GAIN = 0.75      -- single clicks below 100: audible, not alarm

-- The siren is an event, not a loop: once when the plant goes out of limits,
-- then quiet until it has been calm for a while.
local ALARM_STAB = 30              -- stability below this counts as an alarm
local ALARM_COOLDOWN = 20.0        -- s before it may sound again

local LOG10 = 1 / math.log(10)
local CYCLE = 4.0

AB.PREFIX = "lily_aux_"
AB.CYCLE = CYCLE
AB.VOLUME_VAR = "lily_aux_reactor_volume"   -- 0..11, 10 = the file's own level
AB.VOLUME_MAX = 11
AB.VOLUME_DEFAULT = 10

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
    -- the survey meter: the same rad scale the glow and the crew damage use
    breach = { "breach_0", "breach_1", "breach_2", "breach_3" },
}

AB.marks = {
    -- fission / FISSION_DANGER, 10^(-2 + 4*i/7)
    core = { 0.01, 0.0373, 0.139, 0.518, 1.93, 7.20, 26.8, 100.0 },
    mains = { 0.20, 0.40, 0.60, 0.80, 1.00 },  -- share of available power drawn
    flow = { 0.20, 0.40, 0.60, 0.80, 1.00 },   -- coolant inventory
    pump = { 0.30, 0.475, 0.65, 0.825, 1.00 }, -- pump speed
    strain = { 45.0, 70.0, 95.0 },  -- severity (STABILITY_MAX - stability)
    -- rad activity, the number the glow and the crew damage read: sqrt of the
    -- fission ratio times the damage share, so 0.5 is a danger-limit core at
    -- half health and 9 is a runaway at 90 % damage
    breach = { 0.05, 0.20, 0.80, 3.00 },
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

--- The reactor's own volume, 0..11.
--- Ten is the level the files were mastered to, eleven is a tenth above it (a
--- player who wants the machine to dominate), zero is silence -- so the old
--- on/off toggle is just the two ends of this one dial.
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

--- Play one of the reactor's sounds at the current volume, returning the
--- channel so a caller can fade it out later.  `loop` is for the alarm and rod
--- channels; the bed owns its own cycle clock.
function AB.play(name, loop, gain)
    local v = AB.volume()
    if v <= 0 then return end
    -- Ten is the default and passes -1: the file plays at its own level, which
    -- is what every other sound in the game does and what this module did before
    -- it had a dial.  Any other position has to pin a gain, and the XML volume
    -- the files carry is 5 on the engine's 0..10 scale, so unity for our files is
    -- 0.5 -- hence v/20, which puts ten at the same loudness as -1 and makes
    -- every step a tenth of the file's level either way.
    local vol = (v == 10) and -1 or (v / 20)
    if gain then
        -- a layer's own loudness on top of the dial.  -1 means "the file's own
        -- level", which the engine cannot scale, so a gain always pins one.
        local base = (v == 10) and 0.5 or (v / 20)
        vol = clamp(base * gain, 0.0, 1.0)
        if vol <= 0.001 then return end
    end
    return Hyperspace.Sounds:PlaySoundMix(AB.PREFIX .. name, vol, loop)
end

--- Fade one channel out.  Guarded: a bad channel number must cost one layer,
--- not the tick.  Deliberately NOT called AB.stop: the module's public
--- AB.stop(state) silences the whole bed, and a second definition under the
--- same key silently replaced this one -- every layer stop then indexed a
--- channel number as if it were the reactor state and threw.
function AB.fade(channel, fadeMs)
    -- A channel handle is not a small positive id: the engine hands back a
    -- large negative integer, so a `> 0` guard silently discards every handle
    -- and nothing is ever stopped.  Only nil and 0 mean "no channel".
    if channel == nil or channel == 0 then return end
    pcall(function() Hyperspace.Sounds:StopChannel(channel, fadeMs) end)
end

local function sound(name)
    AB.play(name, false)
end

--- Silent: the dial is at zero.  A fully shut-down reactor is handled
--- separately -- it makes no sound whether the dial is up or not.
function AB.muted()
    return AB.volume() <= 0
end

--- Reset every timer, so re-entering the bed (unmasked, reboot, repower) starts
--- clean instead of mid-way through a stale one.
local function reset(a)
    a.bedT, a.geigerT, a.breachT = 0, 0, 0
end

--- Fade out every layer that is playing.  Looped channels never end on their
--- own, so this is the only thing that stops them.
local function drop_bed(a)
    local layers = a.layers
    if layers then
        for _, ch in pairs(layers) do AB.fade(ch, BED_FADE_MS) end
        a.layers = nil
    end
    -- the counter's continuous channel is a looped layer too, and it is not in
    -- `layers`: muted or dialled down it has to go the same way
    if a.geigerCh then
        AB.fade(a.geigerCh, BED_FADE_MS)
        a.geigerCh, a.geigerName = nil, nil
    end
end

--- The bed is a set of looped channels, not a clock.
--- `loop="true"` in sounds.xml sets BASS_SAMPLE_LOOP when the file is decoded,
--- so the engine wraps the sample sample-accurately and a layer plays until it is
--- told to stop.  (PlaySoundMix's own `loop` argument is dead code in this
--- build, and a Lua clock retriggering the file was measurably leaving 17-53 ms
--- of silence at every wrap -- that was the break.)  A layer enters by starting
--- its file and leaves by fading its channel out, so the mix changes without
--- anything ever stopping at a boundary.
local BED_FADE_MS = 420     -- how long a layer takes to leave
local REPICK = 0.25         -- how often the mix is re-evaluated

--- Fission sits on MIN_FISSION once the rod is home, so the floor -- not zero --
--- is what "shut down" means.  A shut core drops the bed's running layers but
--- not the coolant loop: the pump keeps moving water and a shaking core keeps
--- complaining, whether or not the fission is off.
local function shut_down(state)
    return (state.fission or 0) <= MIN_FISSION * 1.0001
end

--- Pick the layers for the cycle that is about to start.
--- Mains follows *delivered* power, not the system's dial: nominal output at
--- the current upgrade level is maxPwr * POWER_PER_LEVEL, so a core running
--- cold with the power cranked still reads quiet, and a hot core overdriving
--- past nominal reads full.
--- Pump follows the water it actually moves: `state.pumpShare` is the reactor's
--- own figure (power-driven, capped at the plant's consumption once the tank
--- is full).  The pump and the strain of a shaking core keep sounding when the
--- reactor itself is shut down -- the machine is off, the coolant loop is not.
local function pick_layers(state, ctx, tier)
    local ratio = clamp((state.fission or 0) / DANGER, 0.01, 100.0)
    local load = ctx.maxPwr > 0 and clamp(ctx.pwr / ctx.maxPwr, 0.0, 1.0) or 0.0
    local nominal = (ctx.nominal or 0) > 0 and ctx.nominal or (ctx.maxPwr or 1) * 2
    local out = clamp((ctx.output or 0) / nominal, 0.0, 1.0)
    local pumpShare = clamp(state.pumpShare or (state.pumpStalled and 0 or load), 0.0, 1.0)
    local water = clamp((state.water or 0) / MAX_WATER, 0.0, 1.0)
    local stab = state.stability or STABILITY_MAX
    local off = shut_down(state)
    local layers = {}
    if not off then
        layers[#layers + 1] = withTier("core", pick("core", ratio), tier)
        layers[#layers + 1] = withTier("mains", pick("mains", out, "floor"), tier)
    end
    if pumpShare > 0.02 then
        layers[#layers + 1] = withTier("pump", pick("pump", pumpShare, "floor"), tier)
    end
    -- Coolant is the sound of the loop, not of the tank: nothing moves unless
    -- the pump is turning, and a loop carrying no heat is nearly silent, so a
    -- cold reactor with the pump idle makes no flow noise at all.
    local heatLoad = clamp((ctx.heat or 0) / (C.NOMINAL_LIMIT or 400), 0.0, 1.0)
    local flowShare = pumpShare * (0.30 + 0.70 * heatLoad)
    if flowShare > 0.03 then
        layers[#layers + 1] = withTier("flow", pick("flow", flowShare, "floor"), tier)
    end
    if stab < 80 then
        -- the strain ladder's marks are stabilities; severity is what grows
        layers[#layers + 1] = withTier("strain", pick("strain", STABILITY_MAX - stab), tier)
    end
    return layers
end

--- Rad activity: the number the reactor glow and the crew damage are both read
--- from -- sqrt of the fission ratio times the share of the core that is broken,
--- so it climbs with runaway fission and with damage at the same time.
local function rad_activity(state, ctx)
    local ratio = clamp((state.fission or 0) / DANGER, 0.0, 100.0)
    local maxH = (ctx.maxHealth or 0) > 0 and ctx.maxHealth or 1
    local sev = 1 - (ctx.health or maxH) / maxH
    return math.sqrt(ratio) * clamp(sev, 0.0, 1.0)
end

--- Loudness of the counter for a given fission, quantised to a step so the
--- engine is not asked to re-level a channel it is already playing more often
--- than it has to be (a step change restarts the train).
local function geiger_gain(fission)
    local g
    if fission <= GEIGER_CONTINUOUS then
        g = GEIGER_QUIET + 0.25      -- the first continuous rung reads a little
    elseif fission <= GEIGER_NOMINAL then
        local t = (fission - GEIGER_CONTINUOUS) / (GEIGER_NOMINAL - GEIGER_CONTINUOUS)
        g = GEIGER_QUIET + 0.25 * (1 - t) * 0.6
    else
        local t = clamp((fission - GEIGER_NOMINAL) / math.max(DANGER - GEIGER_NOMINAL, 1), 0.0, 1.0)
        g = GEIGER_QUIET + (GEIGER_LOUD - GEIGER_QUIET) * t
    end
    return math.floor(g / 0.06 + 0.5) * 0.06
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
        drop_bed(a)
        reset(a)
        return
    end

    local tier = damage_tier(ctx.health, ctx.maxHealth)
    local fission = state.fission or 0

    -- ---- the bed: five looped layers, reconciled ----
    -- Nothing here is on a clock: every REPICK the wanted set is compared with
    -- the playing set, and only the difference is touched.  A layer that changes
    -- rung is a new file started against the old one's fade, which is a
    -- crossfade and not a cut.
    a.bedT = a.bedT - dt
    if a.bedT <= 0 then
        a.bedT = REPICK
        local vol = AB.volume()
        if vol ~= a.vol then
            -- the engine cannot re-level a channel it is already playing, so a
            -- volume change restarts the set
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

    -- ---- the counter: a rate up to 100, a wall of static above it ----
    -- Fission is exponential, so the interval is logarithmic: 1.2 s at fission
    -- 1 (one tick at a time), 0.5 s at 10, 0.19 s at 100.  Past 100 an
    -- individual click no longer reads as a click, so the counter becomes one
    -- looped hiss and the ticks stop; it returns to ticks the moment fission
    -- falls back under the line.
    a.geigerT = a.geigerT - dt
    if fission >= GEIGER_CONTINUOUS then
        -- one rung per band; swapping stops the old train and starts the new
        -- one, and the crossfade hides the join
        local at = 1
        for i = 1, #GEIGER_MARKS do
            if fission >= GEIGER_MARKS[i] then at = i end
        end
        local name = "geiger_r" .. (at - 1)
        local gain = geiger_gain(fission)
        -- the engine cannot re-level a playing channel, so a gain step is a
        -- restart: quantised above, it happens a handful of times across the
        -- whole range rather than every tick
        if a.geigerName ~= name or a.geigerGain ~= gain then
            if a.geigerCh then AB.fade(a.geigerCh, 260) end
            a.geigerCh = AB.play(name, true, gain)
            a.geigerName, a.geigerGain = name, gain
        end
        a.geigerT = 0
    else
        if a.geigerCh then
            AB.fade(a.geigerCh, 260)
            a.geigerCh, a.geigerName, a.geigerGain = nil, nil, nil
        end
        if a.geigerT <= 0 then
            -- ten clicks a second at fission 100, one every ten seconds at 1,
            -- and below that the cold core clicks on its own slow clock
            local iv = clamp(10.0 / math.max(fission, 1.0), 0.1, 10.0)
            a.geigerT = iv * (0.9 + 0.2 * math.random())
            AB.play("geiger_tick", false, GEIGER_TICK_GAIN)
        end
    end

    -- ---- the leak: an external survey meter ----
    -- It reads rad activity, the same number the glow and the crew damage use,
    -- so a crack in a cold core measures nothing and a runaway with the cladding
    -- gone pegs the needle.  Its rate is a ladder of pre-rendered meters for the
    -- same reason the bed is: a playing file cannot be sped up.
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

    -- ---- alarms: two stages, and both stop the moment the plant is calm ----
    -- 1.52 s warning every 2.4 s; 4.00 s critical every 5.0 s (the file is
    -- 4 s long, so it is separated by a whole second of silence).
    -- The siren sounds on the way into trouble and then stays quiet: an alarm
    -- that repeats while the needle flickers just teaches the ear to ignore it.
    -- Re-armed only by a genuinely calm plant, and never twice inside the
    -- cooldown, so a fluctuation cannot make it stutter.
    a.alarmCd = math.max(0, (a.alarmCd or 0) - dt)
    local tooHot = fission > DANGER
    local tooLoose = (state.stability or STABILITY_MAX) < ALARM_STAB
    local danger = tooHot or tooLoose or state.destabilized or (ctx.zone or 0) >= 6
    if danger and not a.alarmOn and a.alarmCd <= 0 then
        a.alarmOn = true
        a.alarmCd = ALARM_COOLDOWN
        AB.play((a.critNext and "crit" or "warn"))
        a.critNext = not a.critNext
    elseif not danger then
        a.alarmOn = false
    end
end

--- Explicit silence, used when the core is dead or unpowered: the absence of
--- the bed is the signal.
function AB.stop(state)
    local a = state and state.audio
    if a then
        -- forgetting the table is not stopping the sound: looped channels wrap
        -- forever until something calls StopChannel on them, so a bed that was
        -- merely reset kept playing over a dead reactor
        drop_bed(a)
        reset(a)
    end
end

return AB
