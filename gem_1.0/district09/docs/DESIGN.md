# District 09: art direction and critique log

Fable (art director) wrote the breakdown and critiques; Opus built and applied them. The reference is `reference/sheet_full.jpg` plus the zoomed panel crops.

## Design breakdown (Fable, before building)

* **Buildings.** 3–6 storey walk-ups.
  * Storeys: ground 13 studs (the breakdown said 14), upper 11 (the breakdown said 12, but 11 fits the 5-stud Roblox character better).
  * Red-orange, brown, dark-red and orange brick, plus cream, tan and grey stucco.
  * Cream stone floor bands, quoins and cornices; only the two hero blocks get heavy projecting cornices.
* **Silhouette.** Tall tenements loom behind the low 2-storey shop row (RAMEN-YA, GENERAL STORE, LIQUOR). Parapets vary 2–3.5 studs.
* **Layout.** An E-W main street (28 wide) crosses a N-S street (24 wide), with 8-stud sidewalks, a 0.5 curb and worn zebra crossings.
  * The hero alley runs north between the F and G tenements, with fire escapes facing it. A service alley runs behind A/B, and a parking lot sits in the SE corner.
  * Wooden poles line the north sidewalk and the cross street, with a sagging web of wires and drops to the facades.
* **Palette** (sRGB):
  * Brick `#8A4A36` / `#6E4534` / `#7A3B2E` / `#B5623E`; stucco `#CFC2A6` / `#B8A283` / `#9A968C`; trim `#BDB3A0`.
  * Asphalt `#55524E`, sidewalk `#9B978E`, roof `#56575A`.
  * Fire escape `#4A3428`, dumpster `#3F6B45`.
  * Signs (desaturated): yellow `#C9A24A`, red `#A03E33`, green `#5E7A52`.
  * Interior: walls `#D9BE94`, ceiling `#CDB48C`, floor `#6B4A32`.
* **Lighting.**
  * Exterior: hazy late afternoon, warm sun `#FFE2B8` at about 35° from the SW, pale-blue sky with cloud.
  * Interior: golden sun `#FFC58A` raking through the east windows, 2700 K pendants and a bedside lamp.
* **What reads as "this sheet":**
  1. Brick tenements with cream bands and dense fire escapes.
  2. Service clutter (ACs, ducts, downpipes) and a wire web.
  3. A low shabby shop row with taller blocks behind.
  4. Decay (burned car, dumpsters, debris, cracked asphalt, worn crossings).
  5. A muted exterior against a warm interior.

## Round 1 critique (Fable) → fixes applied for round 2

| Critique | Fix |
|---|---|
| Everything too clean, cool, pale | Brick base → `#8A4A36` with ±15% per-brick variation; asphalt → `#55524E`; roof → `#56575A`; signs desaturated about 30%; paint lines dulled to `#B4B0A4` |
| Lighting flat/midday | Sun → `#FFE2B8` at 35°, strength 4.6–4.8; world fill 0.85; the sky ramp now actually blue above the horizon (the ramp was mapped wrongly in round 1) with clouds |
| Interior flat white ambient | World 0.25, sun `#FFC58A` at 25° through the E windows, stronger 2700 K lamps, fill light cut from 260 W to 60 W, walls `#D9BE94`, ceiling `#CDB48C`, narrower planks (0.7 stud) |
| Fire escapes thin black wire | New `fe_metal` rust-brown paint `#4A3428` (rust 0.55) on landings, stairs, ladders; grate holes softened |
| Roofs empty | About 1 extra item per 170 studs² of roof (vents, stacks, AC, ducts, boxes, crates), with spacing checks |
| Wires too thick | Radius 0.07 → 0.045 (drops 0.04) |
| Alley an 8-stud slot | Alley widened 12 → 20 studs (E and G moved east 8); alley faces get 50% window ACs plus more wall ACs |
| Iso roof-dominant | Lower, tighter ortho camera (175) on the intersection; background ring hidden |
| Street camera wrong composition | Camera moved square to the shop row on the south sidewalk |
| Wire through the apartment, corner column inside the room, sofa blocking the view | Drops re-targeted onto facades; quoins made L-shaped (1 stud deep); sofa removed; kitchen pieces set flush to the walls |

Not done (cost/benefit for this pass): splitting the big SW/NW footprints into L-shapes and courtyards, graffiti decals, car wheel arches.

## Round 2 critique (Fable) → fixes applied for round 3

Fable's verdicts on round 2: iso *almost*, interior *almost*, eye *almost*, street / alley / top *no*.

| Critique (rank) | Fix |
|---|---|
| 1. Shopfronts are black voids | Shop glass is now semi-transparent (`glass_shop`, alpha 0.45). Every storefront has a lit back wall (`shop_back` `#4A3A2A`, emission 0.35), a floor, 4 shelves of stock either side, and a counter behind the door |
| 2. Alley is a dead-end box | Building H (the vista block) removed, and the background ring kept open behind the alley, so the alley runs out to the skyline |
| 3. Backdrop unfinished | Background blocks are a hazy blue-grey `#8E9AA6` / `#9C938F`, untextured, to read as distance |
| 4. Brick-reveal "measles" on stucco | Patch coverage cut by about 65% (patch 0.35/0.25/0.30 → 0.12/0.08/0.10) |
| 5. Top-down palette/sun | Road back to neutral `#4B4C4E`; sun 72° for the top shot only |
| 7. Brick too large/orange | Brick tile 8 → 5.5 studs (smaller bricks); orange brick `#B5623E` → `#A65A3C` with more jitter |
| 8. Interior camera/floor | 18 mm at 5 studs, yawed toward the sunlit side; floor `#7A5236` |
| 9. Interior props off-scale | Books about 40% smaller; kitchen upper cabinet moved clear of the window; bin tucked by the island |
| 10. Toy-like street dressing | Pole radius 0.62 → 0.48; litter about 40% of its former size and count |
| Known | Street camera moved into the road (it stood under the market awning); alley trash moved off the camera line |

Not done in this pass: splitting blocks into 4–5 footprints each (6), a real depth fog (no volumetrics on this GPU, so the backdrop colour fakes it), and car bevels and hubcaps (10, partly).

## Round 3 (final) status

* The final renders are `renders/*_r3.png`, and the side-by-side sheets are `renders/compare_<shot>.png` (reference panel left, render right).
* **Close to the sheet:** iso, interior and eye level. These have the right palette, density, fire escapes, wire web and warm interior mood.
* **Weakest:**
  * *Street vs panel 3:* the reference is a wider, more cluttered telephoto with a skyline behind; ours is tighter.
  * *Top vs panel 2:* the reference has more, smaller footprints.
  * *Alley vista:* it ends on a flat hazy backdrop box.
* **Next steps if another pass is wanted:**
  1. Split each quadrant into 4–5 stepped footprints.
  2. Add a detailed background skyline (windowed blocks) and a compositor depth fog.
  3. Add graffiti and poster decals and car wheel arches.
  4. Add a wider, more cluttered street camera with layered buildings behind the shop row.
