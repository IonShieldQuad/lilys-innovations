# Lily's Innovations

An FTL: Multiverse addon (version 1.8.5) that adds seven custom ship systems and a set of boons granting weaker versions of them. It is Lua running on the Hyperspace framework, not a Factorio mod.

## What it does

Each system reuses a vanilla slot type, so ships buy and power it like the system it replaces.

| System | Slot | Power | Effect |
| --- | --- | --- | --- |
| Ablative Armor | shields | 2-8 | armor points absorb hull damage, regenerate faster with level and gain ion resistance; manning adds 20/40/60% regen |
| Dedicated Targeting Core | targeting | 1-4 | locks an enemy room: it gains visibility, attracts drones, +5% accuracy per core strength, doubled while cloaked |
| Shock Neutralizer | battery | 1-4 | one chosen room dissipates ion faster and gets bonus power in ion storms and near pulsars |
| Infusion Bay | medbay | 1-3 | produces infusions over time; crew carry and activate them from the UI, eight types from reconstitution to phoenix |
| ECM Suite | hacking | 1-3 | up to eight charges feeding seven abilities: offensive and defensive drone disruption, missiles, ECCM counter, jamming, EM disruption, supercharge |
| System Bracers | doors | 1-3 | redirects damage aimed at your other systems into itself; repairs at half speed |
| Fiber Liner | doors | 1-3 | reduces crew damage from projectiles and beams, with a 20% chance of one system damage per crew damage absorbed |

`data/events_special_boons.xml.append` adds seven events handing out `BOON_LILY_*` hidden augments, one per system, each with a smaller bonus.

## How it works

Systems are `<systemBlueprint>` entries in `data/blueprints.xml.append`, with title, description, `startPower`, `maxPower`, `upgradeCost` and `cost`. `data/hyperspace.xml.append` registers them under `customSystems` with `subSystem` and `mannable` flags, adds `systemPositions` slots for the UI, raises `subsystemLimit` to 10 for custom ships, and loads the eleven scripts.

Each system script drives its system through `script.on_internal_event`: UI built in `CONSTRUCT_SYSTEM_BOX` from sprites in `img/systemUI`, clicks in `SYSTEM_BOX_MOUSE_CLICK`, per-frame work in `SHIP_LOOP`, level text in `GET_LEVEL_DESCRIPTION`.

`lily_innovation_init.lua` is the handshake: it sets `Hyperspace.playerVariables["mods_lilyinno_init_check"]` on first init and, after 0.5 s of ship loop time, `mods.lilyinno.startOk`. `lily_extra_slots.lua` waits on that flag before adding a system slot (at two thirds hull cap) to the ship's `CustomShipSelect` definition on `LILYINNO_EXTRA_SYSSLOT`. ECM charges live in `userdata_table(shipManager, "mods.lilyinno.ecmsuite")`, mirrored into `playerVariables` so they survive saving.

`lily_innovation_events.lua` hooks `PRE_CREATE_CHOICEBOX` to add blue options to Multiverse events: medbay requirements become Infusion Bay, `PDS_DISABLE` becomes ECM Suite, and `MAGNET_ARM` choices gain an ASB Scrambler option.

Under `data/scripts_lily/`, the scripts run 2012, 1553, 1349, 1175, 725, 522, 464, 364, 133, 98 and 82 lines (ecm_suite, infusion_bay, ablative_armor, targeting_core, shock_neutralizer, system_bracers, fiber_liner, augments, events, init, extra_slots). With `data/blueprints.append.lua` at 568, the repo holds 12 Lua files and 9045 lines, matching the description's "12 Lua scripts, ~9k lines".

## Install

Copy the folder into FTL's `mods` directory and enable it in the FTL Mod Loader. `mod-appendix/metadata.xml` requires FTLMAN, warns against Slipstream and recommends patching last or after ship mods. There is no build step and no test suite.

`data/sector_data.xml.append` also lists `LILY_BEAM_*` and `LILY_FOCUS_*` weapon blueprints that nothing in the Lua here references. The Aseprite sources sit in `graphics/`, next to the exported PNGs in `img/`.
