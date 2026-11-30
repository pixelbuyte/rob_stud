# Obsidian Blade (`obsidian_blade`): asset tracker

Reference: `docs/blackline/reference/melee_obsidian_blade.png` (look), `power_obsidian_magma_eruption.png` (size) · Lane: gear · Budget: 2,000 tris
Generator: `blackline/blender/gear/build_gear.py --only obsidian_blade [--renders]` (spec in `gear_obsidian.py`, shared code in `gear_lib.py`)

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Module docstring in `gear_obsidian.py`. The look sheet shows faceted volcanic glass with a jagged blade, orange lava cracks, horned crossguard with a diamond gem, spiral-wrapped grip and a diamond pommel. The power sheet shows the blade nearly as tall as the operator and held two-handed, so it is modelled as a greatsword, as the main session asked. Tiers: Standard (black/orange), Rare (steel blue), Premium (gold), Animated (violet). |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 3.55 studs long, 0.84 across the guard, 0.15 thick. The contract has no sword row; the length is taken from the power sheet (about the operator's height). `renders/rigcheck_hands.png` shows the 0.9-stud proxy hand on the long grip. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | A diamond-section blade: two strips (ridge to top edge and ridge to bottom edge) over 14 stations with jagged notches, 0.10 thick at the ridge thinning to 0.012 at the edges. It has a horned crossguard, a ferrule, a long grip with a raised 24-segment spiral wrap, and a pommel cap. Facets stay crisp (12° smoothing angle). |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevel (0.006). Painted dark veins on the facets and grooves on the guard. The lava cracks are real geometry on `Glow`: a zig-zag main crack with five branches, built as slabs that follow the faceted surface and fold over the ridge. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | 173 charts at 268 px/stud on 1024, no overlaps. The density is low because the sword is long; most of the detail is geometry and glow. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | `M_Obsidian_Main` (base colour, packed metal/rough, normal; 3 embedded images) and `M_Obsidian_Glow` (lava orange `[255,110,30]`). Skins: `skins/obsidian_blade_{standard,rare,premium,animated}.png`, each with a glow colour in `rig.json`. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,480 tris: Body 964, Glow 516. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Sockets: Grip (0, 0, 0), the grip centre; Tip (0, −3.01, 0); Back (0, −0.96, 0.06) on the blade, for a back-carry. `Glow` holds the cracks, guard gems and pommel gem; flare it for Magma Eruption (`rig.json` `magma`). `renders/rigcheck_hands.png`: the hand closes on the grip and the blade runs clear of it. The 0.9-stud proxy fist covers the whole 0.56-stud grip, so a second (Support) hand would need a longer grip or a smaller real hand. Moved-parts check: N/A (no moving parts). |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `skin_strip.png`, `compare_hero.png`, `icon.png`. Differences from the sheets: the cracks on the sheets are finer and more numerous; ours are fewer and thicker so they read at game distance and stay under budget. The sheet's guard is more sculpted. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

Note for the main session: this is a two-handed greatsword at 3.55 studs. If the first-person viewmodel needs it
shorter, a uniform scale on import keeps every `rig.json` coordinate valid (scale them by the same factor).
