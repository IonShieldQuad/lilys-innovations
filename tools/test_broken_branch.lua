-- Verifies the BROKEN-branch dynamics of lily_aux_reactor.lua against the real
-- constants in that file.  Mirrors the patched branch math 1:1.
local SRC = "H:/Misc/lilys-innovations/data/scripts_lily/lily_aux_reactor.lua"

-- pull every numeric top-level constant straight out of the script
local consts, n = {}, 0
for line in io.lines(SRC) do
    local name, val = line:match("^local%s+([A-Z_]+)%s*=%s*([%d%.%-]+)%s*$")
    if name then
        consts[#consts + 1] = ("%s = %s"):format(name, val)
        n = n + 1
    end
end
local chunk = table.concat(consts, "\n") .. "\nreturn " .. "{"
for _, c in ipairs(consts) do chunk = chunk .. c:match("^([A-Z_]+)") .. "=" .. c:match("=%s*([%d%.%-]+)") .. "," end
chunk = chunk .. "}"
local K = assert(load(chunk))()

print(("loaded %d constants: K_BASE=%s K_ROD=%s HEAT_PER_FISSION=%s BROKEN_COOLING_RATE=%s STALL_TEMP=%s MELTDOWN_TEMP=%s")
    :format(n, K.K_BASE, K.K_ROD, K.HEAT_PER_FISSION, K.BROKEN_COOLING_RATE, K.STALL_TEMP, K.MELTDOWN_TEMP))

local BROKEN_K_MIN, BROKEN_K_MAX = 0.50, 0.95
local dt = 1.0
local clamp = function(v, lo, hi) if v < lo then return lo end if v > hi then return hi end return v end

-- one tick of the patched BROKEN branch (rod already settled, pwr=4, health/max=0.4)
local function tick(s, pwr, health_frac)
    local err = s.rodTarget - s.controlRod
    local drift = clamp(err, -10 * dt, 10 * dt)
    s.controlRod = clamp(s.controlRod + drift, 0, 100)
    s.rodSpeed = drift / math.max(dt, 0.001)

    local voidBonus = (1 - s.water / K.MAX_WATER) * K.WATER_FISSION_COEFF
    local heatBonus = math.max(0, s.heat - K.STALL_TEMP) / K.NOMINAL_LIMIT * K.HEAT_FISSION_COEFF
    local criticality = K.K_BASE + K.K_ROD * ((s.controlRod + 0.25 * (100 - s.controlRod)) / 100) * (1 + voidBonus + heatBonus) + s.rodSpeed * -K.ROD_SPEED_COEFF
    criticality = clamp(criticality, BROKEN_K_MIN, BROKEN_K_MAX)

    local fission = s.fission * criticality ^ (K.FISSION_RATE * dt)
    fission = clamp(fission, K.MIN_FISSION, K.MAX_FISSION_REAL)

    local decayHeat = fission * K.HEAT_PER_FISSION
    local brokenCooling = K.BROKEN_COOLING_RATE
        * (K.PASSIVE_COOLING_RATE * ((s.heat > K.NOMINAL_LIMIT) and (pwr + 1) or 1))
        * (s.heat ^ K.COOLING_EXPONENT)
    local heat = clamp(s.heat + (decayHeat - brokenCooling) * dt, 0, K.MAX_HEAT_SOFT)

    local water = s.water
    if water > 0 and heat > K.STALL_TEMP then
        local boil = K.WATER_BOILOFF_RATE * ((heat - K.STALL_TEMP) / (K.MELTDOWN_TEMP - K.STALL_TEMP)) * dt
        boil = math.min(boil, water * 0.3 * dt)
        boil = math.min(boil, 5.0 * dt)
        if boil > 0 then water = math.max(0, water - boil); heat = heat - boil * 2.0 end
    end
    s.fission, s.heat, s.water = fission, heat, water
    s.criticality = criticality
end

local function run(label, start)
    local s = { fission = start.fission, heat = start.heat, water = start.water,
                controlRod = start.rod, rodTarget = start.rod }
    print(("\n== %s =="):format(label))
    print("  t(s)  fission   heat    water  k")
    for t = 0, 240 do
        if t % 20 == 0 then
            print(("  %4d  %8.2f  %6.1f  %5.1f  %.3f"):format(t, s.fission, s.heat, s.water, s.criticality or 0))
        end
        tick(s, 4, 0.4)
    end
    -- time to inert (fission under 1% of start)
    local s2 = { fission = start.fission, heat = start.heat, water = start.water, controlRod = start.rod, rodTarget = start.rod }
    local t, target = 0, start.fission * 0.01
    while s2.fission > target and t < 2000 do tick(s2, 4, 0.4); t = t + 1 end
    print(("  -> 1%% of start fission after %d s (heat then %.0f, water %.0f)"):format(t, s2.heat, s2.water))
end

run("meltdown from max fission, full coolant", { fission = 2000000, heat = 1400, water = 100, rod = 90 })
run("meltdown mid-power, half coolant",      { fission = 5000, heat = 700, water = 50, rod = 90 })
run("meltdown low-power, dry",               { fission = 300, heat = 1400, water = 0, rod = 90 })
