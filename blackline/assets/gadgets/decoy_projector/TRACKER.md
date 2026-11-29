# Decoy Projector (`decoy_projector`): asset tracker

Reference: `docs/blackline/reference/decoy_projector.png` (PROJECTOR UNIT views) · Lane: gear · Budget: 3,000 tris
Generator: `blackline/blender/gear/build_gear.py --only decoy_projector [--renders]` (spec in `gear_decoy.py`, shared code in `gear_lib.py`)

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Module docstring in `gear_decoy.py`. The sheet shows a rugged belt-worn box with a chamfered section, armoured corner caps, a raised bezel around a glowing screen with a "two people" icon, an orange strip above the screen, a top rail, a side emitter block with a cyan bar, cyan bars on the sides, and a clip on the back. Palette: warm gunmetal, orange wear accents, cyan glow. The ability-icon row adds an hourglass screen for cooldown. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 0.74 wide (X, including the emitter block) × 0.37 deep (Y, including the clip) × 0.57 tall. `renders/rigcheck_hands.png` shows it clipped to a 1.6 × 1.0 × 1.4 hip/torso proxy at a believable belt-pouch size. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | In `Body`: the octagonal case, inset back plate, bezel ring and recess, four full-depth corner-cap hulls with bolts, orange accent strip, top rail, emitter block with lens housing, and belt clip (bridge, spring plate, rubber strips). Four parts: `Body`, `Screen`, `EmitterLens`, `Glow`. The sheet shows no lid or screen flap, so none is modelled. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevel (0.010) on the case, caps and frame; bolts and clip strips are left sharp. Painted grooves, emitter vent slots, orange wear marks on the caps, an orange tag on the back and a slot in the top rail. The screen icon, corner dots and hourglass are painted into the Screen texture. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Main atlas: 134 charts at 439 px/stud on 1024, no overlaps. `Screen` has its own 512 atlas: 6 charts at 765 px/stud. Glow parts are untextured. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | Three materials: `M_Decoy_Main` (base colour, packed metal/rough, normal), `M_Decoy_Screen` (emissive; the base colour drives emission) and `M_Decoy_Glow` (cyan `[53,200,255]`, shared by `Glow` and `EmitterLens`). 4 embedded images. Screen states on the Screen UVs: `textures/decoy_projector_screen.png` (two people, for ready and active) and `textures/decoy_projector_screen_cooldown.png` (hourglass), listed in `rig.json` `screenStates`. One skin (`standard`), because the sheet shows no colourways. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,404 tris: Body 1,320, Screen 28, EmitterLens 20, Glow 36. That is less than half the 3k budget. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Origin = Grip = outer face of the belt clip, the point that sits on the hip; the back faces +Y. `EmitterLens` pivots at the lens rear centre (−0.35, −0.335, 0.115) and tilts about local X to aim (`rig.json` `emitter`: −15..25°, beam −Y). Sockets: Grip (0, 0, 0); Emitter (−0.35, −0.351, 0.115), the front of the lens, where the beam starts facing −Y; ScreenIcon (0, −0.344, 0), the centre of the screen surface. `renders/rigcheck_moved.png`: the lens tilts 20° inside its housing without leaving it. `renders/rigcheck_hands.png`: as a worn item it uses a torso proxy instead of a hand; the clip sits flush on the proxy with nothing floating. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `compare_hero.png`, plus `icon.png` (256×256 orthographic front view, transparent). Differences from the sheet's unit view: the sheet's box is wider and lower, with more wear and orange scuffs, ribbed detail on the side block and a rounder icon. Our cyan reads paler under AgX; in Roblox the glow parts become Neon in `glowColor`. Layout, parts and colours match. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☑ | 2026-11-29, reported by the main session: imported to `ReplicatedStorage.BlacklineAssets.Gadgets`, RigData generated in `src/shared/Weapons/RigData`; part names and sizes match `rig.json`. |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

Rig notes for the main session: upload `textures/decoy_projector_screen_cooldown.png` as its own image and swap the
Screen MeshPart's texture during cooldown. Aim the hologram beam from `S_Emitter` along −Y (Roblox: −Z after the
(x,y,z) → (−x,z,y) conversion).

Reset notes: `build_gear.py` has `wear_proxy` (torso block instead of hands), `icon` (256 px transparent front view),
and `own_variants` (alternate textures for an own-texture part).
