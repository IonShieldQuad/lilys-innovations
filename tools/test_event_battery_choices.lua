-- Stub-engine harness for the aux reactor's Backup Battery choice cloning.
-- Loads data/scripts_lily/lily_innovation_events.lua against fakes and checks the
-- choices it adds. Run: lua tools/test_event_battery_choices.lua

local root = arg and arg[0] and arg[0]:match("^(.*)[/\\]tools[/\\]") or "."

-- ---------------------------------------------------------------- stubs
local registered = {}

script = { on_internal_event = function(id, fn) registered[id] = fn end }

local TEXT = {
    lily_eventtext_battery = "Backup Battery",
    lily_eventtext_battery_subsystem = "battery subsystem",
    lily_eventtext_aux_reactor = "Aux. Reactor",
    lily_eventtext_reactor_subsystem = "reactor",
    lily_eventtext_medbay1 = "Medbay",
    lily_eventtext_medbay2 = "Infusion Bay",
    lily_eventtext_infusion_bay1 = "medbay",
    lily_eventtext_infusion_bay2 = "infusion bay",
    lily_eventtext_pds_disable1 = "Signal Diluter",
    lily_eventtext_ecm_suite1 = "ECM Suite",
    lily_eventtext_ecm_asb_salvage_choice = "(ASB Scrambler) Proceed without fear of ASB.",
    lily_eventtext_ecm_asb_salvage = "salvage",
    lily_eventtext_ecm_asb_retarget = "retarget",
}

local INTERNAL = {
    HAS_EQUIPMENT = "HAS_EQUIPMENT",
    PRE_CREATE_CHOICEBOX = "PRE_CREATE_CHOICEBOX",
    POST_CREATE_CHOICEBOX = "POST_CREATE_CHOICEBOX",
}

Defines = { InternalEvents = INTERNAL, Chain = { CONTINUE = 0, RESET = 1, HALT = 2 } }

local function ChoiceReq() return {} end

Hyperspace = {
    ShipSystem = { NameToSystemId = function(name) return name end },
    Text = { GetText = function(_, key) return TEXT[key] or key end },  -- colon-call: self, key
    ChoiceReq = ChoiceReq,
    ships = { player = { iShipId = 0 } },
    App = { world = { space = nil, starMap = { worldLevel = 1 } } },
    playerVariables = {},
}

mods = {
    multiverse = {
        -- mirrors mods.multiverse.vter: 0-indexed value iterator over a SWIG vector
        vter = function(t)
            local i = -1
            local n = t.size and t.size() or #t
            return function()
                i = i + 1
                if i < n then return t[i] end
            end
        end,
        string_starts = function(s, p) return s:sub(1, #p) == p end,
        screen_fade = function() end,
        screen_shake = function() end,
        on_load_game = function() end,
    },
    lilyinno = {
        hasSystem = function() return false end,
        hasEquip = function() return 0 end,
        hasAug = function() return false end,
        deepCopy = function(t) return t end,
    },
}

-- ---------------------------------------------------------------- load
local path = root .. "/data/scripts_lily/lily_innovation_events.lua"
local chunk, err = loadfile(path)
if not chunk then print("LOAD FAILED: " .. tostring(err)); os.exit(1) end
chunk()

local pre = registered[INTERNAL.PRE_CREATE_CHOICEBOX]
if not pre then print("FAIL: no PRE_CREATE_CHOICEBOX handler registered"); os.exit(1) end

-- ---------------------------------------------------------------- fixtures
local function makeChoice(object, text, minLevel, blue, maxLevel)
    return {
        requirement = { object = object, min_level = minLevel or 0, max_level = maxLevel, blue = blue },
        text = { GetText = function() return text end },
        event = { reward = {} },
        hiddenReward = true,
    }
end

local function run(eventName, choices)
    local added = {}
    -- a SWIG-like vector: 0-indexed values plus size()
    local vec = {}
    for i, c in ipairs(choices) do vec[i - 1] = c end
    vec.size = function() return #choices end
    local event = {
        eventName = eventName,
        GetChoices = function() return vec end,
        AddChoice = function(self_, ev, txt, req, hidden)
            added[#added + 1] = { text = txt, req = req, ev = ev, hidden = hidden }
        end,
    }
    pre(event)
    return added
end

-- ---------------------------------------------------------------- checks
local cases = {}

cases[#cases + 1] = {
    name = "droppoint zoltan blue option",
    eventName = "DISTRESS_DROPPOINT_ZOLTAN",
    choices = { makeChoice("battery", "(Backup Battery) Use your battery subsystem to jumpstart it.", 1, true) },
    expectAdds = 1,
    expectText = "(Aux. Reactor) Use your reactor to jumpstart it.",
    expectMin = 1,
}
cases[#cases + 1] = {
    name = "judges boon (spare power, no battery mention)",
    eventName = "THE_JUDGES_ENGI_REAL",
    choices = { makeChoice("battery", "(Backup Battery) Use your extra power to overcharge their systems.", 1, true) },
    expectAdds = 1,
    expectText = "(Aux. Reactor) Use your extra power to overcharge their systems.",
    expectMin = 1,
}
cases[#cases + 1] = {
    name = "old guard ion blast",
    eventName = "OG_IRON_FOR_SCIENCE_ION_BLAST",
    choices = { makeChoice("battery", "(Backup Battery) Use your battery subsystem to jump-start the system.", 1, true) },
    expectAdds = 1,
    expectText = "(Aux. Reactor) Use your reactor to jump-start the system.",
    expectMin = 1,
}
cases[#cases + 1] = {
    name = "forgotten races storm auto",
    eventName = "FR_NEUTRAL_COMMONWEALTH_STORM_AUTO",
    choices = { makeChoice("battery", "(Backup Battery) Use your battery subsystem to jump-start the Auto's systems.", 1, true) },
    expectAdds = 1,
    expectText = "(Aux. Reactor) Use your reactor to jump-start the Auto's systems.",
    expectMin = 1,
}
cases[#cases + 1] = {
    name = "storage upgrade row must stay battery-only",
    eventName = "STORAGE_CHECK_SYSTEM",
    choices = { makeChoice("battery", "Battery.", 1, false) },
    expectAdds = 0,
}
cases[#cases + 1] = {
    name = "smuggler shop row must stay battery-only",
    eventName = "PIP_SMUGGLER_WORKSHOP_DOCK",
    choices = { makeChoice("battery", "(Backup Battery) Let the smuggler install one for you.", 1, false) },
    expectAdds = 0,
}
cases[#cases + 1] = {
    name = "promo terminal must not hand out a free system",
    eventName = "LILYINNO_PROMO_CLICKED",
    choices = { makeChoice("battery", "(Backup Battery) Install Shock Neutralizer Subsystem.", 0, true) },
    expectAdds = 0,
}
cases[#cases + 1] = {
    name = "level-0 battery req still needs a live reactor",
    eventName = "SOME_MOD_EVENT",
    choices = { makeChoice("battery", "(Backup Battery) Power the array.", 0, true) },
    expectAdds = 1,
    expectText = "(Aux. Reactor) Power the array.",
    expectMin = 1,
}
cases[#cases + 1] = {
    name = "source max level is carried over",
    eventName = "SOME_MOD_EVENT",
    choices = { makeChoice("battery", "(Backup Battery) Power the array.", 2, true, 3) },
    expectAdds = 1,
    expectText = "(Aux. Reactor) Power the array.",
    expectMin = 2,
}
cases[#cases + 1] = {
    name = "medbay choice untouched by the battery pass",
    eventName = "SOME_MEDBAY_EVENT",
    choices = { makeChoice("medbay", "(Medbay) Heal the wounded.", 2, true) },
    expectAdds = 0,
}

local failures = 0
for _, c in ipairs(cases) do
    local all = run(c.eventName, c.choices)
    -- only the reactor twins are this test's business; other passes (medbay, ECM) add their own
    local added = {}
    for _, a in ipairs(all) do
        if a.req.object == "lily_aux_reactor" then added[#added + 1] = a end
    end
    local ok, why = true, {}
    if #added ~= c.expectAdds then
        ok = false
        why[#why + 1] = string.format("added %d reactor choices, expected %d", #added, c.expectAdds)
    end
    if ok and c.expectAdds > 0 then
        local a = added[1]
        if a.req.object ~= "lily_aux_reactor" then
            ok = false; why[#why + 1] = "req.object=" .. tostring(a.req.object)
        end
        if a.req.blue ~= true then
            ok = false; why[#why + 1] = "req.blue not true"
        end
        if a.req.min_level ~= c.expectMin then
            ok = false; why[#why + 1] = string.format("min_level=%s expected %d", tostring(a.req.min_level), c.expectMin)
        end
        if a.text ~= c.expectText then
            ok = false; why[#why + 1] = string.format("text=%q expected %q", tostring(a.text), c.expectText)
        end
        -- a missing/zero max in the source must open the range, never lock it at 0
        local srcMax = c.choices[1].requirement.max_level
        local expectMax = (srcMax and srcMax > 0) and srcMax or 2147483647
        if a.req.max_level ~= expectMax then
            ok = false
            why[#why + 1] = string.format("max_level=%s expected %s", tostring(a.req.max_level), tostring(expectMax))
        end
    end
    print(string.format("%-6s %s%s", ok and "ok" or "FAIL", c.name, ok and "" or ("  <- " .. table.concat(why, "; "))))
    if not ok then failures = failures + 1 end
end

-- the clone must not be marked as a non-blue (shop) row, and must reuse the source event
local added = run("DISTRESS_DROPPOINT_ZOLTAN",
    { makeChoice("battery", "(Backup Battery) Use your battery subsystem to jumpstart it.", 1, true) })
print(string.format("%-6s source event reused%s", added[1] and added[1].ev and "ok" or "FAIL",
    added[1] and added[1].ev and "" or "  <- clone lost its event"))
if not (added[1] and added[1].ev) then failures = failures + 1 end

-- existing passes must keep working: a medbay choice still gets its infusion bay twin
local medbayAdds = run("SOME_MEDBAY_EVENT", { makeChoice("medbay", "(Medbay) Heal the wounded.", 2, true) })
local infusion = false
for _, a in ipairs(medbayAdds) do
    if a.req.object == "lily_infusion_bay" then infusion = true end
end
print(string.format("%-6s medbay still clones into the infusion bay", infusion and "ok" or "FAIL"))
if not infusion then failures = failures + 1 end

-- a choicebox built twice for the same event must not stack duplicate twins
do
    local vec, texts = {}, {}
    local src = makeChoice("battery", "(Backup Battery) Use your battery subsystem to jumpstart it.", 1, true)
    vec[0] = src
    vec.size = function() return #texts + 1 end
    local event = {
        eventName = "DISTRESS_DROPPOINT_ZOLTAN",
        GetChoices = function() return vec end,
        AddChoice = function(_, ev, txt, req)
            texts[#texts + 1] = txt
            vec[#texts] = { requirement = req, text = { GetText = function() return txt end },
                event = ev, hiddenReward = true }
        end,
    }
    pre(event)
    pre(event)
    local twins = 0
    for _, t in ipairs(texts) do
        if t == "(Aux. Reactor) Use your reactor to jumpstart it." then twins = twins + 1 end
    end
    print(string.format("%-6s second build does not duplicate the twin", twins == 1 and "ok" or "FAIL"))
    if twins ~= 1 then failures = failures + 1 end
end

-- the whole handler must still register HAS_EQUIPMENT (ECM scrambler) untouched
print(string.format("%-6s HAS_EQUIPMENT handler still registered", registered[INTERNAL.HAS_EQUIPMENT] and "ok" or "FAIL"))
if not registered[INTERNAL.HAS_EQUIPMENT] then failures = failures + 1 end

print()
print(failures == 0 and "ALL PASS" or (failures .. " FAILURE(S)"))
os.exit(failures == 0 and 0 or 1)
