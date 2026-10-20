# Aux. Compact Reactor — UI rework

Turns `graphics/reactorstuff.png` (the 290x290 concept sheet) into the panel the
game draws. Nothing is hand-placed at runtime: every layer is baked onto one
canvas and the Lua draws the whole stack at a single anchor.

## Pipeline

```
graphics/reactorstuff.png
  ├─ slice_reactorstuff.py   -> parts/*.png            (measured slices)
  ├─ gen_arc_geometry.py     -> arc_geometry.lua.txt   (baked clip geometry)
  ├─ compose_reactor_ui.py   -> img/systemUI/lily_aux_reactor2_*.png + ui_manifest.json
  ├─ preview_render.py       -> preview/state_*.png, preview/contact_sheet.png
  ├─ make_design_sheet.py    -> preview/design_sheet.png
  ├─ test_arc_fill.lua       -> checks the arc stencil against the sprite
  └─ check_ui_consistency.py -> Lua table vs manifest vs files on disk
```

Run in that order. `legacy/` holds the control rod and the two rod markers,
carried over from the previous UI because the sheet does not redraw them.

## Canvas convention

The panel is 57x145. Every emitted PNG is **67x155**: the panel inset by
`PAD = 5` on all four sides for the outer glow. The Lua draws every layer at
`(REACTOR_X, REACTOR_Y)` = `(34, -111)`.

That anchor is not arbitrary: the ECM suite box (`lily_ecm_suite.lua`, offset
37/-77 on a 64x118 canvas) and the old reactor both put their art's **left edge
at x=39 and their bottom at y=38** relative to the system icon. The new panel
keeps that corner, so it sits in the same place the other panels do.

## Two panel variants

Panel A (sheet `6,3`, 57x145) has a control row between the header and the heat
arc: two round keys flanking a striped capsule. Panel B (`6,152`, 57x135) is the
same panel with that row removed — and every element below the header measures
exactly **10 px higher** (arc 32→22, gauge 56→46, CRT 115→105, buttons 56→46).

So that row is the heatsink block, and B is the compact variant:

* **with the Extra Heatsinks augment** — full panel, the left key disconnects the
  loop, the right key connects it, the capsule between them is the saturation
  bar and blacks out when the loop is cut;
* **without it** — compact panel, the row is gone, and the Lua wraps everything
  below the header in a `GL_Translate(0, -10)` so the whole layout closes up.
  The header label is drawn outside that translation.

Mouse handling adds the same 10 px back before hit-testing.

## What was measured, not guessed

* **Heat arc** — the six 49x22 arc sprites placed at panel-local `(4,32)` land on
  the mock's own dome with a **0-pixel mismatch over all 511 opaque pixels**.
* **Header labels** — the seven 49x12 labels are ordered by *hue* in the sheet,
  not by game state. The green one matches the mock's header glyph-for-glyph
  (265/266 px), so green = NOMINAL and the yellow one below it = HEATING.
* **Buttons** — faces are 10 px wide at x = 131/144/157 (and 170/183/196 for the
  second icon on rows 207/219), pitch 13. The three palettes are
  `#a0a2ab` grey, `#ffffff` white, `#3a7fff` blue. A toggle-capable key also
  appears with a 1x2 `#fbf236` tab in the two columns flanking the face
  (x = face-1 and face+10, y+3..y+4) — that is the "on" marker, so toggles ship
  as two variants. Only auto and cables 1-4 have them; scram, locked, rad, water,
  vent and surge do not.
* **Bars** — 5x71, 24 segments on a 3px pitch. `bar_3`/`bar_4` are the dark/light
  blue pair (water), `bar_1`/`bar_2` the grey/gradient pair (power).
* **Rod gauge** — 21x57; its channel is 3 px wide, 51 tall.
* **CRT** — 19x12 screens; the live trace area inside is 15x8.
* **Core dial** — the fission needle's pivot is the dial centre, panel-local
  `(28, 47.5)` → canvas `(33, 53)`.

## Mapping onto the old UI

| old element | new element |
|---|---|
| 49x16 linear heat bar | 49x22 semicircular arc, swept 202.7°→336.3° |
| six zone bands | **five** zones (stall/heating/nominal/warning/danger); the meltdown zone still exists but is not marked, the gauge just pegs at heat ≥ 1400 |
| water bar 4x72 | 5x71 segmented bar (dark blue off, light blue on) |
| power bar 4x72 ×3 sprites | 5x71 grey base + gradient fill; potential = same fill at 42 % tint |
| rod bar + needles | the old **black rod** in a black channel, with the old **blue** (target) and **red** (current) markers either side |
| rotary fission needle | unchanged, now pivoting on the core dial |
| 7 status icons | 7 pre-rendered two-line labels in the header |
| shutdown button | **SCRAM** key (`X`): rods to 0, auto off |
| heatsink indicator | connect/disconnect keys in the heatsink row |
| auto + 4 cables | `A` + `1`–`4`; toggled keys show the yellow side tabs |
| new | ability key: locked / rad / water / vent / surge / nuke |
| new | CRT oscillograph: stability trace, one sample per 0.2 s |

## Known limits / re-tunables

* **The six arc palettes are near-identical.** Measured: saturation 0.44–0.45 and
  the same warm/cool ratio on all six; they differ mainly in luminance
  (128 → 202). The sweep and the header colour carry the zone. Reorder `ZONES` in
  `compose_reactor_ui.py` if a stronger ramp is wanted.
* **The `nuke` icon is drawn here**, not sliced — the sheet has lock/rad/water/
  vent/surge only. `build_nuke_button()` punches a mushroom silhouette into a copy
  of the rad face, so it inherits the body and palette.
* **Arc fill resolution.** The clip is baked as column-runs; against the ideal
  angular mask it scores IoU 0.90–0.998 across the sweep, worst at the very start
  (a handful of pixels below heat 100).
* **Ability effects are not implemented.** The key renders every state, is
  clickable and persists, but `useAbility()` only calls
  `mods.lilyinno.auxreactor.abilityEffects[name]` if one is registered.
* **Heatsink connect** keeps the existing rule (needs the augment, needs heat at
  or above nominal); the keys only cut or restore the loop.
* **The main chunk is at 153 top-level locals** (Lua's cap is 200, and going over
  makes the engine silently drop the whole file). The layout numbers live in one
  `local U = { ... }` table for that reason; `check_ui_consistency.py` fails if
  the count climbs past 195.
