# Breaching Charge (`breach_charge`): asset tracker

Reference: `docs/blackline/reference/gadget_breaching_charge.png` · Lane: gear · Budget: 2,500 tris
Generator: `blackline/blender/gear/build_gear.py --only breach_charge [--renders]` (spec in `gear_charge.py`, shared code in `gear_lib.py`)

A fictional game prop, modelled as an exterior shell only. It has no realistic explosive parts, wiring or mechanisms.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Module docstring in `gear_charge.py`: a hard case with a chamfered octagonal outline, orange armour corner caps, a hazard-striped lower plate, a raised bezel around a glowing screen (emblem and `///`), orange side light bars, a top carry handle, and two side clamps. Palette: black/gunmetal, safety orange. Colourways: default, desert, olive, urban. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 1.40 wide (clamp to clamp) × 0.53 deep × 1.15 tall including the handle. `renders/rigcheck_hands.png` shows it hanging below a 0.9-stud proxy hand at a size that reads as a hand-carried case. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | Shell, back plate, rubber pads, bezel ring, armour corner hulls, bolts, hazard skirt, side vents and handle are separate shells in `Body`. Five parts: `Body`, `Screen`, `Clamp_L` (+X), `Clamp_R` (−X) and `Glow`. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevels on the case and armour. Bolts, vents and clamp teeth are left unbevelled to save triangles. Painted hazard stripes, panel grooves and screen scan lines feed the normal map. The emblem and `///` are on the screen texture; the light bars are geometry on `Glow`. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Main atlas: 274 charts at 245 px/stud on 1024, no overlaps. `Screen` has its own 512 atlas: 6 charts at 706 px/stud. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | `M_Charge_Main` (base colour, packed metal/rough, normal), `M_Charge_Screen` (emissive screen texture) and `M_Charge_Glow`. 4 embedded images. Skins on the same UVs: `skins/breach_charge_{default,desert,olive,urban}.png`; urban adds grey camo blotches. `renders/skin_strip.png` shows all four. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,776 tris: Body 1,360, each clamp 176, Screen 28, Glow 36. The first pass was 2,704; unbevelled small parts and 8-segment knuckles brought it under budget. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | The origin is the Grip, at the centre of the handle bar. `Clamp_L` pivots on its hinge at (0.655, 0.215, −0.66) and `Clamp_R` at (−0.655, 0.215, −0.66); both swing about local Z (`rig.json` `clamps`: L +30°, R −30° to open). Sockets: Grip (0, 0, 0); Mount (0, 0.24, −0.66), at the centre of the back face, with the back facing +Y; Back (0, 0.24, −0.46). `renders/rigcheck_moved.png`: both clamps swing out 30° about the back hinges with no gaps or intersections. `renders/rigcheck_hands.png`: the hand closes on the handle and the case hangs below it. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `skin_strip.png`, `compare_hero.png`. The first renders were framed too tight (handle cut off, hand cube covering the case). They were re-rendered with `hero_dist`, `hands_target` and `hands_dist` in the spec. Differences from the sheet: the sheet's case is wider and flatter with bolted corner caps on all eight corners and more surface wear; its screen bezel is larger. Our clamps are visible as orange side plates, which the sheet hides behind the case. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

Rig notes for the main session: to place it on a wall, align `S_Mount` to the surface with its +Y (Roblox +Z) facing out
of the wall, then open the clamps. `Screen` is a separate part so its texture can be swapped or animated (countdown) in
Roblox.

Reset notes: build_gear.py now takes `hero_dist`, `hands_target` and `hands_dist` per spec, for items held from above.
