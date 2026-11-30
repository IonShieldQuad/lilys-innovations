-- Replays the LIVE physics branch of lily_aux_reactor.lua against the real
-- constants in that file, with the real crit_terms() source loaded from it, so a
-- retune of the reactivity map is measured here and not in game.
--
--   lua tools/test_aether_loop.lua                 # baseline + aether scenarios
--   lua tools/test_aether_loop.lua KEY=VAL ...     # override an AE key, e.g.
--                                                  #   AETHER_HEAT_SLOPE=0.002
--                                                  #   crit_tau=0.5
-- Overrides are applied to the loaded AE table, so a solved set can be pasted
-- straight into the script.
local SRC = "H:/Misc/lilys-innovations/data/scripts_lily/lily_aux_reactor.lua"

local function slurp(path)
    local f = assert(io.open(path, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

local src = slurp(SRC)

-- ---------------------------------------------------------------- constants
local consts = {}
for raw in src:gmatch("[^\n]+") do
    local line = raw:gsub("%-%-.*$", "")            -- strip trailing comments
    local name, val = line:match("^local%s+([A-Z_][A-Z0-9_]*)%s*=%s*(%-?[%d%.]+)%s*$")
    if name then consts[#consts + 1] = name .. " = " .. val end
end

-- the aether tuning table (multi-line; the numeric regex above skips it)
local aeSrc = src:match("local AE = ({%c.-%c})")
assert(aeSrc, "AE table not found in " .. SRC)

-- gain tables, same reason (the harness must run the file's real gains)
local gains = {}
for _, name in ipairs({ "ROD_GAINS_AUTO", "ROD_GAINS_MANUAL", "FISSION_GAINS_AUTO", "CRIT_GAINS_AUTO" }) do
    local body = src:match("local " .. name .. " = (%b{})")
    assert(body, name .. " not found in " .. SRC)
    gains[#gains + 1] = "local " .. name .. " = " .. body
end
gains = table.concat(gains, "\n")

-- crit_terms(), verbatim from the script
local critStart = assert(src:find("local function crit_terms", 1, true))
local critEnd = assert(src:find("\nend\n", critStart, true))
local critSrc = src:sub(critStart, critEnd + 4)

local chunk = table.concat(consts, "\n") .. "\n"
    .. "local AE = " .. aeSrc .. "\n"
    .. gains .. "\n"
    .. critSrc .. "\n"
    .. "return { K = { " .. (function()
        local out = {}
        for _, c in ipairs(consts) do
            local name = c:match("^([A-Z_0-9]+)")
            out[#out + 1] = name .. "=" .. name
        end
        return table.concat(out, ",")
    end)() .. " }, AE = AE, crit_terms = crit_terms,"
    .. " G = { auto = ROD_GAINS_AUTO, manual = ROD_GAINS_MANUAL,"
    .. " fission = FISSION_GAINS_AUTO, crit = CRIT_GAINS_AUTO } }\n"

local M = assert(load(chunk))()
local K, AE, crit_terms, G = M.K, M.AE, M.crit_terms, M.G

-- HEAT_AUTO_SETPOINT is derived in the script, not a literal, so the numeric
-- sweep above cannot see it; rebuild it here and fail loudly if the parts move.
assert(K.NOMINAL_LIMIT and K.NOMINAL_TEMP, "NOMINAL_LIMIT/NOMINAL_TEMP missing")
K.HEAT_AUTO_SETPOINT = (K.NOMINAL_LIMIT + K.NOMINAL_TEMP) / 2
-- every key the harness depends on must exist: a silent nil is how a harness
-- passes comparisons it never made
for _, key in ipairs({ "K_BASE", "K_ROD", "WATER_FISSION_COEFF", "HEAT_PER_FISSION",
    "PASSIVE_COOLING_RATE", "COOLING_EXPONENT", "STALL_TEMP", "MELTDOWN_TEMP",
    "MAX_WATER", "MIN_FISSION", "MAX_FISSION_REAL", "FISSION_RATE",
    "FISSION_DANGER", "POWER_PER_LEVEL" }) do
    if K[key] == nil then error("harness needs " .. key .. " from the script", 0) end
end
assert(G.auto and G.manual and G.crit and G.fission, "gain tables missing")

-- overrides:  NAME=value  applied to AE, or crit_tau=N, or K.NAME=value
local over = {}
for _, a in ipairs(arg) do
    local k, v = a:match("^([%w_%.]+)=(-?[%d%.]+)$")
    if k then over[k] = tonumber(v) end
end
for k, v in pairs(over) do
    if k:sub(1, 2) == "K." then K[k:sub(3)] = v else AE[k] = v end
end

print(("constants: %d numeric, AE keys: %s"):format(#consts,
    (function()
        local ks = {}
        for k in pairs(AE) do ks[#ks + 1] = k .. "=" .. tostring(AE[k]) end
        table.sort(ks)
        return table.concat(ks, " ")
    end)()))

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-- ------------------------------------------------------------------ metrics
-- rod extension at which k == 1 for a given core state ("unreachable" when the
-- bracket is <= 0 and no rod setting is critical)
local function rod_for_crit(state, aether, target)
    local voidBonus, heatBonus, _, _ = crit_terms(state, aether)
    local bracket = 1 + voidBonus + heatBonus
    if bracket <= 0 then return nil, bracket end
    return ((target or 1.0) - K.K_BASE) / (K.K_ROD * bracket) * 100, bracket
end

local function k_at(heat, water, rod, aether)
    local s = { heat = heat, water = water, controlRod = rod, rodSpeed = 0 }
    local _, _, rodTerm, speedTerm = crit_terms(s, aether)
    return K.K_BASE + rodTerm + speedTerm
end

print("\n== reactivity map: rod % where k=1 (speed 0) ==")
print("  T(K)  water   stock    aether   aether bracket")
for _, T in ipairs({ 0, 100, 200, 300, 400, 500, 700, 1000, 1400 }) do
    local stock = rod_for_crit({ heat = T, water = K.MAX_WATER, controlRod = 0 }, false)
    local ae, br = rod_for_crit({ heat = T, water = K.MAX_WATER, controlRod = 0 }, true)
    print(("  %5d  %5.0f  %6s  %7s   %6.2f"):format(T, K.MAX_WATER,
        stock and ("%5.1f%%"):format(stock) or "  none",
        ae and ("%6.1f%%"):format(ae) or "  none", br or -1))
end
local aeDry, brDry = rod_for_crit({ heat = 300, water = 0, controlRod = 0 }, true)
print(("  %5d  %5.0f  aether dry: %s (bracket %.2f)"):format(300, 0,
    aeDry and ("%.1f%%"):format(aeDry) or "none", brDry or -1))

-- ------------------------------------------------------------------- physics
local function zoneMult(heat, coolRunning)
    if heat < K.STALL_TEMP then return 0 end
    if heat < K.HEATING_LIMIT then return (heat - K.STALL_TEMP) / (K.HEATING_LIMIT - K.STALL_TEMP) end
    if heat < K.NOMINAL_LIMIT then return 1.0 end
    if coolRunning then return 1.0 end
    if heat < K.WARNING_LIMIT then
        return 1.0 + 0.5 * (heat - (K.NOMINAL_LIMIT + K.NOMINAL_TEMP) / 2)
            / (K.WARNING_LIMIT - (K.NOMINAL_LIMIT + K.NOMINAL_TEMP) / 2)
    end
    if heat < K.MELTDOWN_TEMP then
        return 1.5 - 0.75 * (heat - K.WARNING_LIMIT) / (K.MELTDOWN_TEMP - K.WARNING_LIMIT)
    end
    return 0
end

-- opts: aether, auto, pwr, maxHealth, demand, hs, noise, water
local function newSim(opts)
    local s = {
        heat = opts.heat or 0, fission = opts.fission or K.MIN_FISSION,
        water = opts.water or K.MAX_WATER, controlRod = opts.rod or 0,
        rodTarget = opts.rod or 0, autoMode = opts.auto or false,
        rodIntegral = 0, rodPrevError = 0, hsSaturation = 0,
        stability = opts.stability or K.STABILITY_MAX,
        noise = 0, prevFissionFactor = nil,
        opts = opts, t = 0, peak = 0, out = 0, k = 0,
        hs = opts.hs or false, hist = {},
    }
    if opts.noise then
        s.waves = {}
        for i = 1, K.HEAT_FLUCT_WAVES_N do
            s.waves[i] = {
                period = K.HEAT_FLUCT_MIN_PERIOD + math.random() * (K.HEAT_FLUCT_MAX_PERIOD - K.HEAT_FLUCT_MIN_PERIOD),
                amp = 0.03 + math.random() * 0.05,
                phase = math.random() * 2 * math.pi,
                ampLFO = K.HEAT_FLUCT_MIN_LFO + math.random() * (K.HEAT_FLUCT_MAX_LFO - K.HEAT_FLUCT_MIN_LFO),
                ampLFOp = math.random() * 2 * math.pi,
                phaseLFO = K.HEAT_FLUCT_MIN_LFO + math.random() * (K.HEAT_FLUCT_MAX_LFO - K.HEAT_FLUCT_MIN_LFO),
                phaseLFOp = math.random() * 2 * math.pi,
            }
        end
        s.heatNoiseT = 0
    end
    return s
end

local function tick(s, dt)
    local o, st = s.opts, s
    local pwr, maxHealth = o.pwr, o.maxHealth
    local heat, fission, water = st.heat, st.fission, st.water
    local aether = o.aether
    st.waterBeforePump = water

    -- water pump
    water = clamp(water + pwr * dt * K.WATER_PUMP_RATE, 0, K.MAX_WATER)
    -- boiloff
    if water > 0 and heat > K.STALL_TEMP then
        local b = K.WATER_BOILOFF_RATE * ((heat - K.STALL_TEMP) / (K.MELTDOWN_TEMP - K.STALL_TEMP)) * dt
        b = math.min(b, water * 0.3 * dt)
        b = math.min(b, 5.0 * dt)
        if b > 0 then water = math.max(0, water - b); heat = heat - b * 2.0 end
    end

    -- rod drive
    if st.scram then
        -- unused by the auto harness
    else
        local gains = st.autoMode and G.auto or G.manual
        local err = st.rodTarget - (st.controlRod or 0)
        local deriv = (err - st.rodPrevError) / math.max(dt, 0.001)
        local delta = gains.kp * err + gains.ki * st.rodIntegral + gains.kd * deriv
        delta = clamp(delta, -gains.maxUp, gains.maxDown)
        st.rodIntegral = clamp(st.rodIntegral + err * dt, -50, 50)
        st.rodPrevError = err
        st.controlRod = clamp(st.controlRod + delta * dt, 0, 100)
        st.rodSpeed = delta
        if st.controlRod <= 0 or st.controlRod >= 100 then st.rodSpeed = 0 end
    end

    local voidBonus, heatBonus = crit_terms(st, aether)

    -- auto controller (mirrors the live block)
    if st.autoMode then
        local hError = K.HEAT_AUTO_SETPOINT - heat
        local cool = K.PASSIVE_COOLING_RATE * clamp(heat, K.NOMINAL_TEMP, K.NOMINAL_LIMIT) ^ K.COOLING_EXPONENT
        local desiredFission = clamp((1 / K.HEAT_PER_FISSION) * (cool
            + math.min(2 * pwr, maxHealth * K.POWER_PER_LEVEL) * K.HEAT_PER_POWER_UNIT
            + hError * G.fission.kp), 10 * K.MIN_FISSION, 0.5 * K.FISSION_DANGER)
        local ff = math.log10(desiredFission / math.max(fission, K.MIN_FISSION))
        local pff = st.prevFissionFactor or ff
        local targetCrit = 10 ^ (G.crit.kp * ff - G.crit.kd * (ff - pff) * dt)
        st.prevFissionFactor = ff
        targetCrit = clamp(targetCrit, 0.8, 1.25)
        local bonus = math.max(1 + voidBonus + heatBonus, 0.01)
        st.rodTarget = clamp((targetCrit - K.K_BASE) / (K.K_ROD * bonus) * 100, 10, 90)
    end

    local _, _, rodTerm, speedTerm = crit_terms(st, aether)
    local criticality = K.K_BASE + rodTerm + speedTerm
    if o.noise then
        local raw = (math.random() * 2 - 1) * K.FLUCTUATION_AMOUNT
        st.noise = st.noise * K.FLUCTUATION_SMOOTH + raw * (1 - K.FLUCTUATION_SMOOTH)
    else
        st.noise = 0
    end
    criticality = math.max(criticality + st.noise, 0.0001)
    st.k = criticality

    fission = fission * criticality ^ (K.FISSION_RATE * dt)
    fission = clamp(fission, K.MIN_FISSION, K.MAX_FISSION_REAL)
    st.fission = fission

    -- organic heat noise
    local heatNoise = 0
    if o.noise then
        st.heatNoiseT = st.heatNoiseT + dt
        local ht, ampSum = st.heatNoiseT, 0
        for _, w in ipairs(st.waves) do
            local a = w.amp * (0.5 + 0.5 * math.sin((2 * math.pi / w.ampLFO) * ht + w.ampLFOp))
            local ph = w.phase + 0.5 * math.sin((2 * math.pi / w.phaseLFO) * ht + w.phaseLFOp)
            heatNoise = heatNoise + a * math.sin((2 * math.pi / w.period) * ht + ph)
            ampSum = ampSum + a
        end
        heatNoise = heatNoise / math.max(ampSum, 0.001) * K.HEAT_FLUCT_AMPLITUDE
    end

    local heatFromFission = fission * K.HEAT_PER_FISSION * dt * (1 + heatNoise)

    local coolingRate = K.PASSIVE_COOLING_RATE * heat ^ K.COOLING_EXPONENT
    if st.hs and heat >= K.STALL_TEMP then
        coolingRate = coolingRate + K.HS_COOLING_RATE * ((heat - K.STALL_TEMP) / K.STALL_TEMP)
            * (1 - st.hsSaturation / K.HS_SATURATION)
    end
    if st.hs then
        if heat >= K.STALL_TEMP then
            st.hsSaturation = clamp(st.hsSaturation + dt * (1 - st.hsSaturation / K.HS_SATURATION) * ((heat - K.STALL_TEMP) / K.STALL_TEMP), 0, K.HS_SATURATION)
        else
            st.hsSaturation = clamp(st.hsSaturation - K.HS_DRAIN_RATE * dt * (st.hsSaturation / K.HS_SATURATION), 0, K.HS_SATURATION)
        end
    end
    local cooling = coolingRate * dt

    local potential = pwr * K.POWER_PER_LEVEL * zoneMult(heat, false)
    potential = math.min(potential, water * 0.48)
    potential = potential * (1 - K.STABILITY_OUTPUT_LOSS * (1 - clamp(st.stability / K.STABILITY_MAX, 0, 1)))
    local actual = math.min(potential, o.demand or 1e9)
    st.out = actual

    heat = heat + heatFromFission - cooling - actual * K.HEAT_PER_POWER_UNIT * dt
    heat = clamp(heat, 0, K.MAX_HEAT_SOFT)
    water = clamp(water - actual * K.WATER_PER_POWER_UNIT * dt, 0, K.MAX_WATER)

    st.heat, st.water = heat, water
    -- same place as the live loop: the ramp is written with the heat, because at
    -- the top of a tick state.heat and state.prevHeat hold the same value
    st.heatRate = st.prevHeat and (heat - st.prevHeat) / math.max(dt, 0.001) or 0
    st.prevHeat = heat
    st.t = st.t + dt
    if heat > st.peak then st.peak = heat end
    st.rodTargetEff = st.rodTarget
    return st
end

-- ------------------------------------------------------------------ scenarios
local DT = over.DT or 0.05   -- game time per tick; real Multiverse dt is ~0.06
local function run(label, opts, seconds, every, untilFn)
    local s = newSim(opts)
    print(("\n== %s  (aether=%s auto=%s pwr=%d demand=%s hs=%s) =="):format(
        label, tostring(opts.aether), tostring(opts.auto), opts.pwr,
        tostring(opts.demand), tostring(opts.hs)))
    print("   t(s)   heat  fission    rod  rodTgt  water      k   out")
    local last = -1
    while s.t < seconds do
        tick(s, DT)
        if untilFn and untilFn(s) then break end
        if s.t >= last then
            print(("  %5.0f  %6.1f  %8.1f  %5.1f  %5.1f  %5.1f  %6.3f  %5.1f"):format(
                s.t, s.heat, s.fission, s.controlRod, s.rodTarget, s.water, s.k, s.out))
            last = s.t + every
        end
    end
    return s
end

-- settle metrics: run to T_HOLD then report band over the next window
local function settle(label, opts, total, win)
    local s = newSim(opts)
    local lo, hi, sum, n, after = 1e9, -1e9, 0, 0, false
    local crossings = 0
    local prevErr, prevSign = nil, nil
    local rampStart, rampEnd
    while s.t < total do
        tick(s, DT)
        local err = s.heat - K.HEAT_AUTO_SETPOINT
        local sign = err > 0 and 1 or -1
        if prevSign and sign ~= prevSign then crossings = crossings + 1 end
        prevSign = sign
        if s.t > total - win then
            lo = math.min(lo, s.heat); hi = math.max(hi, s.heat)
            sum = sum + s.heat; n = n + 1
        end
        if not rampEnd then
            if math.abs(err) < 40 then
                rampStart = rampStart or s.t
            else
                rampStart = nil
            end
            if rampStart and s.t - rampStart > 60 then rampEnd = rampStart end
        end
    end
    print(("  %-28s T tail %.0f..%.0f (mean %.0f, spread %.0f)  peak %.0f  zero-cross %d  settled %.0fs")
        :format(label, lo, hi, sum / math.max(n, 1), hi - lo, s.peak, crossings, rampEnd or -1))
    return s
end

local SETPOINT = K.HEAT_AUTO_SETPOINT
print(("\n== control loop: auto mode, checkpoint %.0f K, demand = %.0f =="):format(SETPOINT, math.min(2 * 4, 4 * K.POWER_PER_LEVEL)))

local base = { auto = true, pwr = 4, maxHealth = 4, demand = 8, water = K.MAX_WATER }
local function with(t, extra) local o = {} for k, v in pairs(t) do o[k] = v end for k, v in pairs(extra or {}) do o[k] = v end return o end

run("stock, from cold", with(base, { aether = false, rod = 60 }), 300, 30)
run("aether, from cold", with(base, { aether = true, rod = 60 }), 300, 30)
run("aether, hs fitted, from cold", with(base, { aether = true, rod = 60, hs = true }), 300, 30)

print("\n== settle (600 s run, last 200 s window) ==")
settle("stock from cold", with(base, { aether = false, rod = 60 }), 900, 200)
settle("aether from cold", with(base, { aether = true, rod = 60 }), 900, 200)
settle("aether rod 80", with(base, { aether = true, rod = 80 }), 900, 200)
settle("aether rod 20", with(base, { aether = true, rod = 20 }), 900, 200)
settle("aether hot start 700K", with(base, { aether = true, rod = 60, heat = 700, fission = 3000 }), 900, 200)
settle("aether noise, from cold", with(base, { aether = true, rod = 60, noise = true }), 900, 200)
settle("aether noise, hot start", with(base, { aether = true, rod = 60, heat = 900, fission = 8000, noise = true }), 900, 200)
settle("aether half demand", with(base, { aether = true, rod = 60, demand = 4 }), 900, 200)
settle("aether heatsink", with(base, { aether = true, rod = 60, hs = true }), 900, 200)
settle("aether dry start", with(base, { aether = true, rod = 60, water = 0 }), 900, 200)
settle("aether over-demand", with(base, { aether = true, rod = 60, demand = 30 }), 900, 200)
settle("aether pwr 2", with(base, { aether = true, rod = 60, pwr = 2 }), 900, 200)
settle("aether noise 30min", with(base, { aether = true, rod = 60, noise = true }), 1800, 900)

print("\n== MANUAL MODE (rod parked, auto off) ==")
local man = { auto = false, pwr = 4, maxHealth = 4, demand = 8, water = K.MAX_WATER }
-- rod% that is critical at the checkpoint, whatever the current map says
local critRod = rod_for_crit({ heat = SETPOINT, water = K.MAX_WATER, controlRod = 0 }, true)
print(("  critical-at-checkpoint rod = %.1f%%"):format(critRod or -1))
run("manual, rod at crit-at-checkpoint, cold start", with(man, { aether = true, rod = critRod + 5 }), 400, 20)
run("manual, rod at crit-at-checkpoint, noise", with(man, { aether = true, rod = critRod + 5, noise = true }), 600, 30)
run("manual, rod 10 above crit, noise", with(man, { aether = true, rod = critRod + 15, noise = true }), 600, 30)
run("manual, stock rod 50, noise", with(man, { aether = false, rod = 50, noise = true }), 600, 30)

print("\n== settle: manual mode, 1800 s, last 300 s ==")
settle("manual crit, noise", with(man, { aether = true, rod = critRod + 5, noise = true }), 1800, 300)
settle("manual crit+15, noise", with(man, { aether = true, rod = critRod + 15, noise = true }), 1800, 300)
settle("manual crit+30, noise", with(man, { aether = true, rod = critRod + 30, noise = true }), 1800, 300)

-- =====================================================================
-- SWEEP: score candidate AE sets on the two things the retune is for
--   (1) rod extension at which the core goes critical
--   (2) does the loop hold a checkpoint, or ring into the fire band
-- =====================================================================
local function stats(opts, secs, win)
    local s = newSim(opts)
    local lo, hi, sum, n = 1e9, -1e9, 0, 0
    local over700, over1400 = 0, 0
    while s.t < secs do
        tick(s, DT)
        if s.t > secs - win then
            lo = math.min(lo, s.heat); hi = math.max(hi, s.heat)
            sum = sum + s.heat; n = n + 1
        end
        if s.heat >= K.WARNING_LIMIT then over700 = over700 + 1 end
        if s.heat >= K.MELTDOWN_TEMP then over1400 = over1400 + 1 end
    end
    return { lo = lo, hi = hi, mean = sum / math.max(n, 1), peak = s.peak,
             dangerSec = over700 * DT, meltSec = over1400 * DT, fish = s.fission }
end

local function apply(ae)
    for k, v in pairs(ae) do AE[k] = v end
end

local cands = {
    { name = "rmax 0.3 (now)", HEAT_FLIP = 100, HEAT_SLOPE = 0.002, HEAT_COLD = 0.6, HEAT_HOT = 1.0, HEAT_RATE = 0.05, HEAT_RATE_MAX = 0.30 },
    { name = "rmax 1",         HEAT_FLIP = 100, HEAT_SLOPE = 0.002, HEAT_COLD = 0.6, HEAT_HOT = 1.0, HEAT_RATE = 0.05, HEAT_RATE_MAX = 1.0 },
    { name = "rmax 3",         HEAT_FLIP = 100, HEAT_SLOPE = 0.002, HEAT_COLD = 0.6, HEAT_HOT = 1.0, HEAT_RATE = 0.05, HEAT_RATE_MAX = 3.0 },
    { name = "rmax 5",         HEAT_FLIP = 100, HEAT_SLOPE = 0.002, HEAT_COLD = 0.6, HEAT_HOT = 1.0, HEAT_RATE = 0.05, HEAT_RATE_MAX = 5.0 },
    { name = "rmax 10",        HEAT_FLIP = 100, HEAT_SLOPE = 0.002, HEAT_COLD = 0.6, HEAT_HOT = 1.0, HEAT_RATE = 0.05, HEAT_RATE_MAX = 10.0 },
    { name = "r.03 rmax5",     HEAT_FLIP = 100, HEAT_SLOPE = 0.002, HEAT_COLD = 0.6, HEAT_HOT = 1.0, HEAT_RATE = 0.03, HEAT_RATE_MAX = 5.0 },
    { name = "r.08 rmax5",     HEAT_FLIP = 100, HEAT_SLOPE = 0.002, HEAT_COLD = 0.6, HEAT_HOT = 1.0, HEAT_RATE = 0.08, HEAT_RATE_MAX = 5.0 },
    { name = "old map rmax5",  HEAT_FLIP = 700, HEAT_SLOPE = 0.002143, HEAT_COLD = 1.5, HEAT_HOT = 0.9, HEAT_RATE = 0.05, HEAT_RATE_MAX = 5.0 },
}

print("\n== SWEEP: rod % for k=1 / control quality ==")
print("  candidate        rod@0 rod@300 rod@400 dry | auto-cold       peak | auto-hot peak | manual        peak | m+15  m+30  danger")
for _, c in ipairs(cands) do
    apply(c)
    local r0 = rod_for_crit({ heat = 0, water = K.MAX_WATER, controlRod = 0 }, true)
    local r3 = rod_for_crit({ heat = SETPOINT, water = K.MAX_WATER, controlRod = 0 }, true)
    local r4 = rod_for_crit({ heat = 400, water = K.MAX_WATER, controlRod = 0 }, true)
    local rd = rod_for_crit({ heat = SETPOINT, water = 0, controlRod = 0 }, true)

    math.randomseed(4242)
    local a = stats(with(base, { aether = true, rod = 60, noise = true }), 900, 250)
    math.randomseed(4242)
    local b = stats(with(base, { aether = true, rod = 60, heat = 900, fission = 8000, noise = true }), 900, 250)

    local MAN = { auto = false, pwr = 4, maxHealth = 4, demand = 8, water = K.MAX_WATER }
    local critRod = r3 or 50
    math.randomseed(4242)
    local m0 = stats(with(MAN, { aether = true, rod = critRod, noise = true }), 1800, 600)
    math.randomseed(4242)
    local m1 = stats(with(MAN, { aether = true, rod = critRod + 15, noise = true }), 1800, 600)
    math.randomseed(4242)
    local m2 = stats(with(MAN, { aether = true, rod = critRod + 30, noise = true }), 1800, 600)

    print(("  %-16s %5s %6s %7s %4s | %4.0f..%-4.0f %5.0f | %6.0f | %4.0f..%-4.0f %5.0f | %5.0f %5.0f %6.0f")
        :format(c.name,
            r0 and ("%.0f"):format(r0) or "none",
            r3 and ("%.0f"):format(r3) or "none",
            r4 and ("%.0f"):format(r4) or "none",
            rd and ("%.0f"):format(rd) or "none",
            a.lo, a.hi, a.peak, b.peak,
            m0.lo, m0.hi, m0.peak, m1.peak, m2.peak,
            m0.dangerSec + m1.dangerSec + m2.dangerSec))
end

-- =====================================================================
-- DISTURBANCE: does the loop come back from a heat spike and a load step?
--   +150 K at t=300 (the HIT_HEAT_SPIKE event), demand 8 -> 3 at t=600
-- =====================================================================
local function disturb(opts, secs)
    local s = newSim(opts)
    local spiked, stepped = false, false
    local peakAfter, recTime = 0, nil
    local demand = opts.demand
    while s.t < secs do
        tick(s, DT)
        if not spiked and s.t >= 300 then
            spiked = true
            s.heat = s.heat + K.HIT_HEAT_SPIKE or 150
            s.heat = s.heat + 150
        end
        if spiked and s.t > 300 then peakAfter = math.max(peakAfter, s.heat) end
        if not stepped and s.t >= 600 then
            stepped = true
            s.opts.demand = 3
        end
        if spiked and not recTime and s.t > 300 and math.abs(s.heat - K.HEAT_AUTO_SETPOINT) < 25 then
            recTime = s.t - 300
        end
    end
    return { peakAfter = peakAfter, recTime = recTime, tail = s.heat, lo = 0 }
end

print("\n== DISTURBANCE: +150 K spike at 300 s, demand 8->3 at 600 s (auto, aether) ==")
print("  candidate        spike peak  recover      final T")
for _, c in ipairs(cands) do
    if c.HEAT_FLIP == 100 then
        apply(c)
        math.randomseed(99)
        local d = disturb(with(base, { aether = true, rod = 60, noise = true }), 1200)
        print(("  %-16s %8.0f   %8s   %6.0f"):format(c.name, d.peakAfter,
            d.recTime and ("%.0fs"):format(d.recTime) or "never", d.tail))
    end
end
