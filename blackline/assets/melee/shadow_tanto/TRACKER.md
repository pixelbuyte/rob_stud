# Shadow Tanto (`shadow_tanto`): asset tracker☑2026-11-28: imported to `ReplicatedStorage.BlacklineAssets.Melee.shadow_tanto` (Body textured, Glow neon). Held in first person and swung in a solo play test. |

Reference: `docs/blackline/reference/melee_shadow_tanto.png` · Lane: gear · Budget: 2,000 tris
Generator: `blackline/blender/gear/build_gear.py --only shadow_tanto [--renders]` (spec in `gear_tanto.py`, shared code in `gear_lib.py`)

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Module docstring in `gear_tanto.py`: blade ~55% of length, tanto chisel tip with a clipped spine, angled guard, rubber handle with a raised `///` panel, hex pommel loop. Marks: `///` and an outlined `▽` on both blade faces, `///` on the grip panel, an accent line along the grind. Tiers per the sheet: Standard (white marks), Rare (blue), Premium (gold/orange), Animated (violet). |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | Length 1.198 studs along Y (contract 0.9–1.2), height 0.202, thickness 0.124. Checked against the 0.9-stud proxy hand in `renders/rigcheck_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | Built from profile sheets solidified with per-vertex thickness: the blade flat is 0.048 thick and the grind facets taper to a 0.009 edge, including the clip facet at the tip. The guard, rubber core, raised grip panel, spine cap and pommel ring are separate shells joined into `Body`. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevel modifier, 0.006 wide, 2 segments, on edges sharper than 40°, applied on export. Painted grooves (handle wrap, panel border, spine seam) feed the normal map. Guard rivets. Markings are real geometry on the `Glow` part. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Auto atlas: 44 charts box-projected per region and side, shelf-packed at one density (805 px/stud on a 1024 atlas), with no overlaps. `Glow` has no texture: it becomes Neon in Roblox. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | `M_Tanto_Main`: base colour (sRGB), packed metal/rough (G = roughness, B = metallic) and a normal map, all 1024 px and embedded. Skins: `skins/shadow_tanto_{standard,rare,premium,animated}.png` on the same UVs, each with a glow colour in `rig.json`. Deviation: Animated is a violet base colour (as drawn on the sheet, and as the main session asked) plus `"animated": true`, not the Standard texture. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,336 tris (Body 1,120, Glow 216). 2 parts. Closed shells only, no interior faces. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Sockets: Grip (0, 0, 0) = handle centre; Tip (0, −0.822, −0.072); Back (0, 0.06, 0.07) on the spine cap; TrailTop (0, −0.5135, 0.0535) on the spine and TrailBottom (0, −0.5135, −0.0828) on the edge at mid-blade, for the Shadow Dash trail (about 0.14 studs wide; added 2026-11-29, `rig.json` `shadowDash`). `renders/rigcheck_hands.png`: the hand closes on the handle and nothing floats. Moved-parts check: N/A (melee has no moving parts). See the proportion note below. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `skin_strip.png`, `compare_hero.png`. Differences from the sheet's Final panel: the sheet's blade is slightly taller at the guard and its guard wraps further over the spine, our grind band is a little wider, and the sheet adds a faint lighter bevel strip under the spine. All minor. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

**Proportion note for the main session.** With the contract's 0.9-stud proxy fist centred on the Grip, a 1.2-stud knife
shows only about 0.4 studs of blade (see `rigcheck_hands.png`). The sheet's in-game panel draws the knife at roughly
1.5 hand-widths. If real R15 hands read as about 1 stud in game, consider scaling melee meshes by 1.3–1.5 on import (or
raising the contract's knife length to 1.5–1.8). The rig itself is fine: the scale is uniform, so all `rig.json`
coordinates scale with it.

Reset notes: the gear library (`gear_lib.py`) is shared by all four gear assets. Reuse it for any new melee item.
