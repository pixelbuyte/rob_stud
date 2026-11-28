# R-90 Striker (`r90_striker`): asset tracker

Reference: `docs/blackline/reference/weapon_r90_striker.png` · Lane: weapons · Budget: 4,000 tris

Built by `blackline/blender/weapons/build_weapons.py --only r90_striker` from `gun_r90_striker.py`.
Last full build 2026-11-28: 1,840 tris, length 3.03 studs, all contract checks (including the sight-line check added that day) and the GLB re-import check passed.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Measured off the sheet's 3/4 final view at about 400 px per stud; numbers are in the docstring of `gun_r90_striker.py`. Bullpup layout: orange wedge shroud, off-white upper shell, black body, boxed optic on a rail, thumbhole grip, mag behind the grip. Markings: `BLACKLINE`, `B`, `R-90 ///`, charm with a `B`. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 3.03 studs long (range 3.0–3.4), 0.52 wide, 1.71 tall including the optic. Checked against 0.9-stud proxy hands in `renders/r90_striker_rig_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | 32 source pieces under `SRC_r90_striker` in the `.blend`; the shroud is a tapered frustum. Parts are boolean-unioned per part, so there are no interior faces; the build fails on any open edge or zero-area face. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Bevel modifier on every piece (0.006–0.055), applied before the union. Painted: panel grooves, edge highlights, cavity shading, shroud seam and screws, grip grooves, mag ribs, orange accent lines, all text. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Six orthographic charts per part in one 1024 atlas at 209 px per stud. Nothing is mirrored. **Exception:** 51 faces hidden along their chart axis (inside the optic hood, mag well, port and thumbhole) sit on flat colour swatches and overlap each other there. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | One material `M_R90_Body` shared by Body, Mag, Bolt and Trigger; `Glow` is untextured. Skins: `skins/r90_striker_standard.png` and `skins/r90_striker_rare.png` (violet shroud, violet glow). |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,840 of 4,000 tris: Body 1,562, Mag 100, Bolt 44, Trigger 44, Glow 90. Five parts, two materials. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Pivots: Mag at its top centre in the well under the rear block, Bolt at its rest position in the port, Trigger at its pin. Sockets are in `r90_striker.rig.json` and shown in `renders/r90_striker_sockets.png`. `rig_hands.png`: both hands touch the Body and clip nothing else. `rig_moved.png`: the Mag dropped 0.6 and rotated 25° clears the Body; the Bolt stays inside its port. The script enforces all of this with mesh overlap tests. `Sight` follows the ADS rule; see "Sight" below. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | `renders/r90_striker_{hero,side,top}.png`, Cycles CPU, 1280 × 720, 48 samples, denoised. Differences from the sheet are listed below. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

## Sight (ADS rule added 2026-11-28)

The rule from the main session: in aim-down-sights the camera sits on the line through `Sight` along the gun's
forward axis, about 0.55 studs behind the socket, and nothing may cross that line.

- **Open-frame optic.** The hood is a rectangular frame with no glass face, lens plane or panel. `Sight` stays at
  `[0, 0.075, 1.02]`, the centre of the opening: 0.115 from each side wall and 0.065 from roof and floor. All four
  walls run from y −0.10 to 0.31; ahead of that the roof slopes away and the frame is open on top.
- From 0.70 behind the socket to past the muzzle nothing crosses the line, `Glow` included. The closest surface is the
  glow strip on the hood floor, 0.053 under the line. The build measures this on the final meshes and fails otherwise
  (`check_sight` in `wpn_lib.py`); the numbers are in the `sight` block of `r90_striker.rig.json`.
- `renders/r90_striker_ads.png` is the view from the eye, 0.55 behind the socket, at a 60° vertical field of view.
  The magenta dot is 40 studs down the line, so it marks the exact centre and is only visible if the line is clear.
- Nothing had to move for this gun. The GLB did not change by a byte; `rig.json` gained the `sight` block and a
  reworded note.

## Differences from the sheet

- The optic is an open hood lit from a glow strip on its floor, so the ADS camera can look through it. The sheet draws
  a glowing orange lens.
- The `B` is the built-in font's italic B, not the sheet's custom logo shape.
- The bolt handle and ejection port are on the right side of the rear block, which the sheet never shows.
- The shroud is a four-sided taper with chamfered edges; the sheet's has more facets.
- The fore-end under the body is shorter and the trigger guard simpler than on the sheet.

## Not verified here

- Nothing has been imported into Roblox Studio (steps 10–12 belong to the main session).
- The gun is compact, so the two hand proxies sit 0.03 apart, and the forearm proxies only clear the gun at odd
  angles (right 75° out, left 70° down). Whether the real two-handed IK pose looks natural needs a Studio check.

Reset for the next asset: when all 12 are ticked, note the time spent and anything worth reusing, then start the next
tracker.
