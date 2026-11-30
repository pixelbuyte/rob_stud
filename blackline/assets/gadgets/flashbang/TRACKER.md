# Flashbang (`flashbang`): asset tracker

Reference: none (the brief lists "Flash Pulse"; designed from the main session's description, in the breach_charge /
decoy_projector style) · Lane: gear · Budget: 1,500 tris (main session's limit)
Generator: `blackline/blender/gear/build_gear.py --only flashbang [--renders]` (spec `FLASH` in `gear_throwables.py`,
shared code in `gear_lib.py`)

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Brief from the main session: a stubby cylinder with vent holes, a pin and spoon, black with a white band and a "FLASH" stencil, about 0.35 × 0.35 × 0.6. Written up in the `gear_throwables.py` docstring. There is no sheet, so the hero shot is compared with the house gadget style instead. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 0.35 × 0.37 × 0.46 studs, stubbier than the smoke grenade as asked. `renders/rigcheck_hands.png` shows it inside the 0.9-stud proxy fist. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | Body: a 14-sided canister, base ring and chamfer, white band, two raised vent rings, shoulder, fuze head, pin housing and spoon hinge lug. Parts: `Body`, `Pin` (ring and rod), `Spoon` (a three-segment strap over the fuze and down the back), `Glow` (an indicator on the fuze). |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevel (0.008). The vent holes are painted with a normal-map depth: 12 on the upper ring and 10 on the lower. The "FLASH" stencil is white on black, in a blocky stencil font built in code. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | 92 charts at 594 px/stud on 1024, no overlaps. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | Two materials: `M_Flash_Main` (base colour, packed metal/rough, normal; 3 embedded images) and `M_Flash_Glow` (`[230,240,255]`). One `standard` skin, since none was requested. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 996 tris: Body 832, Pin 116, Spoon 36, Glow 12. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | The origin is the Grip, at the centre of the canister. `Pin` pivots at its hole (0.092, 0, 0.215) and pulls out along +X; `Spoon` pivots on its hinge (0, 0.072, 0.252) and flips about local X, positive away from the body. Both are listed in `rig.json` (`pin`, `spoon`). Sockets: Grip (0, 0, 0); Pin (0.092, 0, 0.215); Core (0, 0, −0.01), the canister centre for the flash effect. `renders/rigcheck_moved.png`: the pin is pulled 0.12 out and rotated 25°, and the spoon is flipped 50° about its hinge with no gap at the hinge. `renders/rigcheck_hands.png`: the proxy fist is drawn at 35% opacity because the whole grenade fits inside the 0.9-stud cube. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, plus `icon.png` (256 px transparent front view; "FLASH" reads). `compare_hero.png` sets it beside the breaching-charge sheet only as a style check, since there is no flashbang sheet. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

Rig notes for the main session: pull the pin along +X (Roblox −X after the (x,y,z) → (−x,z,y) conversion), then flip the
spoon about its hinge before the throw. The whole grenade fits inside the contract's proxy fist; on a real R15 hand it
should read as palm-sized.
