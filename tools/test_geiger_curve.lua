-- ============================================================
-- AUX. REACTOR audio: the curve and the alarm, offline
-- ============================================================
-- Drives the real lily_aux_reactor_audio.lua with a stubbed engine and records
-- every PlaySoundMix the module asks for, so these claims are measured:
--
--   * the counter's rate and level across the fission range she named
--     (1-4 kF = steady and quiet, 5-50 kF = the scream);
--   * a rung is not restarted by a needle wobbling on its edge;
--   * the horn fires with a real boolean `loop`, and a held condition repeats;
--   * a broken reactor still ticks while the core hum and the mains are gone.
--
-- The stub asserts the loop argument is a boolean, because the shipped bug was
-- `PlaySoundMix (arg 4), expected 'bool' got 'nil'` out of the siren, which
-- aborted SHIP_LOOP for that tick.
--
--     lua tools/test_geiger_curve.lua
--
local ROOT = (arg and arg[0] or ""):match("^(.*)[/\\]tools[/\\]") or "."
local SCRIPT = ROOT .. "/data/scripts_lily/lily_aux_reactor_audio.lua"

mods = { lilyinno = {} }
local played = {}
Hyperspace = {
    metaVariables = {},
    Sounds = {
        PlaySoundMix = function(_, name, vol, loop)
            assert(type(loop) == "boolean",
                   "PlaySoundMix loop is " .. type(loop) .. " for " .. tostring(name))
            played[#played + 1] = { name = name, vol = vol, loop = loop }
            return -1
        end,
        StopChannel = function() end,
    },
}
local AB = assert(loadfile(SCRIPT))()

local CHECK = 0
local FAIL = 0
local function ok(cond, label, detail)
    CHECK = CHECK + 1
    if not cond then FAIL = FAIL + 1 end
    print((cond and "  ok   " or "  FAIL ") .. label .. (detail and ("   " .. detail) or ""))
end

-- one tick of the module at a given plant state; returns what it played
local function tick(opts)
    local state = {
        fission = opts.fission,
        stability = opts.stability or 100,
        water = 60,
        pumpShare = 0.6,
        heat = opts.heat or 300,
        broken = opts.broken or false,
        audio = { bedT = 0, geigerT = 0, breachT = 0.6, layers = {}, vol = 10 },
    }
    played = {}
    AB.update(state, opts.dt or 0.05, {
        pwr = 4, maxPwr = 4, output = 3, nominal = 4,
        health = (opts.broken and 0 or 100), maxHealth = 100,
        heat = opts.heat or 300, zone = opts.zone or 3,
        broken = opts.broken or false,
    })
    return played, state
end

-- the counter's own call in a tick: the last geiger_r* or geiger_tick played
local function counter(plays)
    local name, vol
    for _, p in ipairs(plays) do
        if p.name:find("^lily_aux_geiger_") and p.name ~= "lily_aux_geiger_harsh" then
            name, vol = p.name, p.vol
        end
    end
    -- a gain always pins a volume; divide out the file's base and the counter's trim
    return name, vol and (vol / (0.5 * AB.GEIGER_TRIM)) or nil
end

print("== the counter across the range she named ==")
local STATES = {
    { 100 }, { 300 }, { 1000 }, { 2000 }, { 3000 }, { 4000 },
    { 5000 }, { 7000 }, { 10000 }, { 20000 }, { 30000 }, { 50000 }, { 60000 },
}
local RESULTS = {}
for _, s in ipairs(STATES) do
    local plays, state = tick({ fission = s[1] })
    local name, gain = counter(plays)
    local rate = nil
    if name and name ~= "lily_aux_geiger_tick" then
        local idx = tonumber(name:match("geiger_r(%d+)$")) or 0
        local marks = { 10, 12, 14, 16, 24, 60, 140, 400 }
        rate = marks[idx + 1]
    end
    RESULTS[s[1]] = { name = name, gain = gain, rate = rate }
    print(string.format("  f=%6d  %-22s %s  gain=%.2f",
                        s[1], tostring(name), rate and string.format("rate=%5.1f/s", rate) or "rate=  tick",
                        gain or 0))
    local _ = state
end

-- the working band: one level, no movement, and at most a rung either side
local g1, g2, g3, g4 = RESULTS[1000].gain, RESULTS[2000].gain, RESULTS[3000].gain, RESULTS[4000].gain
local band_rungs = { RESULTS[1000].name, RESULTS[2000].name, RESULTS[3000].name, RESULTS[4000].name }
local distinct = {}
local n_distinct = 0
for _, n in ipairs(band_rungs) do
    if not distinct[n] then distinct[n] = true; n_distinct = n_distinct + 1 end
end
ok(g1 == g2 and g2 == g3 and g3 == g4,
   "1-4 kF is one level", string.format("%.2f..%.2f", g1 or -1, g4 or -1))
ok((RESULTS[4000].rate or 0) <= 20 and (RESULTS[4000].rate / math.max(RESULTS[1000].rate or 1, 1)) <= 1.35,
   "the working band barely moves",
   string.format("%.0f/s -> %.0f/s", RESULTS[1000].rate or 0, RESULTS[4000].rate or 0))

-- the scream is monotone in level and ends at full voice
local ordered = true
local prev = -1
for _, f in ipairs({ 1000, 2000, 3000, 4000, 5000, 7000, 10000, 20000, 30000, 50000 }) do
    local g = RESULTS[f].gain or -1
    if g < prev - 1e-9 then ordered = false end
    prev = g
end
ok(ordered, "level never falls as fission climbs")
ok(RESULTS[50000].gain and RESULTS[50000].gain >= 0.96,
   "50 kF is full voice", string.format("%.2f", RESULTS[50000].gain or -1))
ok(RESULTS[50000].rate == 400, "50 kF is the rasp", tostring(RESULTS[50000].rate) .. "/s")
ok(RESULTS[60000].rate == 400, "past 50 kF nothing gets faster")
ok(g4 and g4 < 0.45, "the working band sits under the bed", string.format("%.2f", g4 or -1))

print("== hysteresis: a needle wobbling on a rung edge ==")
-- straddle the 4000 mark: +-6 % around it.  One continuing state, so the rung
-- memory carries across ticks; the observation is the module's own remembered
-- train (a.rungName), because a tick that keeps the same train plays nothing.
local wobble = { 4100, 3900, 4150, 3850, 4050, 3950 }
local st = { fission = 4000, stability = 100, water = 60, pumpShare = 0.6, heat = 300,
             audio = { bedT = 0.25, geigerT = 0, breachT = 0.6, layers = {}, vol = 10 } }
local seen = {}
for _, f in ipairs(wobble) do
    st.fission = f
    st.audio.bedT = 0.25
    played = {}
    AB.update(st, 0.05, { pwr = 4, maxPwr = 4, output = 3, nominal = 4,
                          health = 100, maxHealth = 100, heat = 300, zone = 3, broken = false })
    if st.audio.geigerName then seen[st.audio.geigerName] = true end
end
local count = 0
for _ in pairs(seen) do count = count + 1 end
ok(count == 1, "no restart while the needle wobbles on a mark",
   count .. " distinct train(s)")

print("== the horn ==")
local function horns(ps)
    local w, c = 0, 0
    for _, p in ipairs(ps) do
        if p.name == "lily_aux_warn" then w = w + 1 end
        if p.name == "lily_aux_crit" then c = c + 1 end
    end
    return w, c
end

-- The thresholds come from the module (AB.ALARM), not from a copy here: she
-- retunes them by hand, and a test that pins stale numbers fails for the wrong
-- reason.  What is asserted is the *relationship*, which is the intent.
local AL = AB.ALARM
local w, c = horns(tick({ fission = AL.danger, stability = 100 }))
ok(w == 1 and c == 0, "the safe limit itself trips the warning", "warn " .. w .. " crit " .. c)
w, c = horns(tick({ fission = math.floor(AL.danger - 1), stability = 100 }))
ok(w == 0 and c == 0, "just under the safe limit is silent", "warn " .. w .. " crit " .. c)
w, c = horns(tick({ fission = 300, stability = AL.stab - 1 }))
ok(w == 1 and c == 0, "one point under the stability line warns",
   "at " .. (AL.stab - 1) .. ", warn " .. w)
w, c = horns(tick({ fission = 300, stability = AL.stab + 5 }))
ok(w == 0, "above the stability line is silent", "at " .. (AL.stab + 5))
w, c = horns(tick({ fission = 300, stability = AL.stabCrit }))
ok(c == 1, "the critical stability line is critical", "warn " .. w .. " crit " .. c)

-- the horns are not dialled down with the bed: at 10 they pass -1, which the
-- engine plays at the horn files' own level through the SFX slider
Hyperspace.metaVariables.lily_aux_reactor_volume = 10
local hps = tick({ fission = AL.danger, stability = 100 })
local hornVol
for _, p in ipairs(hps) do
    if p.name == "lily_aux_warn" then hornVol = p.vol end
end
ok(hornVol == -1, "the horn plays at its file's level", tostring(hornVol))

-- independent: a runaway is both, in the same second, and neither hides the other
local critFission = AL.danger * AL.fissionCrit
w, c = horns(tick({ fission = critFission, stability = 100 }))
ok(w == 1 and c == 1, "warning and critical are independent voices",
   "at " .. critFission .. ": warn " .. w .. " crit " .. c)

w, c = horns(tick({ fission = critFission, stability = AL.stabCrit }))
ok(w == 1 and c == 1, "both still fire when both lines are crossed twice over")

w, c = horns(tick({ fission = 300, stability = 100 }))
ok(w == 0 and c == 0, "a healthy plant is silent")

-- while the condition holds the horn repeats on its cooldown, and only stops
-- when the condition does
local held = { fission = AL.danger + 1000, stability = 100, water = 60, pumpShare = 0.6, heat = 300,
               audio = { bedT = 0.25, geigerT = 0, breachT = 0.6, layers = {}, vol = 10 } }
local stamps = {}
for i = 1, 700 do       -- 35 s at 50 ms
    held.audio.bedT = 0.25
    played = {}
    AB.update(held, 0.05, { pwr = 4, maxPwr = 4, output = 3, nominal = 4,
                            health = 100, maxHealth = 100, heat = 300, zone = 3, broken = false })
    local got = 0
    for _, p in ipairs(played) do if p.name == "lily_aux_warn" then got = got + 1 end end
    if got > 0 then stamps[#stamps + 1] = i * 0.05 end
end
local gapOK, gapMin, gapMax = true, 99, 0
for i = 2, #stamps do
    local g = stamps[i] - stamps[i - 1]
    if g < gapMin then gapMin = g end
    if g > gapMax then gapMax = g end
    if math.abs(g - 5.5) > 0.2 then gapOK = false end
end
ok(#stamps >= 5, "a still-true warning keeps repeating", #stamps .. " in 35 s")
ok(gapOK, "and repeats on the 5.5 s cooldown", string.format("%.2f..%.2f s", gapMin, gapMax))

-- leaving the zone stops it
held.fission, held.stability = 300, 60
local after = 0
for i = 1, 200 do
    held.audio.bedT = 0.25
    played = {}
    AB.update(held, 0.05, { pwr = 4, maxPwr = 4, output = 3, nominal = 4,
                            health = 100, maxHealth = 100, heat = 300, zone = 3, broken = false })
    local ww = horns(played)
    after = after + ww
end
ok(after == 0, "a calm plant takes the horn away", after .. " in 10 s")

print("== broken reactor ==")
plays = tick({ fission = 3000, stability = 100, broken = true, heat = 500 })
local core, mains, ticked = false, false, false
for _, p in ipairs(plays) do
    if p.name:find("^lily_aux_core_") then core = true end
    if p.name:find("^lily_aux_mains_") then mains = true end
    if p.name:find("^lily_aux_geiger_") then ticked = true end
end
ok(not core, "a broken core has no hum")
ok(not mains, "a broken core feeds no mains")
ok(ticked, "a broken core still ticks -- decay heat is a real reading")

-- The guarded engine call is only worth having if its catch corrects.  Three
-- shapes of StopChannel: normal, a build that refuses the fade argument, and
-- one that cannot stop the channel at all.
print("== the counter's own dial ==")
local function counterAt(fission, dial)
    Hyperspace.metaVariables.lily_aux_geiger_volume = dial
    local ps = tick({ fission = fission, stability = 100 })
    local seen, vol = 0, nil
    for _, p in ipairs(ps) do
        if p.name:find("^lily_aux_geiger_r") then seen = seen + 1; vol = p.vol end
    end
    return seen, vol
end

local seen, vol = counterAt(2000, 10)
ok(seen == 1 and math.abs(vol / (0.5 * AB.GEIGER_TRIM) - 0.40) < 0.021,
   "at the default dial the band plays the seated level", string.format("%.2f", (vol or 0) / (0.5 * AB.GEIGER_TRIM)))
seen, vol = counterAt(2000, 5)
ok(seen == 1 and math.abs(vol / (0.5 * AB.GEIGER_TRIM) - 0.20) < 0.021,
   "half dial halves the counter", string.format("%.2f", (vol or 0) / (0.5 * AB.GEIGER_TRIM)))
seen, vol = counterAt(2000, 11)
ok(seen == 1 and math.abs(vol / (0.5 * AB.GEIGER_TRIM) - 0.44) < 0.021,
   "a tenth above mastered is a tenth louder", string.format("%.2f", (vol or 0) / (0.5 * AB.GEIGER_TRIM)))
seen = counterAt(2000, 0)
ok(seen == 0, "zero means the counter is not played at all")

-- a running train is stopped when the dial is turned to zero, not left looping
Hyperspace.metaVariables.lily_aux_geiger_volume = 10
local dialed = { fission = 2000, stability = 100, water = 60, pumpShare = 0.6, heat = 300,
                 audio = { bedT = 0.25, geigerT = 0, breachT = 0.6, layers = {}, vol = 10 } }
for i = 1, 3 do
    dialed.audio.bedT = 0.25
    AB.update(dialed, 0.05, { pwr = 4, maxPwr = 4, output = 3, nominal = 4,
                              health = 100, maxHealth = 100, heat = 300, zone = 3, broken = false })
end
local had = dialed.audio.geigerCh ~= nil
Hyperspace.metaVariables.lily_aux_geiger_volume = 0
dialed.audio.bedT = 0.25
played = {}
AB.update(dialed, 0.05, { pwr = 4, maxPwr = 4, output = 3, nominal = 4,
                          health = 100, maxHealth = 100, heat = 300, zone = 3, broken = false })
local still = 0
for _, p in ipairs(played) do if p.name:find("^lily_aux_geiger_") then still = still + 1 end end
ok(had and dialed.audio.geigerCh == nil and still == 0,
   "turning it to zero stops the train that was playing")

-- the tick path (below 100 fission) honours the same dial
Hyperspace.metaVariables.lily_aux_geiger_volume = 0
local ticks = 0
local cold = { fission = 50, stability = 100, water = 60, pumpShare = 0.6, heat = 300,
               audio = { bedT = 0.25, geigerT = 0, breachT = 0.6, layers = {}, vol = 10 } }
for i = 1, 200 do
    cold.audio.bedT = 0.25
    played = {}
    AB.update(cold, 0.05, { pwr = 4, maxPwr = 4, output = 3, nominal = 4,
                            health = 100, maxHealth = 100, heat = 300, zone = 3, broken = false })
    for _, p in ipairs(played) do if p.name == "lily_aux_geiger_tick" then ticks = ticks + 1 end end
end
ok(ticks == 0, "a silent counter does not tick either", ticks .. " ticks in 10 s")
Hyperspace.metaVariables.lily_aux_geiger_volume = 10

print("== the counter's calibration ==")
-- The bed keeps the file's own level at position 10 (the player's SFX slider
-- still applies); the counter is the thing that had to come down, and the
-- geiger dial's position 1 is where her ear put it.  So the plateau is trimmed
-- by exactly that factor and 10 now means what 1 meant.
ok(math.abs(AB.GEIGER_TRIM - 0.10) < 1e-9, "the counter is trimmed by 0.10",
   string.format("%.2f", AB.GEIGER_TRIM))

Hyperspace.metaVariables.lily_aux_reactor_volume = 10
Hyperspace.metaVariables.lily_aux_geiger_volume = 10
local ps = tick({ fission = 2000, stability = 100 })
local geigerVol, bedVol = nil, nil
for _, p in ipairs(ps) do
    if p.name:find("^lily_aux_geiger_r") then geigerVol = p.vol end
    if p.name:find("^lily_aux_core_") then bedVol = p.vol end
end
ok(bedVol == -1, "the bed still passes the file's own level at 10",
   tostring(bedVol))
ok(geigerVol and math.abs(geigerVol / 0.5 - 0.04) < 0.003,
   "the counter sits 0.04 under the bed's base",
   string.format("%.3f", geigerVol or -1))
ok(geigerVol and 20 * math.log10((geigerVol / 0.5) / 0.5) < -20,
   "which is at least 20 dB below the bed",
   string.format("%.1f dB", 20 * math.log10((geigerVol or 1) / 0.5 / 0.5)))

print("== a dial carried over from the old scale ==")
-- the first build mapped 1 to what is now 10, so a stored 1 would be 20 dB
-- quiet: the module re-seeds once and marks the scale it wrote
Hyperspace.metaVariables.lily_aux_geiger_volume = 1
Hyperspace.metaVariables.lily_aux_geiger_scale = nil
ok(AB.geigerVolume() == 10, "a value from the old scale re-seeds to 10",
   tostring(AB.geigerVolume()))
ok(Hyperspace.metaVariables.lily_aux_geiger_scale == 1, "and the scale is marked",
   tostring(Hyperspace.metaVariables.lily_aux_geiger_scale))
Hyperspace.metaVariables.lily_aux_geiger_volume = 1
ok(AB.geigerVolume() == 1, "a value set on this scale is left alone",
   tostring(AB.geigerVolume()))

print("== the stop's catch ==")
-- StopChannel takes exactly (self, channel, fadeMs): the fade time is not
-- optional, and the two-argument "plain stop" this module used to fall back on
-- threw every time -- which is how a layer ended up playing forever.
local realStop = Hyperspace.Sounds.StopChannel
local calls = {}

calls = {}
Hyperspace.Sounds.StopChannel = function(_, ch, fadeMs)
    calls[#calls + 1] = fadeMs
end
AB.fade(-123, 260)
ok(#calls == 1 and calls[1] == 260, "the fade form is used when the engine takes it")

calls = {}
Hyperspace.Sounds.StopChannel = function(_, ch, fadeMs)
    if fadeMs == nil then error("expected 3..3 args, got 2") end
    if fadeMs > 0 then error("this channel will not fade") end
    calls[#calls + 1] = fadeMs
end
AB.fade(-123, 260)
ok(#calls == 1 and calls[1] == 0, "a build that refuses the fade still stops the layer",
   "instant stop, three arguments")

calls = {}
AB.stuck = nil
Hyperspace.Sounds.StopChannel = function(_, ch, fadeMs)
    if fadeMs == nil then error("expected 3..3 args, got 2") end
    if fadeMs > 0 then error("cannot fade this channel") end
    calls[#calls + 1] = ch
end
AB.fade(-55, 260)
ok(#calls == 1 and calls[1] == -55, "a refused fade is stopped at once, not parked",
   string.format("%d calls", #calls))

-- a channel that refuses everything is parked, retried while it matters, and
-- only then counted out loud
calls = {}
AB.stuck = nil
local refuse = true
Hyperspace.Sounds.StopChannel = function(_, ch, fadeMs)
    if refuse then error("channel will not stop") end
    calls[#calls + 1] = ch
end
local before = AB.fadeFailures or 0
AB.fade(-77, 260)
ok(AB.stuck and #AB.stuck == 1, "a channel that will not stop is parked",
   tostring(AB.stuck and #AB.stuck))
AB.sweepStuck()
ok(AB.stuck and AB.stuck[1].tries == 1, "and retried on the next tick",
   tostring(AB.stuck and AB.stuck[1].tries))
refuse = false
AB.sweepStuck()
ok((not AB.stuck or #AB.stuck == 0) and #calls == 1, "a retry that works recovers it",
   string.format("%d recovered", AB.recovered or 0))
ok((AB.fadeFailures or 0) == before, "and it is not counted as a failure")

refuse = true
AB.stuck = nil
AB.fade(-78, 260)
for _ = 1, 4 do AB.sweepStuck() end
ok((AB.fadeFailures or 0) == before + 1 and (#AB.stuck == 0),
   "one that never stops is counted once and let go",
   tostring(AB.fadeFailures))

Hyperspace.Sounds.StopChannel = realStop
AB.stuck = nil

print(string.format("%d checks, %d failed", CHECK, FAIL))
os.exit(FAIL == 0 and 0 or 1)
