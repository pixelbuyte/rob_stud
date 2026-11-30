# Raven Blade (`raven_blade`): asset tracker

Reference: `docs/blackline/reference/melee_raven_blade_stages.jpg` (only 512 × 286, so proportions are approximate) · Lane: gear · Budget: 2,000 tris
Generator: `blackline/blender/gear/build_gear.py --only raven_blade [--renders]` (spec in `gear_raven.py`, shared code in `gear_lib.py`)

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Module docstring in `gear_raven.py`: a fixed-blade combat knife with a spear-drop blade, a long fuller, a short false edge near the tip, an angular guard with a finger hook and a rivet, a ribbed rubber handle with finger grooves, and a pommel with a lanyard hole. Tiers per stage 6: Standard graphite, Rare charcoal, Premium desert, Animated (orange FX). |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 1.194 studs long (contract 0.9–1.2), 0.205 tall, 0.092 thick. Checked against the 0.9-stud proxy hand in `renders/rigcheck_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | The blade is built from profile sheets with per-vertex thickness: a 0.044 flat, the grind tapering to a 0.008 edge, and the spine thinning to 0.014 at the false edge. The guard, handle core, four raised ribs and the pommel are separate shells in `Body`. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevel, 0.006 wide, 2 segments. Painted fuller, flat/grind seam, guard rivet, lanyard hole and grip grooves feed the normal map. The fuller inlay is geometry on `Glow`. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | 50 charts at 829 px/stud on 1024, no overlaps. `Glow` is untextured. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | `M_Raven_Main` (base colour, packed metal/rough, normal; 3 embedded images) and `M_Raven_Glow`. Skins: `skins/raven_blade_{standard,rare,premium,animated}.png`, each with a glow colour in `rig.json`. Animated is a dark blade with an orange edge plus `"animated": true`, as on the sheet. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,192 tris: Body 1,160, Glow 32. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Sockets: Grip (0, 0, 0), the handle centre; Tip (0, −0.81, −0.005); Back (0, 0.10, 0.07). `renders/rigcheck_hands.png`: the hand closes on the handle. Moved-parts check: N/A (no moving parts). The shadow_tanto proportion note applies here too. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `skin_strip.png`, `compare_hero.png`, `icon.png`. The first render run ran out of memory in the denoiser (shared machine); renders now retry without the denoiser, and the second run completed normally. Differences from the sheet: its handle is more rounded and its guard thinner. The fuller inlay is our addition, so the Animated tier has something to glow. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |
