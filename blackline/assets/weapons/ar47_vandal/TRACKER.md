# AR-47 Vandal (`ar47_vandal`): asset tracker☑2026-11-28: imported with the Studio 3D importer (GemMap preset) to `ReplicatedStorage.BlacklineAssets.Weapons.ar47_vandal`. 5 MeshParts with SurfaceAppearance, 1:1 studs, raw axes (-x, z, y) as the contract says. Built by `RigBuilder` from `RigData/ar47_vandal.luau` in both the viewmodel and the third-person world model. |

Reference: `docs/blackline/reference/weapon_ar47_vandal.png` · Lane: weapons · Budget: 4,000 tris

Built by `blackline/blender/weapons/build_weapons.py --only ar47_vandal` from `gun_ar47_vandal.py`.
Last full build 2026-11-28: 2,392 tris, length 3.30 studs, all contract checks (including the sight-line check added that day) and the GLB re-import check passed.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Measured off the sheet's side view at 332 px per stud; numbers are in the docstring of `gun_ar47_vandal.py`. The sheet's side view is the gun's left side. Palette: graphite frame and panels, brick-red stepped top cover, bone marking plate, orange glow. Markings: `/// AR-47` plate, charm with an X. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 3.30 studs long (range 3.0–3.4), 0.51 wide, 1.35 tall. Checked against 0.9-stud proxy hands in `renders/ar47_vandal_rig_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | 34 source pieces (core, handguard shell and rail, hex block, receiver shell, stepped cover, plates, stock, cheek riser, grip, guard, collar, barrel, sights, charm), kept in the `.blend` under `SRC_ar47_vandal`. Per part they are boolean-unioned, so there are no interior faces; the build fails on any open edge or zero-area face. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Bevel modifier on every piece (0.008–0.03), applied before the union. Painted: panel grooves at every piece boundary, edge highlights, cavity shading, cooling slots, grip grooves, screws, serial, `BLACKLINE` on the stock, `///` on the hump. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Six orthographic charts per part in one 1024 atlas at 227 px per stud for every part. Nothing is mirrored, so text reads correctly on both sides. **Exception:** 77 faces that are hidden behind other faces along their chart axis (inside the mag well, port and trigger guard) are mapped to flat colour swatches and overlap each other there. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | One material `M_AR47_Body` (base colour, normal, ORM) shared by Body, Mag, Bolt and Trigger; `Glow` is untextured. Skins: `skins/ar47_vandal_standard.png` and `skins/ar47_vandal_rare.png` (teal cover, cyan glow). Normal and ORM maps are in `textures/` (git-ignored, rebuilt by the script) and embedded in the GLB. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 2,392 of 4,000 tris: Body 2,144, Mag 100, Bolt 44, Trigger 44, Glow 60. Five parts, two materials. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Pivots: Mag at its top centre in the well, Bolt at its rest position in the port, Trigger at its pin. Sockets are in `ar47_vandal.rig.json` and shown in `renders/ar47_vandal_sockets.png`. `rig_hands.png`: both hands touch the Body, neither clips the Mag, Bolt or charm, and the forearm proxies clear the gun. `rig_moved.png`: the Mag dropped 0.6 and rotated 25° clears the Body; the Bolt stays inside its port over the full 0.25 travel. The script checks all of this with mesh overlap tests and fails the build otherwise. `Sight` follows the ADS rule; see "Sight" below. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | `renders/ar47_vandal_{hero,side,top}.png`, Cycles CPU, 1280 × 720, 48 samples, denoised. Differences from the sheet are listed below. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

## Sight (ADS rule added 2026-11-28)

The rule from the main session: in aim-down-sights the camera sits on the line through `Sight` along the gun's
forward axis, about 0.55 studs behind the socket, and nothing may cross that line.

- **Iron sights only.** This gun has no reflex or holo optic (the sheet shows none), so the iron-sight clause applies.
  `Sight` is now `[0, -0.36, 0.895]`: on the bore line, at the rear sight, 0.05 above its top edge (measured top
  0.845). It was at z 0.845, which put the camera line along the top face of the front post.
- From 0.70 behind the socket to past the muzzle nothing crosses the line, `Glow` included. The closest surface is the
  front post's top, 0.05 under it. The build measures this on the final meshes and fails otherwise (`check_sight` in
  `wpn_lib.py`); the numbers are in the `sight` block of `ar47_vandal.rig.json`.
- `renders/ar47_vandal_ads.png` is the view from the eye, 0.55 behind the socket, at a 60° vertical field of view.
  The magenta dot is 40 studs down the line, so it marks the exact centre and is only visible if the line is clear.
- Only the socket moved. The GLB is byte-identical to the one already imported, so nothing needs re-importing;
  `rig.json` is the only file that changed.

## Differences from the sheet

- Iron sights (a rear notch and a front post) were added on the hump so ADS has a real sight line. The sheet has none.
- The bolt handle and ejection port are on the right side, which the sheet never shows.
- The mag's orange stripe is painted, not glowing, because `Glow` is one static mesh and the mag moves.
- The sheet's glow strips have angled ends; these are plain rectangles.
- The stock is a solid wedge with a painted orange line. The sheet hints at a separate lower strut.
- The gun is 15% wider than a straight read of the sheet's front view, to match the in-game panel against R15 hands.

## Not verified here

- Nothing has been imported into Roblox Studio (steps 10–12 belong to the main session).
- The proxy forearms need steep angles to clear the gun (right 75° down, left 75° out). They are 1 × 1 blocks, so
  this says the stock and mag sit close to where blocky forearms want to be, not that the hold is wrong.

Reset for the next asset: when all 12 are ticked, note the time spent and anything worth reusing, then start the next
tracker.
