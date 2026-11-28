# Recon Drone (`recon_drone`): asset tracker

Reference: `docs/blackline/reference/gadget_recon_drone.png` · Lane: gear · Budget: 5,000 tris
Generator: `blackline/blender/gear/build_gear.py --only recon_drone [--renders]` (spec in `gear_drone.py`, shared code in `gear_lib.py`)

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Parts and layout are in the `gear_drone.py` docstring; palette and markings are in its spec and decals. The sheet shows an armoured hex chassis with a winged emblem and a top vent, olive side plates, four ducted rotors on short arms, orange light bars on the guards and chassis, twin antennas, a ball gimbal camera under the nose with a blue iris, and landing skids. Palette: gunmetal, olive, orange glow, blue accents. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | Rotor span 2.722 studs across X (contract 2.4–2.8), 2.362 along Y, 0.968 tall. A proportion pass scaled the chassis by 1.22 and enlarged the gimbal (r 0.165) and lens (r 0.105) to match the sheet. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | Chassis from faceted convex hulls, plus a separate battery pack, vent block, side plates, motor pods, guards, struts, skids and antennas. Eight parts: `Body`, `Rotor_FL/FR/BL/BR`, `Gimbal`, `Lens`, `Glow`. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevel modifier on hard-surface edges only; guards, struts, skids and rotor blades are left sharp to save triangles. Painted grooves, vent slots, the winged emblem, orange accents and the blue iris feed the textures and normal map. The light bars are geometry on `Glow`. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Auto atlas: 450 charts box-projected per region and side, shelf-packed at one density with no overlaps. On a 1024 atlas that is 168 px per stud, a low density but enough for a gadget the size of a drone. `Glow` has no texture. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | `M_Drone_Main`: base colour, packed metal/rough (G = roughness, B = metallic) and normal, 1024 px, embedded in the GLB. One skin, `skins/recon_drone_standard.png`, with glow `[255,122,26]`. Deviation: there is only a Standard tier, because the sheet shows no colourways. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 3,864 tris: Body 2,444, each rotor 142, Gimbal 368, Lens 180, Glow 304. The first pass was 7,776 tris; lower segment counts and weighted bevels brought it under budget. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Each rotor's origin is on its hub at (±0.9, −1.72 or −0.28, 0.075) and it spins about local Z. Spin direction is in `rig.json` `rotorSpin` (FL/BR +1, FR/BL −1). `Gimbal` and `Lens` share a pivot on the pitch axle at (0, −1.58, −0.275), axis X, range −60..20°, with `Lens` listed as a rider. Sockets: Grip (0, 0, 0) at the rear edge; CameraEye (0, −1.792, −0.275) in front of the glass. `renders/rigcheck_moved.png`: all four rotors turned 45° in place about their hubs, the gimbal pitched 30° about the axle, and the lens followed it. `renders/rigcheck_hands.png`: the proxy hand holds the rear edge and nothing floats. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `compare_hero.png`. Differences from the sheet's Stage 7 panel: our chassis is boxier and less tapered at the nose; the sheet's guards are thicker with orange rims; and its gimbal lens faces the camera with a large blue iris, while our hero view shows the barrel side. The overall layout, colours and light-bar placement match. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

Rig notes for the main session: drive the rotors by rotating each `Rotor_*` about its own Z (Roblox: its local Y after the
(x,y,z) → (−x,z,y) conversion). Pitch `Gimbal` and `Lens` together about X. Mount the spectator camera on `S_CameraEye`.

Reset notes: shared library `gear_lib.py`. `Part.bevel_on = False` and lower `segs` are the main levers for a part that runs over budget.
