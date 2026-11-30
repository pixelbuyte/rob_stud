# Frost Axe (`frost_axe`): asset tracker

Reference: `docs/blackline/reference/melee_frost_axe.png`, plus `power_frost_axe_glacial_slam.png` · Lane: gear · Budget: 2,000 tris
Generator: `blackline/blender/gear/build_gear.py --only frost_axe [--renders]` (spec in `gear_frost_axe.py`, shared code in `gear_lib.py`)

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Module docstring in `gear_frost_axe.py`. The sheet shows a one-handed ice axe: a crescent bit that curls up past the head, a back spike, a star emblem set in the socket, a wrapped grip with metal collars, a diamond pommel gem and floating ice shards. Tiers: Standard (Clean Ice), Rare (Glacial Aurora, violet), Premium (Frost Crown, gold), Animated (Arctic Flow). |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 1.51 studs long, 0.75 tall (head), 0.14 thick. The contract has no axe row; the length is taken from the sheet's third-person panel. Checked against the 0.9-stud proxy hand in `renders/rigcheck_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | The crescent bit is a profile sheet with per-vertex thickness (0.064 at the socket, 0.010 at the edge). It has a head socket block, a front point, a back spike, the haft, five wrap bands, three collars and a pommel cap. After the first render the crescent was reshaped so the upper horn curls up past the head, as on the sheet. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevel (0.007). Painted ice veins on the blade and grooves on the socket block feed the normal map. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | 85 charts at 508 px/stud on 1024, no overlaps. Glow parts are untextured. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | `M_FrostAxe_Main` (base colour, packed metal/rough, normal; 3 embedded images) and `M_FrostAxe_Glow`, shared by `Glow` and `Crystal`. Skins: `skins/frost_axe_{standard,rare,premium,animated}.png`, each with a glow colour in `rig.json`. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,528 tris: Body 1,284, Glow 84, Crystal 160. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Parts: `Body`; `Glow`, ONLY the icy strip wrapping the cutting edge, so the game can flare it for Glacial Slam; `Crystal`, the always-on ice (star emblems, pommel gem, shards). Sockets: Grip (0, 0, 0); Tip (0, −0.929, −0.256), the furthest point of the cutting edge; ImpactPoint (0, −0.68, −0.05), the head centre where the slam lands; Back (0, 0.10, 0.05). `rig.json` `slam`: radius 18 studs (5 m at 3.57 studs/m), flare part Glow. `renders/rigcheck_hands.png`: the hand closes on the wrapped grip. Moved-parts check: N/A (no moving parts). |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `skin_strip.png`, `compare_hero.png`, `icon.png`. Differences from the sheet: its head is an ornate four-point star frame, while ours is a block with a star emblem. Its blade is a translucent crystal with a bright internal glow; ours is an opaque pale blue with painted veins, since the game mesh cannot be translucent. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |
