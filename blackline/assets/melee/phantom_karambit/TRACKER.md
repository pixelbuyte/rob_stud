# Phantom Karambit (`phantom_karambit`): asset tracker

Reference: `docs/blackline/reference/melee_phantom_karambit.png` · Lane: gear · Budget: 2,000 tris
Generator: `blackline/blender/gear/build_gear.py --only phantom_karambit [--renders]` (spec in `gear_karambit.py`, shared code in `gear_lib.py`)

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Module docstring in `gear_karambit.py`: a claw blade hooking down to the tip, with the edge on the inner curve, an angular bolster, a handle with an armoured top panel (`///` and a triangle), and a thick finger ring at the back. Glow in Standard is violet: the ring's inner band, `///`, the triangle and a grind-line accent on both faces. Tiers per the sheet: Standard (dark, violet glow), Rare (silver), Premium (gold), Animated (violet). |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 0.99 studs long (Y), 0.53 tall, 0.10 thick. Checked against the 0.9-stud proxy hand in `renders/rigcheck_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | The blade is built from quadratic Bézier spine and edge curves: a flat on the spine side and a grind strip that tapers to a 0.008 edge, thinning toward the tip. The bolster, handle core, armoured top panel, side scale plates and faceted finger ring are separate shells in `Body`. After the first render the claw was deepened: the tip now drops to −0.42 below the handle and curls slightly back, as on the sheet. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevel, 0.006 wide, 2 segments. Painted diagonal grip grooves on the side plates, a seam under the spine bevel, and rivets on the bolster feed the normal map. Markings are real geometry on `Glow`. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Auto atlas: 43 charts at 690 px/stud on 1024, no overlaps. `Glow` has no texture. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | `M_Karambit_Main` (base colour, packed metal/rough, normal; 3 embedded images) and `M_Karambit_Glow`. Skins: `skins/phantom_karambit_{standard,rare,premium,animated}.png`, each with a glow colour in `rig.json`. Deviation, the same as the tanto's: Animated is a violet base colour plus `"animated": true`, not the Standard texture. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,736 tris (Body 1,352, Glow 384). 2 parts. Closed shells only. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Sockets: Grip (0, 0, 0) = handle centre; Tip (0, −0.56, −0.42); Back (0, 0, 0.10) on the top panel. `renders/rigcheck_hands.png`: the hand closes on the handle; only the claw shows in front of the 0.9-stud proxy fist, and the ring sits inside it. Moved-parts check: N/A (melee has no moving parts). The proportion note in the shadow_tanto tracker applies here too. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `skin_strip.png`, `compare_hero.png`. Differences from the sheet's Final panel: the sheet's handle arches upward into the ring, while ours is straight; its top armour is more sculpted; and its edge glows violet along the whole inner curve, where ours is a bright steel edge with a violet grind line. The claw depth and ring size now match. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

Reset notes: the blade shape is set by `TIP` and the two Bézier control points at the top of `gear_karambit.py`, so a
deeper or shallower claw is a three-number change.
