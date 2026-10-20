"""Ability framework + effects for the aux reactor.  Run from the repo root:

    python graphics/reactor_ui/apply_lua_abilities.py
"""
import sys

P = "data/scripts_lily/lily_aux_reactor.lua"
s = open(P, encoding="utf-8").read().replace("\r\n", "\n")
orig = s


def sub1(old, new, what):
    global s
    if old not in s:
        print("MISSING: " + what)
        sys.exit(1)
    s = s.replace(old, new, 1)
    print("ok: " + what)


# --- ability keys: surge comes back for the Surge ability -------------------
sub1('local ABILITY_KEYS = { "locked", "rad", "nuke", "water", "vent" }',
     'local ABILITY_KEYS = { "locked", "rad", "water", "surge", "nuke" }', "ability keys")
sub1('''local BTN_KEYS = { "auto", "scram", "1", "2", "3", "4",
                   "locked", "rad", "nuke", "water", "vent" }''',
     '''local BTN_KEYS = { "auto", "scram", "1", "2", "3", "4",
                   "locked", "rad", "nuke", "water", "vent", "surge" }''', "btn keys")

# --- constants ------------------------------------------------------------
sub1('local SCRAM_HOLD      = 5.0      -- seconds at rod 0 before scram clears',
     '''local SCRAM_HOLD      = 5.0      -- seconds at rod 0 before scram clears

-- ============================================================
-- ABILITY TUNING
-- ============================================================
local AB_COOLDOWN      = { water = 8, rad = 25, surge = 30, nuke = 0 }
local WATER_DUMP_RATE  = 6.0      -- water units/s burned while dumping
local WATER_DUMP_HEAT  = 26.0     -- heat/s removed per unit burned, before scaling
local WATER_DUMP_FLOOR = 0.10     -- must stop with 10% of the tank left
local VENT_MIN_FISSION = 0.25     -- share of the safe limit needed to vent
local VENT_HEAT_SHED   = 0.12     -- share of current heat dumped instantly
local VENT_FISSION_CUT = 0.30     -- share of current fission burned off
local SURGE_DURATION   = 8.0
local SURGE_STAB_COST  = 0.35     -- stability %/s while surging
local SURGE_POWER      = 1        -- extra power per connected system
local NUKE_MIN_FISSION = 1.0      -- share of the safe limit needed to eject''',
     "ability constants")

# --- framework: insert before setAbility ----------------------------------
ANCHOR = """--- Ability key: which ability is currently loaded into the panel.  The UI shows
--- it and the button is live, but the effects themselves are not part of this
--- pass -- register `mods.lilyinno.auxreactor.abilityEffects[name]` and the
--- button will call it."""
abilities = '''-- ============================================================
-- ABILITIES
-- ============================================================

--- Abilities live on the panel key.  Each has a cooldown, a gate and either an
--- instant effect or a per-tick state in `state.abilityActive`.
--- @param name string
--- @return number cooldown seconds left
function mods.lilyinno.auxreactor.abilityCooldown(name)
    local shipManager = Hyperspace.ships.player
    if not shipManager then return 0 end
    local cd = _state(shipManager).abilityCooldowns
    return (cd and cd[name]) or 0
end

--- Can the loaded ability fire right now?  Returns ok, reason.
--- @return boolean, string?
local function ability_gate(name, shipManager, state)
    local heat = state.heat or 0
    local water = state.water or 0
    local fission = state.fission or 0
    local zone = getHeatZone(heat)
    if state.broken then return false, "locked" end
    if (state.abilityCooldowns or {})[name] and state.abilityCooldowns[name] > 0 then
        return false, "cooldown"
    end

    if name == "water" then
        if water < MAX_WATER * WATER_DUMP_FLOOR then return false, "water low" end
        if zone.id < 3 then return false, "too cold" end
    elseif name == "rad" then
        if fission < FISSION_DANGER * VENT_MIN_FISSION then return false, "fission low" end
    elseif name == "surge" then
        if (state.output or 0) <= 0 then return false, "no output" end
        local cables = getCables(shipManager)
        local n = 0
        for i = 1, 4 do if cables[i] then n = n + 1 end end
        if n == 0 then return false, "no cables" end
    elseif name == "nuke" then
        if fission < FISSION_DANGER * NUKE_MIN_FISSION and heat < WARNING_LIMIT then
            return false, "not critical"
        end
    end
    return true
end

--- Radiation vent: a blue AoE burst around the reactor that hurts crew (enemy
--- boarders included), never rooms, and dumps heat and fission.
local function ability_rad_burst(shipManager, state)
    local fission = state.fission or 0
    local heat = state.heat or 0
    local reactor = shipManager:GetSystem(SYS_REACTOR)
    if not reactor then return end
    local roomId = reactor.roomId

    local scale = clamp(fission / (4 * FISSION_DANGER), 0.25, 2.0)
    local crewDmg = math.floor(6 * scale)
    local ion = 0
    if fission >= 4 * FISSION_DANGER then
        ion = math.floor(2 * scale)
    end

    local hit = { [roomId] = true }
    local dmg = Hyperspace.Damage()
    dmg.iDamage = 0
    dmg.iSystemDamage = 0
    dmg.iPersDamage = crewDmg
    dmg.iIonDamage = ion
    dmg.fireChance = 0
    dmg.iStun = 6
    shipManager:DamageArea(shipManager:GetRoomCenter(roomId), dmg, true)

    local ring1 = get_adjacent_rooms(shipManager.iShipId, roomId, true)
    for adjRoomId, _ in pairs(ring1) do
        hit[adjRoomId] = true
        dmg = Hyperspace.Damage()
        dmg.iDamage = 0
        dmg.iSystemDamage = 0
        dmg.iPersDamage = math.ceil(crewDmg * 0.6)
        dmg.iIonDamage = ion
        dmg.iStun = 4
        shipManager:DamageArea(shipManager:GetRoomCenter(adjRoomId), dmg, true)
    end
    for adjRoomId, _ in pairs(ring1) do
        local ring2 = get_adjacent_rooms(shipManager.iShipId, adjRoomId, true)
        for r2id, _ in pairs(ring2) do
            if not hit[r2id] then
                hit[r2id] = true
                dmg = Hyperspace.Damage()
                dmg.iDamage = 0
                dmg.iSystemDamage = 0
                dmg.iPersDamage = math.ceil(crewDmg * 0.3)
                dmg.iIonDamage = ion
                shipManager:DamageArea(shipManager:GetRoomCenter(r2id), dmg, true)
            end
        end
    end

    local anim = Hyperspace.Animations:GetAnimation("lily_aux_reactor_explosion")
    local center = shipManager:GetRoomCenter(roomId)
    anim.position = Hyperspace.Pointf(center.x - 157.5, center.y - 157.5)
    anim:Start(false)
    table.insert(reactAnimations, { anim = anim, id = shipManager.iShipId })
    Hyperspace.Sounds:PlaySoundMix("lily_aux_reactor_shockwave", -1, false)

    state.heat = math.max(0, heat * (1 - VENT_HEAT_SHED))
    state.fission = math.max(MIN_FISSION, fission * (1 - VENT_FISSION_CUT))
end

--- Nuke: eject the core at the enemy ship.  It detonates there with the same
--- AoE a meltdown would have produced at this heat/fission, then the reactor is
--- gone: broken, one level lighter, and reset to cold.
local function ability_nuke(shipManager, state)
    local fission = state.fission or 0
    local heat = state.heat or 0
    local enemy = Hyperspace.ships.enemy or Hyperspace.ships(1)
    if enemy then
        local rooms = enemy.ship and enemy.ship.vRoomList or nil
        if rooms and #rooms > 0 then
            local target = rooms[math.random(#rooms)]:GetId()
            triggerExplosion(enemy, fission, heat, target)
        end
    end

    local reactor = shipManager:GetSystem(SYS_REACTOR)
    if reactor and (reactor.powerState.second or 1) > 1 then
        reactor.powerState.second = reactor.powerState.second - 1
    end

    state.broken = true
    state.controlRod = 0
    state.rodTarget = 0
    state.heat = 0
    state.fission = 0
    state.water = 0
    state.hsSaturation = 0
    state.stability = STABILITY_MAX
    state.destabilized = nil
    state.abilityActive = nil
    state.scram = false
    state.scramHold = nil
    triggerExplosion(shipManager, fission, heat, reactor and reactor.roomId)
end

--- Surge: shove extra power into every system a cable feeds, for a while, at the
--- cost of shaking the core loose.
local function ability_surge_start(shipManager, state)
    local cables = getCables(shipManager)
    local boosted = {}
    for i = 1, 4 do
        local roomId = cables[i]
        if roomId then
            local sys = shipManager:GetSystemAtRoom(roomId)
            if sys and not boosted[sys] then
                boosted[sys] = true
                local base = sys.powerState.second or 1
                sys.powerState.second = base + SURGE_POWER
                sys.powerState.first = math.min((sys.powerState.first or 0) + SURGE_POWER,
                    sys.powerState.second)
                state.surgeBoosted = state.surgeBoosted or {}
                table.insert(state.surgeBoosted, { sys = sys, base = base })
            end
        end
    end
    state.abilityActive = "surge"
    state.abilityTimer = SURGE_DURATION
end

local function ability_surge_end(shipManager, state)
    if state.surgeBoosted then
        for _, e in ipairs(state.surgeBoosted) do
            e.sys.powerState.second = e.base
            if e.sys.powerState.first > e.base then
                e.sys.powerState.first = e.base
            end
        end
    end
    state.surgeBoosted = nil
    state.abilityActive = nil
    state.abilityTimer = nil
end

--- Per-tick upkeep for the continuous abilities.  Called from the ship loop.
local function update_abilities(shipManager, state, dt)
    local cds = state.abilityCooldowns
    if cds then
        for k, v in pairs(cds) do
            if v > 0 then cds[k] = math.max(0, v - dt) end
        end
    end

    local active = state.abilityActive
    if not active then return end

    if active == "water" then
        local energy = state.water or 0
        local heat = state.heat or 0
        local zone = getHeatZone(heat)
        local stopZone = state.abilityStopZone or 3
        if energy < MAX_WATER * WATER_DUMP_FLOOR or zone.id <= stopZone then
            state.abilityActive = nil
            return
        end
        local burn = math.min(energy, WATER_DUMP_RATE * dt)
        state.water = math.max(0, energy - burn)
        state.heat = math.max(0, heat - burn * WATER_DUMP_HEAT)
    elseif active == "surge" then
        state.abilityTimer = (state.abilityTimer or 0) - dt
        state.stability = math.max(0, (state.stability or STABILITY_MAX) - SURGE_STAB_COST * dt)
        if state.abilityTimer <= 0 then
            ability_surge_end(shipManager, state)
        end
    end
end

mods.lilyinno.auxreactor.updateAbilities = update_abilities

--- Ability key: which ability is currently loaded into the panel.  The UI shows
--- it and the button is live, but the effects themselves are not part of this
--- pass -- register `mods.lilyinno.auxreactor.abilityEffects[name]` and the
--- button will call it.'''

sub1(ANCHOR, abilities, "ability framework")

# --- useAbility: gate, activate, cooldown ---------------------------------
sub1('''function mods.lilyinno.auxreactor.useAbility()
    local shipManager = Hyperspace.ships.player
    if not shipManager then return false end
    local state = _state(shipManager)
    if state.broken then return false end
    local name = state.ability or "locked"
    if name == "locked" then return false end
    local hook = mods.lilyinno.auxreactor.abilityEffects
        and mods.lilyinno.auxreactor.abilityEffects[name]
    if hook then hook(shipManager, state) end
    return true
end''',
'''function mods.lilyinno.auxreactor.useAbility()
    local shipManager = Hyperspace.ships.player
    if not shipManager then return false end
    local state = _state(shipManager)
    if state.broken then return false end
    local name = state.ability or "locked"
    if name == "locked" then return false end
    if not ability_gate(name, shipManager, state) then return false end

    local cold = 0
    if name == "water" then
        -- water is a burn: it runs until the tank is low or the heat is back in
        -- the green (or yellow, if it was started from green)
        local zone = getHeatZone(state.heat or 0)
        state.abilityStopZone = (zone.id >= 4) and 3 or 2
        state.abilityActive = "water"
    elseif name == "rad" then
        ability_rad_burst(shipManager, state)
        cold = AB_COOLDOWN.rad
    elseif name == "surge" then
        ability_surge_start(shipManager, state)
        cold = AB_COOLDOWN.surge
    elseif name == "nuke" then
        ability_nuke(shipManager, state)
        cold = AB_COOLDOWN.nuke
    end

    if name == "water" then cold = AB_COOLDOWN.water end
    if cold > 0 then
        state.abilityCooldowns = state.abilityCooldowns or {}
        state.abilityCooldowns[name] = cold
    end

    local hook = mods.lilyinno.auxreactor.abilityEffects
        and mods.lilyinno.auxreactor.abilityEffects[name]
    if hook then hook(shipManager, state) end
    return true
end''', "useAbility")

# --- hook the per-tick upkeep into the ship loop --------------------------
sub1('    -- ===== CORE STABILITY: degradation, recovery & events =====',
     """    -- ===== ABILITIES: cooldowns and the continuous ones =====
    -- (called through the module table: this loop sits above the ability block)
    mods.lilyinno.auxreactor.updateAbilities(shipManager, state, dt)

    -- ===== CORE STABILITY: degradation, recovery & events =====""",
     "ability tick")

open(P, "w", encoding="utf-8", newline="").write(s.replace("\n", "\r\n"))
print("\nwrote %s (%+d chars)" % (P, len(s) - len(orig)))
