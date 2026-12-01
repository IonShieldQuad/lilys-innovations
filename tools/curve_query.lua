-- Print the counter's rate rung and gain for a list of fission values, straight
-- out of the shipped module, so the audition renderer and this agree by
-- construction instead of by a copy of the curve.
--
--     lua tools/curve_query.lua 1000 4000 50000
--
local ROOT = (arg and arg[0] or ""):match("^(.*)[/\\]tools[/\\]") or "."
mods = { lilyinno = {} }
local plays = {}
Hyperspace = {
    metaVariables = {},
    Sounds = {
        PlaySoundMix = function(_, name, vol)
            plays[#plays + 1] = { name, vol }
            return -1
        end,
        StopChannel = function() end,
    },
}
local AB = assert(loadfile(ROOT .. "/data/scripts_lily/lily_aux_reactor_audio.lua"))()

--- The counter's call in this tick.  Selected by prefix, not by "last": the
--- horn and the survey meter can fire in the same tick and would win a
--- last-write test.
local function counter_call()
    local name, vol
    for _, p in ipairs(plays) do
        if p[1]:find("^lily_aux_geiger_") and p[1] ~= "lily_aux_geiger_harsh" then
            name, vol = p[1], p[2]
        end
    end
    return name, vol
end

for i = 1, #arg do
    local fission = tonumber(arg[i])
    if not fission then
        io.stderr:write("not a number: " .. tostring(arg[i]) .. "\n")
        os.exit(2)
    end
    local state = { fission = fission, stability = 100, water = 60, pumpShare = 0.6,
                    heat = 300, audio = { bedT = 0, geigerT = 0, breachT = 0.6, layers = {}, vol = 10 } }
    plays = {}
    AB.update(state, 0.05, { pwr = 4, maxPwr = 4, output = 3, nominal = 4,
                             health = 100, maxHealth = 100, heat = 300, zone = 3, broken = false })
    local name, vol = counter_call()
    if not name then
        io.stderr:write("no counter sound for " .. fission .. "\n")
        os.exit(2)
    end
    local gain = vol / AB.DIAL_REF   -- the dial's calibrated base at 10
    print(string.format("%d\t%s\t%.4f", fission, name, gain))
end
