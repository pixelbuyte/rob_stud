# Desert Compass (`charm_desert_compass`): asset tracker

Reference: the main session's brief (weapon-mastery charm, under 600 tris, BLACKLINE palette plus the collection accent; attach like `charm_signal_tag`). No sheet. · Lane: gear · Budget: 600 tris
Generator: `blackline/blender/gear/build_gear.py --only charm_desert_compass [--renders]` (spec `DESERT` in `gear_charms.py`). QA summary: `report.json`.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Module docstring in `gear_charms.py`. The attach layout copies the parts-built `charm_signal_tag` in `src/client/Screens/Armory/Preview.luau`: a metal ring at the top and the tag hanging below. This charm is a graphite compass case with a desert-tan bezel, tan ticks, an orange north marker and a glowing needle, the Desert collection; accent desert tan `#C8A97A`, needle orange `[255,122,26]`. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 0.060 × 0.206 × 0.311 studs (X × Y × Z), a charm-sized pendant that hangs ~0.3 below the weapon's Charm socket. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | An attach ring (hole along Y) links to a bail ring (hole along X) on a metal cap, and the pendant lies in the YZ plane, so its faces point ±X and the emblem shows from both sides of the gun. Note: the bezel ring is unbevelled to stay in budget (the first pass was 668 tris). |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevels where the budget allows. Painted details feed the normal map. The accent is geometry on `Glow`, proud of both faces. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Auto atlas on 512 px (a charm is tiny), no overlaps. `Glow` is untextured. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | Materials: `M_Charm_Glow`, `M_Charm_Main` (base colour, packed metal/rough, normal, embedded). One `standard` skin. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 540 tris (Body 516, Glow 24), within 600 (`report.json` `within_budget`). |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Origin = Grip = Charm (0, 0, 0), the centre of the top attach ring: put it on the weapon's `Charm` socket and let the whole charm swing about it (`rig.json` `charm`). Tip (0, 0, -0.283), the lowest point. No moving parts, so no moved-parts render. No hands render either (`skip_hands`): a charm hangs on a gun and no hand holds it. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, plus `icon.png` (**512 × 512**, transparent, side view of the emblem face). There is no sheet, so there is no compare image; checked by eye for silhouette and readability at icon size. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

QA verdict (qa-review): **SHIP**. It is within budget, the origin is on the attach point, the GLB re-imports exactly, and
the icon reads at small size.
