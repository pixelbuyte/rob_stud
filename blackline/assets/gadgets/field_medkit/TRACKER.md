# Field Medkit (`field_medkit`): asset tracker

Reference: `docs/blackline/HEALTH_PROGRESSION_SPEC.md`; idea only (not copied) from `docs/blackline/reference/ui_recover_medkit_results.png`, panels 01–02 · Lane: gear · Budget: 1,200 tris (main session's limit)
Generator: `blackline/blender/gear/build_gear.py --only field_medkit [--renders]` (spec in `gear_medkit.py`, shared code in `gear_lib.py`)

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Module docstring in `gear_medkit.py`. Brief: an olive-drab soft pouch with a green cross, buckle straps and a belt clip, held at chest height or opened; about 0.9 × 0.4 × 0.7. The health spec sets the use (restore up to 25 HP over 2 s, one charge per life) and the Level 5 "Field Medic pouch skin". |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 0.87 × 0.44 × 0.69 studs (X × Y × Z, including the belt clip on the back). The first pass was 0.61 tall and was raised to match the brief. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | The pouch is a soft hull: chamfered-corner sections that bulge 0.014 at mid-height front and back, so it reads as padded fabric rather than a box (the first preview looked like a rigid box). It has side compression straps, two rows of front webbing, a two-part buckle and a belt clip. The flap is a top panel and a front drop that overhang the pouch, plus the tab strap and upper buckle. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevels: 0.035 / 3 segments on the pouch and 0.02 / 2 on the flap. Painted stitched seams, bar tacks on the webbing, a darker patch behind the cross and two drain grommets underneath feed the normal map (strength 4). The cross is geometry on `Glow`. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | 78 charts at 405 px/stud on 1024, no overlaps. `Glow` is untextured. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | `M_Medkit_Main` (base colour, packed metal/rough, normal; 3 embedded images; fabric roughness 0.92) and `M_Medkit_Glow`. Skins: `skins/field_medkit_standard.png` (olive drab, glow `[80,230,150]`) and `skins/field_medkit_field_medic.png` (tan, white cross glow `[240,244,240]`; the Level 5 pouch skin). `renders/skin_strip.png` shows both. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,172 tris: Body 908, Flap 240, Glow 24. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | `Flap` pivots on the hinge along the top back edge (0, 0.165, 0.66) and opens about local X: `rig.json` `flap.openAngle` is −110, negative so the front lifts up and back. `Glow` (the cross on the flap) has the same pivot and is listed in `flap.riders`, so rotate or weld it with the Flap. Sockets: Grip (0, 0, 0), the middle of the underside, so a palm under the pouch holds it at chest height; Core (0, 0, 0.34), the pouch centre for the heal effect (`rig.json` `heal`); Back (0, 0.23, 0.27), the belt clip's outer face for the hip. `renders/rigcheck_moved.png`: the flap swings 110° up and back about its hinge, carrying the tab strap and upper buckle, with no gap or clipping. `renders/rigcheck_hands.png`: the 0.9-stud proxy fist under the pouch covers its lower half (drawn at 35% opacity). |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `skin_strip.png`, `icon.png` (256 px three-quarter view, transparent). `compare_hero.png` sets it beside panel 02. The idea matches (olive pouch, front cross on the flap, strap and buckle) without copying the drawing. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

Rig notes for the main session: open the pouch by tweening `Flap` and `Glow` together about their shared hinge pivot.
In Blender axes that is −110° about +X. After the (x,y,z) → (−x,z,y) conversion, Blender +X is Roblox −X, so it is
+110° about Roblox +X. Spawn the heal effect at `S_Core`.
