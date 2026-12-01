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
    -- a gain always pins a volume, and the dial default is 10 -> 0.5 base
    return name, vol and (vol / 0.5) or nil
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
local plays = tick({ fission = 4300, stability = 100 })   -- 0.86 x danger
local warned = false
for _, p in ipairs(plays) do
    if p.name == "lily_aux_warn" or p.name == "lily_aux_crit" then warned = true end
end
ok(warned, "high fission trips the horn at 0.86 x danger")

plays = tick({ fission = 300, stability = 40 })           -- the label ladder's warning line
warned = false
for _, p in ipairs(plays) do
    if p.name == "lily_aux_warn" or p.name == "lily_aux_crit" then warned = true end
end
ok(warned, "stability 40 trips the horn")

plays = tick({ fission = 300, stability = 60 })
local quiet = true
for _, p in ipairs(plays) do
    if p.name == "lily_aux_warn" or p.name == "lily_aux_crit" then quiet = false end
end
ok(quiet, "a healthy plant is silent")

-- a condition that is still true repeats; one inside the cooldown does not
local state = { fission = 4300, stability = 100, water = 60, pumpShare = 0.6, heat = 300,
                audio = { bedT = 0.25, geigerT = 0, breachT = 0.6, layers = {}, vol = 10 } }
local fired, repeats = 0, 0
for i = 1, 1400 do   -- 70 s at 50 ms
    state.audio.bedT = 0.25
    local ps = {}
    played = {}
    AB.update(state, 0.05, { pwr = 4, maxPwr = 4, output = 3, nominal = 4,
                             health = 100, maxHealth = 100, heat = 300, zone = 3, broken = false })
    ps = played
    for _, p in ipairs(ps) do
        if p.name == "lily_aux_warn" or p.name == "lily_aux_crit" then
            if fired == 0 then fired = i else repeats = repeats + 1 end
        end
    end
end
ok(fired > 0, "the horn fires", "tick " .. fired)
ok(repeats >= 1, "a held condition repeats", repeats .. " repeat(s) in 70 s")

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
print("== the fade's catch ==")
local realStop = Hyperspace.Sounds.StopChannel
local calls = {}

calls = {}
Hyperspace.Sounds.StopChannel = function(_, ch, fadeMs)
    calls[#calls + 1] = fadeMs
end
AB.fade(-123, 260)
ok(#calls == 1, "the fade form is used when the engine takes it")

calls = {}
Hyperspace.Sounds.StopChannel = function(_, ch, fadeMs)
    if fadeMs ~= nil then error("no such argument") end
    calls[#calls + 1] = 0
end
AB.fade(-123, 260)
ok(#calls == 1, "a fadeless build still stops the layer", "plain stop after the throw")

calls = {}
Hyperspace.Sounds.StopChannel = function() error("channel is gone") end
local before = AB.fadeFailures or 0
AB.fade(-123, 260)
ok((AB.fadeFailures or 0) == before + 1, "a dead handle is counted, not swallowed",
   tostring(AB.fadeFailures))

Hyperspace.Sounds.StopChannel = realStop

print(string.format("\n%d checks, %d failed", CHECK, FAIL))
os.exit(FAIL == 0 and 0 or 1)
