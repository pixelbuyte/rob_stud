# Crimson Fang (`crimson_fang`): asset tracker

Reference: `docs/blackline/reference/melee_crimson_fang.png`, plus `power_shadow_tanto_dash.png` (Shadow Dash) · Lane: gear · Budget: 2,000 tris
Generator: `blackline/blender/gear/build_gear.py --only crimson_fang [--renders]` (spec in `gear_fang.py`, shared code in `gear_lib.py`)

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Module docstring in `gear_fang.py`. The sheet shows a long claw blade sweeping down to the tip, swept fins on the spine, an armoured top plate with red `///`, and a handle whose rear curls into a hook. Tiers: Standard (crimson), Rare (blue-violet), Premium (gold), Animated (magenta). |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 1.199 studs long (karambit class, 0.9–1.2), 0.47 tall, 0.10 thick. Checked against the 0.9-stud proxy hand in `renders/rigcheck_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | The blade is built from Bézier spine and edge curves, with a flat in two polygons and a grind strip tapering to a 0.008 edge, thinning toward the tip. It has three swept spine fins, an angular bolster, the handle core, an armoured top plate with a fin, and the hooked rear. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevel, 0.006 wide, 2 segments. Painted spine seam, grip grooves and bolster rivets feed the normal map. Markings are geometry on `Glow`. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | 54 charts at 593 px/stud on 1024, no overlaps. `Glow` is untextured. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | `M_Fang_Main` (base colour, packed metal/rough, normal; 3 embedded images) and `M_Fang_Glow` (red `[255,40,60]`). Skins: `skins/crimson_fang_{standard,rare,premium,animated}.png`, each with a glow colour in `rig.json`. Animated is a magenta base colour plus `"animated": true`, as on the sheet. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,470 tris: Body 1,278, Glow 192. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Sockets: Grip (0, 0, 0), the handle centre; Tip (0, −0.86, −0.30); Back (0, 0, 0.11); TrailTop (0, −0.528, 0.008) on the spine and TrailBottom (0, −0.488, −0.098) on the edge, at mid-blade. A Trail between them is about 0.11 studs wide; at 80% along the blade it would only have been 0.06 studs wide. `Glow` is a separate red part (`///` bars and the grind accent); `rig.json` `shadowDash` names the trail sockets and the glow part. `renders/rigcheck_hands.png`: the hand closes on the handle. Moved-parts check: N/A (no moving parts). |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `skin_strip.png`, `compare_hero.png`, `icon.png`. Differences from the sheet: its blade is broader, with a translucent red glow inside and more, longer fins that float off the spine. Its hook is a sculpted, ribbed curl; ours is a faceted plate. The silhouette, colours and `///` marks match. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |
