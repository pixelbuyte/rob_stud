# Smoke Grenade (`smoke_grenade`): asset tracker

Reference: none (the brief lists "Smoke Canister"; designed from the main session's description, in the
breach_charge / decoy_projector style) · Lane: gear · Budget: 1,500 tris (main session's limit)
Generator: `blackline/blender/gear/build_gear.py --only smoke_grenade [--renders]` (spec `SMOKE` in
`gear_throwables.py`, shared code in `gear_lib.py`)

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Brief from the main session: a canister grenade with a pull ring and spoon, cool grey with an orange band and a "SMK" stencil, about 0.35 × 0.35 × 0.6. Written up in the `gear_throwables.py` docstring. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 0.33 × 0.31 × 0.55 studs. `renders/rigcheck_hands.png` shows it inside the 0.9-stud proxy fist. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | Body: a 14-sided canister, base cap and chamfer, orange band, four armour ribs at ±30° off the X axis (the front stays clear for the stencil, the back for the spoon), shoulder, fuze head, pin housing and spoon lug. Parts: `Body`, `Pin`, `Spoon`, `Glow` (an orange indicator on the fuze). |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevel (0.008). The "SMK" stencil is dark on grey. Six vent holes in the base are painted with normal depth, plus orange tick marks around the base cap. The first render clipped the stencil (a 12-sided canister keeps only ±0.07 studs on its front face); fixed with 14 sides and a 0.056-tall stencil. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | 104 charts at 705 px/stud on 1024, no overlaps. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | Two materials: `M_Smoke_Main` (base colour, packed metal/rough, normal; 3 embedded images) and `M_Smoke_Glow` (`[255,122,26]`). One `standard` skin, since none was requested. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 956 tris: Body 792, Pin 116, Spoon 36, Glow 12. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | The origin is the Grip, at the canister centre. `Pin` pivots at its hole (0.092, 0, 0.255) and pulls out along +X; `Spoon` pivots on its hinge (0, 0.072, 0.292) and flips about local X, positive away from the body. Sockets: Grip (0, 0, 0); Pin (0.092, 0, 0.255); Vent (0, 0, −0.24), the base centre, where smoke leaves along −Z. `renders/rigcheck_moved.png`: the pin is pulled 0.12 out and rotated 25°, and the spoon is flipped 50° about its hinge. `renders/rigcheck_hands.png`: the fist is drawn at 35% opacity because the whole grenade fits inside it. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `icon.png`. `compare_hero.png` is only a style check against the breaching-charge sheet, since there is no smoke-grenade sheet. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |
