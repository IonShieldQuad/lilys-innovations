# Aux. Compact Reactor — UI rework

Everything in this folder turns `graphics/reactorstuff.png` (the 290x290 concept
sheet) into the panel the game actually draws. Nothing here is hand-placed at
runtime: every layer is baked onto one canvas and the Lua draws the whole stack
at a single anchor.

## Pipeline

```
graphics/reactorstuff.png
  ├─ slice_reactorstuff.py   -> parts/*.png            (measured slices, 1:1)
  ├─ gen_arc_geometry.py     -> arc_geometry.lua.txt   (baked clip geometry)
  ├─ compose_reactor_ui.py   -> img/systemUI/lily_aux_reactor2_*.png + ui_manifest.json
  ├─ preview_render.py       -> preview/state_*.png, preview/contact_sheet.png
  ├─ make_design_sheet.py    -> preview/design_sheet.png
  ├─ test_arc_fill.lua       -> checks the arc stencil against the sprite
  └─ check_ui_consistency.py -> Lua constants vs manifest vs files on disk
```

Run order:

```
python graphics/reactor_ui/slice_reactorstuff.py
python graphics/reactor_ui/gen_arc_geometry.py
python graphics/reactor_ui/compose_reactor_ui.py
python graphics/reactor_ui/preview_render.py
python graphics/reactor_ui/make_design_sheet.py
lua  graphics/reactor_ui/test_arc_fill.lua data/scripts_lily/lily_aux_reactor.lua
python graphics/reactor_ui/check_ui_consistency.py
```

## Canvas convention

The panel is 57x145. Every emitted PNG is **67x155**: the panel inset by
`PAD = 5` on all four sides so the outer glow has room (the old art used 2-3 px).
The Lua draws every layer at `(REACTOR_X, REACTOR_Y)` = `(44, -111)`; the offsets
are baked, so nothing else in the code needs to know where an element sits.

`ui_manifest.json` holds the same numbers the Lua constants use, and
`check_ui_consistency.py` fails the build if the two drift apart.

## What was measured, not guessed

* **Panel A** (sheet `6,3`, 57x145) is the approved mock; panel B below it is the
  same panel with a different header, which is what shows the header is a
  swap-out.
* **Heat arc**: the six 49x22 arc sprites sit at (185,62)…(235,109). Placed at
  panel-local `(4,32)` one of them lands on the mock's own dome with a **0-pixel
  mismatch** over all 511 opaque pixels — that is where the arc belongs.
* **Header labels**: the seven 49x12 labels are ordered by *hue* in the sheet, not
  by game state. The green one matches the mock's header glyph-for-glyph
  (265/266 pixels), so green = NOMINAL and the yellow one below it = HEATING.
* **Bars**: 5x71, 24 segments on a 3px pitch, at x = 215/223/231/239. `bar_3`/`bar_4`
  are the dark/light blue pair (water), `bar_1`/`bar_2` the grey/gradient pair
  (power).
* **Rod gauge**: 21x57 at (213,141); its channel is 3 px wide, 51 tall.
* **CRT**: 19x12 screens at (238,141) dark and (238,154) light; the live trace area
  inside is 15x8.
* **Buttons**: 10x(8|11) faces on a 13px pitch, three palettes (grey `#a0a2ab`,
  white, blue `#3a7fff`) = unavailable / available / engaged.

## Mapping onto the old UI

| old element | new element |
|---|---|
| 49x16 linear heat bar | 49x22 semicircular arc, swept 202.7°→336.3° |
| heat zone stencil widths 7/7/11/6/6/7 px | zone shares 16/16/23/14/14/17 % of the sweep |
| water bar 4x72 | 5x71 segmented bar (dark→light blue) |
| power bar 4x72 ×3 sprites | 5x71 grey base + gradient fill; potential = same fill at 42 % tint |
| rod bar + 2 needles | 3x51 column in the gauge channel + green target / white current markers |
| rotary fission needle | unchanged, now pivots on the core dial at (29,53) |
| 7 status icons | 7 pre-rendered two-line labels in the header |
| heatsink on/off/disabled indicator | a real connect/disconnect button (`X` key) |
| auto button + arrows, 4 cable buttons | `A`, `1`–`4` keys; connected cables light blue |
| — | new `Ability` key: locked / rad / water / vent / surge / nuke |
| — | new CRT oscillograph: stability history, one sample per 0.25 s |

## Known limits / re-tunables

* **The six arc palettes are near-identical.** Measured: saturation 0.44–0.45 and
  the same warm/cool ratio on all six; they differ mainly in luminance
  (128 → 202). So the *sweep* and the header colour carry the zone, and the
  palette shift is subtle. If a stronger zone ramp is wanted, reorder `ZONES` in
  `compose_reactor_ui.py` (or repaint the tiles) — one edit, re-run.
* **The `nuke` icon is drawn here**, not sliced: the sheet ships lock/rad/water/
  vent/surge only. `build_nuke_button()` punches a mushroom silhouette into a copy
  of the rad face, so it inherits the exact body and palette.
* **Arc fill resolution.** The clip is baked as column-runs; against the ideal
  angular mask it scores IoU 0.90–0.998 across the sweep, worst at the very start
  of the gauge (a handful of pixels at heat < 100).
* **Ability effects are not implemented.** The key renders every state, is
  clickable, and persists, but `useAbility()` only calls
  `mods.lilyinno.auxreactor.abilityEffects[name]` if one is registered. Load one
  with `mods.lilyinno.auxreactor.setAbility("vent")` + a hook.
* **Heatsink connect** keeps the existing rule (needs the Extra Heatsinks
  augment, needs heat ≥ nominal); the button only lets you cut the loop.
* **Anchor is derived, not playtested.** `REACTOR_X/Y` keeps the panel's
  horizontal centre and bottom edge where the old 82x136 art had them
  (centre x 76.5, bottom y 38). If it sits wrong in-game, that is the one pair of
  numbers to nudge.
