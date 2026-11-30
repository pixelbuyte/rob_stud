# VX-9 Specter (`vx9_specter`): asset tracker

Reference: none (no production sheet; brief `docs/blackline/BRIEF.md`, look matched to the R-90 and Titan-12) ·
Lane: weapons · Budget: 4,000 tris (SMG is not in the contract yet; the rifle budget was used)

Built by `blackline/blender/weapons/build_weapons.py --only vx9_specter` from `gun_vx9_specter.py`.
Last full build 2026-11-29: 1,296 tris, length 2.61 studs, all contract checks (sight line, Support, hands, moved
parts) and the GLB re-import check passed.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | No sheet exists. Brief from the main session: a compact, fast-firing SMG, shorter than the R-90, with a vertical foregrip that carries Support. Proportions, palette and markings are written in the docstring of `gun_vx9_specter.py`: black receiver and handguard, white side panels, orange tapered muzzle shroud, orange foregrip cap and trigger, glowing `///`, compact open-frame optic, `BLACKLINE` stencil, `VX-9`, B charm. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 2.61 studs long (R-90: 3.03; lane range for SMGs 2.3–2.9), 0.45 wide (0.51 with the bolt handle), 1.54 tall including the optic and mag. Checked against 0.9-stud proxy hands in `renders/vx9_specter_rig_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | 25 source pieces (4 of them cutters) under `SRC_vx9_specter` in the `.blend`; the shroud is a tapered frustum and the optic is a short four-wall frame. Parts are boolean-unioned per part, so there are no interior faces; the build fails on any open edge or zero-area face. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Bevel modifier on every additive piece (0.006–0.03), applied before the union. Painted: panel grooves, edge highlights, cavity shading, handguard vent slots and accent line, shroud seam, grooves on both grips, mag ribs, the stock's orange line, `///` on the top rail, all text. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Six orthographic charts per part in one 1024 atlas at 233 px per stud. Nothing is mirrored. **Exception:** 57 faces hidden along their chart axis (inside the bore, optic frame, mag well, port and trigger guard) sit on flat colour swatches and overlap each other there. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | One material `M_VX9_Body` shared by Body, Mag, Bolt and Trigger (base colour, normal, ORM); `Glow` is untextured. Two materials in all. Skins: `skins/vx9_specter_standard.png` and `skins/vx9_specter_rare.png` (violet shroud, cap and trigger, violet glow). |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,296 of 4,000 tris: Body 998, Mag 100, Bolt 44, Trigger 44, Glow 110. Five parts, two materials. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Pivots: Mag at its top centre in the well, Bolt at its rest position in the port, Trigger at its pin. Sockets are in `vx9_specter.rig.json` and shown in `renders/vx9_specter_sockets.png`. `rig_hands.png`: the right hand is on the pistol grip, the left hand closes around the foregrip; neither clips the Mag, Bolt or charm, and both sleeves clear the gun. `rig_moved.png`: the Mag dropped 0.6 and rotated 25° clears the Body; the Bolt stays inside its port over 0.26 of travel. The script enforces this with mesh overlap tests. `Sight` and `Support` are below. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | `renders/vx9_specter_{hero,side,top}.png`, Cycles CPU, 1280 × 720, 48 samples, denoised. There is no sheet to compare with; compared with the R-90 renders for the house look instead. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

## Sight (ADS rule of 2026-11-28)

- **Open-frame optic**, the same pattern as the R-90's: a rectangular frame with no glass face, lens plane or panel,
  all four walls from its front face to its back face (y −0.08 to 0.24). `Sight` is `[0, 0.08, 0.865]`: the centre of
  the opening (0.109 from each side wall, 0.08 from roof and floor) and mid-way along the frame.
- Nothing, `Glow` included, crosses the line from a stud behind the butt to a stud past the muzzle, at rest or in the
  moved pose; the closest surface is the frame itself, 0.08 away. Seen end-on the socket sits at the centre of an
  enclosed see-through hole 0.218 × 0.16 that is fully open. The build measures this on the final meshes
  (`check_sight`); the numbers are in the `sight` block of `vx9_specter.rig.json`.
- Nothing glows inside the window. The optic's lights are a three-sided rim on the frame's front face and a bar on
  each outer side; from the aiming eye only a thin sliver of each bar's rear edge shows beside the frame.
- `renders/vx9_specter_ads.png` uses the R-90's ADS values (1.3 behind the socket, 58°), because `Registry.luau` has
  no VX-9 entry yet.

## Support (main session, 2026-11-29)

- `Support` is **inside the vertical foregrip**, on the centre line, a third of the way down: `[0, -1.45, 0.02]`.
  This is the same convention as `Grip` (the centre of the pistol grip): the game centres the hand block on the
  socket, so the left hand closes around the foregrip.
- The build fails unless `Support` is on the centre line with the foregrip's walls on all four sides of it within
  0.2, and 0.5 to 2.2 ahead of the Grip (`check_support`, new `SUPPORT_FACE = "inside"` mode).

## Lane decisions that are not in the contract

- **Kind `smg`.** `ASSET_CONTRACT.md` has no SMG row. The lane used a length range of 2.3–2.9 studs (shorter than
  the rifles' 3.0–3.4) and the rifle's 4,000-triangle budget. Main should confirm or change these.

## Not verified here

- Nothing has been imported into Roblox Studio (steps 10–12 belong to the main session).
- The proxy forearms clear the gun at steep angles (right 60° out, left 70° out).
- ADS values are borrowed from the R-90 until main adds a registry entry.
- The charm hangs under the stub stock, behind the right hand. Whether an R15 forearm brushes it needs a Studio check.

Reset for the next asset: when all 12 are ticked, note the time spent and anything worth reusing, then start the next
tracker.
