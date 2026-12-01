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
-- played from pre-rendered click trains.  A hiss was the first attempt and it
-- read as escaping steam; a fused train of real clicks reads as radiation.
--
-- The ladder is her ear, not a formula.  A working plant sits at 1-4 kF, and
-- there the counter has to be steady and unobtrusive -- 12 to 16 a second,
-- barely moving.  The scream belongs to 5-50 kF, where the rate roughly
-- doubles per band and the clicks close into a rasp.  The log-spaced ladder
-- this replaced spent its middle on the working band, which read as "too fast
-- at 4000".  tools/gen_geiger_trains.py renders one file per rung and asserts
-- this table against its own RUNGS, so a retune cannot ship half-done.
local GEIGER_RUNGS = {
    { 100,   10 },   -- hand-over from the single ticks: ten a second
    { 500,   12 },
    { 1500,  14 },
    { 4000,  16 },   -- top of the working band: steady, unobtrusive
    { 7000,  24 },   -- the knee: it starts to complain here
    { 15000, 60 },
    { 30000, 140 },
    { 50000, 400 },  -- a runaway: a rasp, not a count
}
local GEIGER_CONTINUOUS = GEIGER_RUNGS[1][1]   -- fission where the trains begin

-- Loudness is a separate curve from rate, and it is what keeps the working
-- band out of the way.  The single tick, the working plateau and the runaway
-- ceiling are the three anchors; the rate does most of the screaming, and the
-- gain step from WORKING to LOUD is ~8 dB on top of it.
local GEIGER_TICK_GAIN = 0.72      -- single clicks below 100: audible, not alarm
local GEIGER_QUIET = 0.72          -- first train, level with the tick it replaces
local GEIGER_BAND = 600            -- fission where the counter has settled down
local GEIGER_TRIM = 0.10           -- her ear, against the bed at its own level
local GEIGER_WORKING = 0.40        -- gain across the working band (1k..4k), before the trim
local GEIGER_WORK_TOP = 4000       -- top of the band the plant is expected to hold
local GEIGER_SCREAM = 50000        -- fission where the counter is at full voice
local GEIGER_LOUD = 1.00           -- gain at and past GEIGER_SCREAM

-- The alarm faces come straight off the label ladder: "warning" is stability
-- below 50, heat in the orange zone or fission over the safe limit; "crit" is
-- the red/danger end.  The old fission trip was FISSION_DANGER itself, which
-- this reactor only reaches on the way into a meltdown, so the high-fission
-- horn was dead code.  Reported: "the warning alarms don't work".
local ALARM_STAB = 40              -- stability: the label ladder's warning line
local ALARM_STAB_CRIT = 25         -- and the line where the plant is already lost
local ALARM_FISSION = 1.00         -- share of FISSION_DANGER that trips the horn:
                                   --  1.0 = the safe limit itself, not a margin
                                   --  above it (the old 0.80 fired at 4000)
local ALARM_FISSION_CRIT = 10.00   -- runaway: 10x the safe limit
local ALARM_ZONE = 5               -- heat zone id: 5 = red/danger, 6 = meltdown
local ALARM_COOLDOWN = 5.5         -- s between repeats of one alarm while it holds

local LOG10 = 1 / math.log(10)
local CYCLE = 4.0

AB.PREFIX = "lily_aux_"
AB.CYCLE = CYCLE
AB.VOLUME_VAR = "lily_aux_reactor_volume"   -- 0..11, 10 = the calibrated level
AB.VOLUME_MAX = 11
AB.VOLUME_DEFAULT = 10
-- The counter gets its own dial because it is the one voice in this system that
-- a player may want gone while the machine itself stays audible: it is a click
-- train at 2-8 kHz, it is the only layer whose rate climbs, and it is the layer
-- most likely to wear through the ear over a long run.  10 is the level the
-- trains were seated to; the trim is a plain multiplier on top of the bed's.
AB.GEIGER_VOLUME_VAR = "lily_aux_geiger_volume"
AB.GEIGER_SCALE_VAR = "lily_aux_geiger_scale"   -- 1 = the dial's current calibration
AB.GEIGER_VOLUME_MAX = 11
AB.GEIGER_VOLUME_DEFAULT = 10

-- The alarm thresholds are retuned by hand between sessions, so the harness
-- reads them from here instead of keeping a second copy that silently rots.
AB.GEIGER_TRIM = GEIGER_TRIM      -- the counter's calibration, read by the harness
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

--- The counter's own dial, 0..11, same scale and same seeding rule as the bed's.
--- The scale moved once (position 1 under the first build is position 10 now),
--- so a value stored by that build cannot be read as-is: it would be 20 dB
--- quieter than the player asked for, which is indistinguishable from the sound
--- being broken.  The marker makes the re-seed happen once, not every load.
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

--- Multiplier for the counter's gain, on top of the bed's dial: 0..1.1.
--- Zero is a real zero -- the counter is stopped, not played at -inf.
function AB.geigerTrim()
    return AB.geigerVolume() / 10
end

--- Play one of the reactor's sounds at the current volume, returning the
--- channel so a caller can fade it out later.  `loop` is for the alarm and rod
--- channels; the bed owns its own cycle clock.
function AB.play(name, loop, gain)
    local v = AB.volume()
    if v <= 0 then return end
    -- The SWIG signature wants a real bool.  A nil loop makes the engine throw
    -- "PlaySoundMix (arg 4), expected 'bool' got 'nil'", which aborts the whole
    -- SHIP_LOOP callback for that tick -- that is how the siren was killing
    -- itself: it was the only caller that omitted the flag.
    loop = (loop == true)
    -- Ten is the default and passes -1: the file plays at its own level, gated
    -- by the player's SFX slider, which is what every other sound in the game
    -- does.  Any other position pins a gain, and the XML volume the files carry
    -- is 5 on the engine's 0..10 scale, so unity for our files is 0.5 -- hence
    -- v/20, which makes each step a tenth of the file's level either way.
    local vol = (v == 10) and -1 or (v / 20)
    if gain then
        -- a layer's own loudness on top of the dial.  -1 cannot be scaled, so a
        -- gain always pins one.
        local base = (v == 10) and 0.5 or (v / 20)
        vol = clamp(base * gain, 0.0, 1.0)
        if vol <= 0.001 then return end
    end
    return Hyperspace.Sounds:PlaySoundMix(AB.PREFIX .. name, vol, loop)
end

--- Stop one channel outright.  StopChannel takes exactly three arguments --
--- (self, channel, fadeMs) -- and the fade time is not optional: a two-argument
--- call throws "expected 3..3 args, got 2" every single time.  The old fallback
--- used that form, so every layer the fade refused was never stopped at all,
--- and the layer she heard stuck was the proof; it is now a real stop.
local function stop_now(ch)
    return pcall(function() Hyperspace.Sounds:StopChannel(ch, 0) end)
end

--- Fade one channel out.  Guarded: a bad channel must cost one layer, not the
--- tick.  Deliberately NOT called AB.stop: the module's public AB.stop(state)
--- silences the whole bed, and a second definition under the same key silently
--- replaced this one -- every layer stop then indexed a channel number as if it
--- were the reactor state and threw.
function AB.fade(channel, fadeMs)
    -- A channel handle is not a small positive id: the engine hands back a
    -- large negative integer, so a `> 0` guard silently discards every handle
    -- and nothing is ever stopped.  Only nil and 0 mean "no channel".
    if channel == nil or channel == 0 then return end
    local ok, err = pcall(function() Hyperspace.Sounds:StopChannel(channel, fadeMs or 0) end)
    if ok then return end
    if stop_now(channel) then return end
    -- Both the fade and the instant stop were refused.  Do not pretend that is
    -- handled: park the handle, retry it on later ticks, and only count it out
    -- loud once the retries are spent.
    AB.stuck = AB.stuck or {}
    AB.stuck[#AB.stuck + 1] = { ch = channel, tries = 0, err = tostring(err) }
end

--- Retry the channels that refused to stop.  A layer that survives its fade
--- plays *under* its replacement, which is a doubling, so giving up on the
--- first refusal is not enough: three ticks later it is still worth asking.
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
            if AB.fadeFailures == 1 or AB.fadeFailures % 50 == 0 then
                print("[lily_aux] channel " .. tostring(e.ch) .. " would not stop after "
                      .. e.tries .. " retries (" .. AB.fadeFailures .. "x): " .. e.err)
            end
        else
            e.tries = e.tries + 1
            keep[#keep + 1] = e
        end
    end
    AB.stuck = keep
end

--- One-shot reactor cue (breach, steam, the survey meter's tick).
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
    -- a stopped plant's alarms are already spent: a fresh start is a fresh ear
    a.alarmCd = nil
end

--- 420 ms is how long a layer takes to leave.  Declared *above* the functions
--- that use it on purpose: as a `local` further down the file, drop_bed's
--- reference resolved to a global of the same name -- nil -- so every layer
--- stop passed no fade time at all.  StopChannel threw, the module's fallback
--- was the two-argument form that always throws, and the layer simply kept
--- playing.  That was the stuck sound.
local BED_FADE_MS = 420
local REPICK = 0.25         -- how often the mix is re-evaluated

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
        a.geigerCh, a.geigerName, a.geigerGain, a.geigerRung = nil, nil, nil, nil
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
--- A *broken* reactor drops only the two layers that describe a running core:
--- there is no fission chain to hum and no bus to carry mains, but the loop,
--- the strain and the counter are still reading the plant that is present
--- (decay heat, fission decaying in the open), so they keep going.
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
    if fission <= GEIGER_BAND then
        -- coming up from the ticks to the working plateau
        local t = clamp((fission - GEIGER_CONTINUOUS) / (GEIGER_BAND - GEIGER_CONTINUOUS), 0.0, 1.0)
        g = GEIGER_QUIET + (GEIGER_WORKING - GEIGER_QUIET) * t
    elseif fission <= GEIGER_WORK_TOP then
        -- the working band: one level, and that level sits under the bed
        g = GEIGER_WORKING
    else
        -- the scream, on log10 because fission is exponential: half the rise
        -- happens by ~14 kF, and it is flat at full voice from 50 kF up
        local t = clamp(math.log(fission / GEIGER_WORK_TOP) / math.log(GEIGER_SCREAM / GEIGER_WORK_TOP), 0.0, 1.0)
        g = GEIGER_WORKING + (GEIGER_LOUD - GEIGER_WORKING) * t
    end
    return math.floor(g / 0.04 + 0.5) * 0.04
end

--- Rung index for this fission, with hysteresis.  A train is only left after
--- the value crosses well past its edge: without that, a needle that drifts
--- across a mark restarts the file every few ticks and the counter stutters.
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

--- Called once per tick from updateFx, which already knows the tick's heat,
--- fission and danger zone.  Kept in one place so every cadence below is
--- visible together.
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

    -- ---- the counter: single ticks to 100, then the rate ladder ----
    -- Below 100 fission the interval is logarithmic (1.2 s at fission 1, 0.5 s
    -- at 10, 0.1 s at 100), so the hand-over to the trains is seamless.  Above
    -- it the rate comes from GEIGER_RUNGS and the level from geiger_gain.
    a.geigerT = a.geigerT - dt
    local trim = AB.geigerTrim()
    if trim <= 0 then
        -- the counter's dial is at zero: stop the channel rather than play it
        -- silent, so the train is not left looping behind the mix
        if a.geigerCh then
            AB.fade(a.geigerCh, 260)
            a.geigerCh, a.geigerName, a.geigerGain, a.geigerRung = nil, nil, nil, nil
        end
    elseif fission >= GEIGER_CONTINUOUS then
        -- one rung per band; swapping stops the old train and starts the new
        -- one, and the crossfade hides the join
        local at = geiger_rung(fission, a.geigerRung)
        local name = "geiger_r" .. (at - 1)
        local gain = geiger_gain(fission) * trim * GEIGER_TRIM
        -- the engine cannot re-level a playing channel, so a gain step is a
        -- restart: quantised above, it happens a handful of times across the
        -- whole range rather than every tick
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
            -- ten clicks a second at fission 100, one every ten seconds at 1,
            -- and below that the cold core clicks on its own slow clock
            local iv = clamp(10.0 / math.max(fission, 1.0), 0.1, 10.0)
            a.geigerT = iv * (0.9 + 0.2 * math.random())
            AB.play("geiger_tick", false, GEIGER_TICK_GAIN * trim * GEIGER_TRIM)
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

    -- ---- the siren: two voices, each on its own clock ----
    -- Warning and critical are independent: a plant can be in both states at
    -- once, and one must not swallow the other.  Each sounds on entry, then
    -- again every ALARM_COOLDOWN for as long as its condition *stays* true --
    -- an alarm that holds its tongue while the needle is still red teaches the
    -- player to trust a silence that means nothing.  False clears the clock.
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
