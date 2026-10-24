# Aux. Compact Reactor — UI rework

Turns `graphics/reactorstuff.png` (the 290x290 concept sheet) into the panel the
game draws. Nothing is hand-placed at runtime: every layer is baked onto one
canvas and the Lua draws the whole stack at a single anchor.

## Where the art comes from

The panel was cut out of `graphics/reactorstuff.png` once, by a throwing-away
slicer/composer pair that also baked the offsets into full-canvas layers. That
job is finished: **the PNGs in `img/systemUI` are the source now**, and they are
maintained by hand. The generator, the preview renderer and the one-shot Lua
rewrite scripts are gone, so nothing in the repo can regenerate over them.

What is left here is what is still useful after the fact:

* `README.md` — this document: layout, offsets, and the rules the art has to fit.
* `ui_manifest.json` — the measured rects (arc origin, gaps, needle pivot,
  fission face, heatsink capsule) that the Lua and the checker both read.
* `check_ui_consistency.py` — Lua vs manifest vs files on disk. Cheap to run,
  catches drift after a hand edit (missing texture, orphan texture, tooltip key
  with no string, local count over the ceiling).
* `arc_geometry.lua.txt` — a frozen copy of the baked `ARC_SEGS` clip table, kept
  only so the checker can notice if the table in the Lua drifts from it.
* `test_arc_fill.lua` — rasterises `stencil_arc()` and scores it against the
  sprite, for when the arc code is touched.
* `legacy/` — the control rod, its two markers and the orange alarm screen
  carried over from the previous UI, because the sheet does not redraw them.

Editing art by hand is fine and expected; keep the canvas at 67x155 with the
art already offset, and nothing in the Lua has to move.

## Canvas convention

The panel is 57x145. Every emitted PNG is **67x155**: the panel inset by
`PAD = 5` on all four sides for the outer glow. The Lua draws every layer at
`(REACTOR_X, REACTOR_Y)` = `(34, -111)`.

That anchor is not arbitrary: the ECM suite box (`lily_ecm_suite.lua`, offset
37/-77 on a 64x118 canvas) and the old reactor both put their art's **left edge
at x=39 and their bottom at y=38** relative to the system icon.

## Compact mode

Without the Extra Heatsinks augment the panel drops its control row and the frame
is 10 px shorter — but nothing inside it moves:

* the frame and the header label are drawn **10 px lower** (verified: full bbox
  top 5, compact bbox top 15, both bottoms at 150);
* the heat arc, both bars, the rod gauge, the buttons and the CRT keep their
  exact full-panel positions, so the panel simply loses the strip at the top.

That means one set of body art serves both panels: only `base_c` and
`status_*_c` exist twice.

## What was measured, not guessed

* **Heat arc** — the six 49x22 arc sprites placed at canvas `(9,37)` land on the
  mock's own dome with a **0-pixel mismatch over all 511 opaque pixels**.
* **Status labels** — seven 49x12 labels at `x=132, y=12+17i`, ordered by
  severity: OFFLINE(grey) STALL(cyan) NOMINAL(green) HEATING(yellow)
  WARNING(orange) DANGER(red) GOODBYE(dark red). The words were pinned down two
  independent ways: the old UI shipped one asset per state with exactly these
  names, and the ink-mass ranking of the sheet's labels (stall < danger <
  offline < nominal < heating < goodbye < warning) matches the old assets rank
  for rank.
* **Buttons** — faces are **12x8** (ability keys 12x11), not 10x8: a 1 px inset
  top/bottom row, 3 px thick rounded sides, transparent interior, glyph punched
  in the palette colour. Palette columns at x = 130/143/156 (second group
  169/182/195), pitch 13; icon rows y = 141,150,159,168,177,186 (pitch 9) plus
  the tall rows 207/219. The sprite is 14 px wide: one spare column either side
  carries the 1x2 `#fbf236` toggle tab. Icons: A, X, 1-4 (all toggle-capable
  except X), then rad/vent/locked/surge on the tall rows.

## Buttons

They are plain `Hyperspace.Button` objects — the engine resolves `_off` /
`_on` / `_select2` from `bActive` and `bHover` itself, so there is no palette or
hover-frame code anywhere.

* **Toggles** (auto and cables 1-4) are *two* objects in the same slot:
  `<key>_n` is the plain face, `<key>_t` the one with the yellow side tabs.
  Exactly one is live — `pick_btn()` returns the live one and clears the twin's
  `bActive`/`bHover`, so the dead copy is never drawn, hovered or clickable.
* **Ability keys never toggle**: one object per icon in the tall slot, and only
  the equipped one is rendered.
* Each object owns a 14 x h sprite and is placed with
  `OnInit(prefix, Point(REACTOR_X + BTN_SPRITE_X, REACTOR_Y + BTN_Y[slot]))`;
  its hitbox is local to the button (x=1, w=12, so the tab columns are not
  clickable).
* **Bars** — 5x71, 24 segments on a 3 px pitch. `bar_3`/`bar_4` are the dark/light
  blue pair (water), `bar_1`/`bar_2` the grey/gradient pair (power).
* **Rod gauge** — 21x57; its channel is 3 px wide, 51 tall.
* **CRT** — 19x12 screens; the live trace area inside is 15x8.
* **Core dial** — the fission needle's pivot is the dial centre, canvas `(33,53)`.

## Mapping onto the old UI

| old element | new element |
|---|---|
| 49x16 linear heat bar | 49x22 semicircular arc, swept 202.7°→336.3° |
| six zone bands | **five** zones; the meltdown zone still exists but is not marked, the gauge pegs at heat ≥ 1400 |
| water bar 4x72 | 5x71 segmented bar (dark blue off, light blue on) |
| power bar 4x72 ×3 sprites | 5x71 grey base + gradient fill; potential = same fill at 42 % tint |
| rod bar + needles | the old **black rod** in a black channel, the old **blue** (target) and **red** (current) markers either side |
| rotary fission needle | unchanged, now pivoting on the core dial |
| 7 status icons | 7 pre-rendered two-line labels in the header |
| shutdown button | **SCRAM** (`X`): rods to 0, auto off |
| heatsink indicator | connect/disconnect keys in the heatsink row (full panel only) |
| auto + 4 cables | `A` + `1`–`4`, available through the engine's Button |
| new | ability key: locked / rad / nuke / water / vent |
| fission gauge face | the dial screen turns orange once heat >= 700 or fission >= the safe limit (same rule the old UI used) |
| new | CRT oscillograph + orange screen on danger |

## State ladder

The label follows the heat zone; fission and stability can push it up a step.

| label | when |
|---|---|
| OFFLINE | rods at 0 **and** fission dead — reads whatever the heat is; only GOODBYE outranks it |
| STALL | blue zone (<100) with the rod still out |
| HEATING | yellow zone (100-200): enough fission to measurably gain heat |
| NOMINAL | green zone (200-400), nothing wrong |
| WARNING | orange zone (400-700), fission over the safe limit (5000), or stability < 50 |
| DANGER | red zone (700-1400), stability <= 25, or fission > 50000 |
| GOODBYE | meltdown zone (>=1400) — past the point of recovery |

## Indicators after the core dies

A dead reactor still holds heat, so the panel does not go blank: the heat arc
keeps reading, the fission needle stays on its dial and the scope draws a
flatline. Only the buttons go inert.

## Tooltips

Every element answers on hover, the same way the ECM suite does:
`Hyperspace.Mouse.bForceTooltip` plus `Hyperspace.Mouse.tooltip`, with the text
coming from `data/text_tooltips.xml.append`.

* Buttons use their own `bHover`; the text is looked up per button (`auto`,
  `scram`, `cable` with the cable number, `ability` with the ability name).
* Everything else is a canvas-space rect in `TIP_RECTS` — status, fission dial,
  heat arc, coolant, power, rod and stability — checked against the last mouse
  position recorded by the mouse-move hook. A hovered button always wins.
* The heatsink keys are `Hyperspace.Button` objects (11x8) and report through
  their own `bHover`, like the rest.
* Only the header rect moves with the compact frame.

`check_ui_consistency.py` fails if the Lua asks for a tooltip key that is not in
the text append.

## Fission alarm screen

The core dial swaps to an orange face when `fission >= FISSION_DANGER` (5000) or
`heat >= WARNING_LIMIT` (700) with any meaningful fission — the exact rule from
the previous implementation. The face is derived from the frame art itself
(`FISSION_FACE`), so it cannot drift out of alignment if the panel is retouched.

## Repairing a meltdown

Rebuilding the core is a clean restart: heat, fission, water and the rod all go to
zero, stability returns to full and any scram is cleared. The loop-level locals
are cleared with the state, otherwise the same tick's physics writes the old heat
straight back — that was why a repaired reactor used to come back hot.

## Stability

The core is stable while it is happy and gets progressively nastier to fly as it
isn't:

* **Green zone** — no drift at all. Stability holds.
* **Yellow and below** — heals at `STABILITY_RECOVER_RATE` (1 %/s), and at
  `STABILITY_RECOVER_OFFLINE` (4 %/s) when the rod is fully in.
* **Orange and up** — drains, plus fission over the safe limit and heavy rod
  movement add their own drains.

The instability term `instab = 1 - stability/100` then feeds three things:

| effect | how |
|---|---|
| output | `potentialOutput * (1 - 0.40 * instab)` — a fully unstable core loses 40 % |
| auto mode | the auto loop's commanded rod wanders by up to `STABILITY_AUTO_JITTER` (18 rod %), so it hunts and trips its own rod-shock drain |
| heat | the organic heat fluctuation is multiplied by `(1 + 2*instab)`, so the core's temperature wanders and has to be trimmed by hand |

## SCRAM

The X key no longer snaps the rod to zero. It clears auto, sets the rod target to
0 and drives the rod in at `SCRAM_ROD_SPEED = 62.5` %/s — far faster than the
20 %/s a manual pull can do, but still a visible travel. Once the rod bottoms out
the state is held for `SCRAM_HOLD = 5` s and then released, so the reactor can be
started again afterwards. Auto and cable selection are disabled while it runs.

## The oscillograph

Deliberately symbolic rather than a plottable signal: the trace is a scrolling
sum of two sines plus coherent noise, and stability drives three things at once —
vertical amplitude, roughness (the noise share grows as the square of
instability) and colour (green → yellow → red, every stop around 60 % HSL
lightness). At full stability it is a calm green wave; by the danger threshold it
is a spiky red scrawl. `oscPhase` advances in `ON_TICK`, so it animates even when
the player is not touching anything. On DANGER and GOODBYE the screen behind it
switches to the orange alarm fill.

## Rod speed

`ROD_GAINS_AUTO.maxUp/maxDown = 3.75/6.25` %/s and
`ROD_GAINS_MANUAL.maxUp/maxDown = 10/20` %/s — the whole set was scaled by 1/4.

## Augments

| augment | effect |
|---|---|
| Extra Heatsinks | adds the control row + heatsink panel (compact panel without it) |
| Containment Protocols | radiation on crew ×0.25 |
| Reinforced Casing | 30 % chance to shrug off reactor damage, otherwise ×0.7, and half the stability penalty |
| Aether Control Rod | inverts the reactivity terms (rod, rod speed, void, heat) and swaps the rod art for the black/green one; needs aether tech |
| Reactor Abilities | unlocks the ability key and enables `setAbility` swaps |

## Heatsink

Saturation is the whole mechanic: a connected sink pulls heat but conducts worse
as it fills (`HS_COOLING_RATE * (1 - sat/HS_SATURATION)`), and a disconnected one
sheds faster the hotter it is. The capsule fills left to right with the bright
art, and a green frame means the loop is connected, red means it is cut.

## Abilities

One key, one installed ability, per-ability cooldowns (`AB_COOLDOWN`).

| ability | gate | effect |
|---|---|---|
| Water Dump | green zone or hotter, tank >= 10 % | burns water to dump heat; stops at green (yellow if started from green) or at 10 % water |
| Radiation Vent | fission >= 25 % of the safe limit | blue 3-ring crew-damage burst (enemies included), ion at very high fission, dumps 12 % heat and 30 % fission |
| Surge | output > 0 and at least one cable | +1 power to every cabled system for 8 s, at 0.35 stability/s |
| Nuke | fission >= safe limit or heat >= 700 | detonates on the enemy ship with the meltdown AoE, then the reactor is broken, loses a level and resets |

## Known limits / re-tunables

* **The six arc palettes are near-identical.** Measured: saturation 0.44–0.45 and
  the same warm/cool ratio on all six; they differ mainly in luminance
  (128 → 202). The sweep and the header colour carry the zone.
* **`water` and `nuke` icons are drawn here**, not sliced — the sheet has
  locked/rad/vent/surge only. `build_drawn_button()` reuses the frame that all
  four tall faces share and stamps a glyph into it.
* **Arc fill resolution.** The clip is baked as column-runs; against the ideal
  angular mask it scores IoU 0.90–0.998, worst at the very start (a handful of
  pixels below heat 100).
* **Ability install/swap** runs off a player variable
  (`lily_aux_reactor_ability_select`) set by the picker in the storage menu, read
  every frame by `get_installed_ability()`; there is no `setAbility()` call in
  the loop. Without the Reactor Abilities augment the key stays locked.
* **Heatsink connect** keeps the existing rule (needs the augment, needs heat at
  or above nominal); the keys only cut or restore the loop.
* **The main chunk is at the top-level local ceiling** (Lua caps at 200 and
  going over makes the engine drop the whole file without saying so). The layout
  numbers live in one `local U = { ... }` table, and anything new goes into a
  table rather than a fresh `local`; `check_ui_consistency.py` fails past 195.
