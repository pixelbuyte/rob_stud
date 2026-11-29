# Ghost Module (`ghost_module`): asset tracker

Reference: `docs/blackline/reference/ghost_module.png` (MODULE 3D MODEL row, 5. FINAL (TEXTURED); VARIANTS row) · Lane: gear · Budget: 3,000 tris
Generator: `blackline/blender/gear/build_gear.py --only ghost_module [--renders]` (spec in `gear_ghost.py`, shared code in `gear_lib.py`)

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Module docstring in `gear_ghost.py`. The sheet shows a chamfered octagonal module with a raised front plate (corner bolts, winged emblem), two vertical blue light bars flanking the plate, side grips, a top handle with a blue strip, and a vent slot underneath. Variants are cosmetic: Default (blue), Crimson (red), Void (violet), Arctic (white shell, cyan). |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 0.60 wide × 0.28 deep × 0.62 tall. `renders/rigcheck_hands.png` shows it mounted on a 2 × 1 × 2 chest proxy at chest-rig scale, as on the sheet's character panels. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | In `Body`: a hull shell (an inset front octagon in front of a full back octagon, so every front edge reads as a chamfer), the raised front plate with bolts, a raised emblem (original winged crest, real geometry), side grip pods, top rail, bottom vent block and back mount plate with bolts. Four parts: `Body`, `LightBar_L` (+X, the asset's left), `LightBar_R` (−X), `Glow` (top strip). |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevel (0.010); bolts are left sharp. Painted panel lines on the plate, grooves on the side pods, vent slots underneath, and dark eye slits on the emblem. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | 104 charts at 625 px/stud on 1024, no overlaps. Glow parts are untextured. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | Two materials: `M_Ghost_Main` (base colour, packed metal/rough, normal; 3 embedded images) and `M_Ghost_Glow` (shared by both light bars and the top strip). Skins on the same UVs: `skins/ghost_module_{default,crimson,void,arctic}.png` with glow `[47,140,255]`, `[255,48,48]`, `[168,72,255]` and `[79,216,255]`. `renders/skin_strip.png` shows all four. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 892 tris: Body 856, each light bar 12, Glow 12. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Origin = Grip = centre of the back mount plate; the back faces +Y toward the body. `LightBar_L` pivots at (0.192, −0.25, 0) and `LightBar_R` at (−0.192, −0.25, 0), each at its bar's centre, so the game can pulse, scale or recolour them (`rig.json` `lightBars`). Sockets: Grip (0, 0, 0); Core (0, −0.134, 0), the module centre for the cloak VFX. `renders/rigcheck_hands.png`: a torso proxy instead of a hand, since this is a worn item; the module sits flush with nothing floating. Moved-parts check: N/A (no moving parts; the light bars only pulse). |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `skin_strip.png`, `compare_hero.png`, plus `icon.png` (256×256 orthographic front view, transparent). Differences from the sheet's FINAL (TEXTURED): the sheet's module is nearly square and slightly deeper, with the light bars set into the side chamfers, more wear and a carry slot in the top handle. Our emblem is an original crest in the same spirit, not a copy. The blue renders paler under AgX; in Roblox the bars become Neon in `glowColor`. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☑ | 2026-11-29, reported by the main session: imported to `ReplicatedStorage.BlacklineAssets.Gadgets`, RigData generated in `src/shared/Weapons/RigData`; part names and sizes match `rig.json`. |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

Rig notes for the main session: attach at `S_Grip` with +Y (Roblox +Z) toward the chest, and spawn the cloak effect at
`S_Core`. For a variant, swap the Body texture to that skin PNG and set both light bars (and `Glow`) to its `glowColor`.

Reset notes: an octagonal module like this is mostly one `hull()` call; reuse `gear_ghost.py` as a template.
