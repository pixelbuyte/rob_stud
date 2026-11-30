# Tactical Baton (`tactical_baton`): asset tracker

Reference: `docs/blackline/reference/melee_tactical_baton.png`, plus `power_baton_kinetic_pulse.png` (Kinetic Pulse) · Lane: gear · Budget: 2,000 tris
Generator: `blackline/blender/gear/build_gear.py --only tactical_baton [--renders]` (spec in `gear_baton.py`, shared code in `gear_lib.py`)

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Module docstring in `gear_baton.py`. The sheet shows a segmented baton: a pommel cap with an orange triangle, a knurled grip, collars with orange rings, slotted side plates and a chamfered tip cap with a triangle. Tiers: Standard (black/orange), Rare (cold steel, blue), Premium (ceramic and gold), Animated (violet). The power is Kinetic Pulse (`EQUIPMENT_SPEC.md` section 3): a ground slam where the tip strikes the floor and a 5 m ring spreads from the impact point after a 0.35 s windup. (An earlier brief called it Kinetic Discharge, a line of lightning; `rig.json` `coil` was updated on 2026-11-29.) |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 0.89 studs collapsed, 1.51 extended, 0.13 thick. The contract has no baton row; the length is taken from the sheet's third-person panel. `renders/rigcheck_hands.png` shows the extended shaft reaching well clear of the 0.9-stud proxy fist. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | Four parts. `Body` is the handle: pommel cap, knurled grip, collars, side plates and the front collar. `Shaft_Inner` is the telescoping section: inner tube, two collars and the tip cap. `Coil` is three emissive rings on the tip cap. `Glow` is the orange rings on the handle and the pommel triangle. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevels. Painted knurling on the grip, slot lines on the side plates, painted accent rings on the shaft collars and a triangle on the tip-cap end. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | 90 charts at 803 px/stud on 1024, no overlaps. Glow parts are untextured. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | `M_Baton_Main` (base colour, packed metal/rough, normal; 3 embedded images) and `M_Baton_Glow`, shared by `Glow` and `Coil`. Skins: `skins/tactical_baton_{standard,rare,premium,animated}.png`, each with a glow colour in `rig.json`. Animated is a violet base colour plus `"animated": true`, as on the sheet. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,308 tris: Body 562, Shaft_Inner 582, Coil 84, Glow 80. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Rest pose is collapsed. `Shaft_Inner` has its origin at its rear end (0, 0.18, 0) and slides 0.62 studs along −Y to deploy (`rig.json` `shaft`). `Coil` has its origin at its centre (0, −0.47, 0) and rides with the shaft (`riders`); weld it to `Shaft_Inner`. Sockets: Grip (0, 0, 0); Tip (0, −0.525, 0) at rest; TipExtended (0, −1.145, 0); Back (0, 0.10, 0.06). `renders/hero.png` shows the extended pose and `renders/rigcheck_moved.png` the collapsed rest pose: the shaft slides along the handle axis and seats with only the tip cap and coil showing. An early export in the extended pose was caught by the GLB check and fixed; the exported GLB is in the rest pose. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `skin_strip.png`, `compare_hero.png`. Differences from the sheet: the sheet draws a fixed, uniformly thick baton labelled "no moving parts", while ours telescopes as the main session asked, so the extended shaft is thinner than the handle. The sheet's collars and slotted plates are more detailed, and it has no coil. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

Rig notes for the main session: on equip, tween `Shaft_Inner` (and `Coil` with it) 0.62 studs along −Y. For Kinetic
Pulse, light `Coil` during the windup and flash at `S_TipExtended`; the ring itself starts at the server's floor impact point.

Reset notes: `display_pose` in a spec renders an asset in its in-use pose while keeping the exported rest pose.
