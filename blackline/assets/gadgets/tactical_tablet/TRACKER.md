# Tactical Tablet (`tactical_tablet`): asset tracker

Reference: the production sheet's "Tactical Tablet" panel (~3,200 tris, 2 materials, 2K texture, idle/tap/swipe, screen UI) and the TABLET turnaround, supplied outside the repo (`.claude/uploads/.../bafcba2e-image.png`, `576e3bbd-image.png`) · Lane: gear · Budget: 3,200 tris
Generator: `blackline/blender/gear/build_gear.py --only tactical_tablet [--renders]` (spec in `gear_tablet.py`). QA summary: `report.json`.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Module docstring in `gear_tablet.py`. The sheet shows a rugged tablet: chunky corner bumpers, side grips, a map UI on screen and orange corner accents. Brief: graphite/charcoal, restrained orange, a separate Screen object, and sockets Grip_L, Grip_R and Screen. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 1.223 × 0.124 × 0.75 studs across the grips. Held in both hands (`renders/rigcheck_hands.png`). |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | `Body`: a chamfered slab, a raised bezel, four corner bumpers with lips on both faces, rubber side grips on bridges, a back battery panel, two top buttons and an antenna nub. `Screen`: its own panel in the bezel recess. The screen faces the holder (+Y), because the contract's front (−Y) points away from the player. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevel (0.010, 2 segments). Painted orange inserts on the bumpers, an orange strip under the screen, back vents and stripe, and grip ridges. The screen UI is painted: header, map blocks and roads, an orange route and waypoint, and a side list. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Body: 96 charts at 431 px/stud on 1024. Screen: its own 512 atlas, 6 charts. No overlaps. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | Two materials, as on the sheet: `M_Tablet_Main` (base colour, packed metal/rough, normal) and `M_Tablet_Screen` (emissive UI texture); 4 embedded images. There is no Glow part, so the screen is the only emitter. Deviation: textures are 1024 / 512 per the asset contract, not the sheet's 2K. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 2,224 tris (Body and Screen), within 3,200 (`report.json`). |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | No moving parts; the idle, tap and swipe animations drive the screen texture and the hands. Sockets: Grip = Grip_R (0, 0, 0), the right-hand grip on −X, which is the origin; Grip_L (1.15, 0, 0); Screen (0.575, 0.049, 0), the centre of the screen surface, which faces +Y. `renders/rigcheck_hands.png`: proxy fists on both grips. The first hands camera sat between the fists; it was moved behind the tablet and re-rendered. Moved-parts check: N/A. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `icon.png` (256 px three-quarter view of the screen side, transparent). There is no `compare_hero.png` because the sheet is not in `docs/blackline/reference`; it was compared by eye. It matches on the rugged slab, corner bumpers, side handles, map UI and orange corner accents. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

QA verdict (qa-review): **SHIP WITH NOTES**. It is within budget, the origin is at the Grip, and the GLB re-imports
exactly. Note: textures are 1K, not the sheet's 2K.
