# DMR-14 Hunter (`dmr14_hunter`): asset tracker

Reference: `docs/blackline/reference/weapon_dmr14_hunter.png` · Lane: weapons · Budget: 4,500 tris

Built by `blackline/blender/weapons/build_weapons.py --only dmr14_hunter` from `gun_dmr14_hunter.py`.
Last full build 2026-11-28: 1,454 tris, length 3.80 studs, all contract checks (including the sight-line check added that day) and the GLB re-import check passed.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Measured off the sheet's blockout and detail panels at about 102 px per stud; numbers are in the docstring of `gun_dmr14_hunter.py`. Long olive arch with a black spine, black receiver, boxed scope, angular stock. Markings: `BLACKLINE`, `DMR-14`, `///`, a triangle emblem, charm with a triangle. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 3.80 studs long (range 3.6–4.0), 0.54 wide including the bolt handle, 1.59 tall. Checked against 0.9-stud proxy hands in `renders/dmr14_hunter_rig_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | 25 source pieces (cutters included) under `SRC_dmr14_hunter` in the `.blend`; the arch is one 15-point profile extruded across the width. Parts are boolean-unioned per part, so there are no interior faces; the build fails on any open edge or zero-area face. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Bevel modifier on every piece, applied before the union. Painted: panel grooves, edge highlights, cavity shading, the orange line along the arch, scope vent marks, grip grooves, stock accents, all text and the triangle emblem. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Six orthographic charts per part in one 1024 atlas at 210 px per stud. Nothing is mirrored. **Exception:** 51 faces hidden along their chart axis (inside the bore, scope tube, port and trigger guard) sit on flat colour swatches and overlap each other there. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | One material `M_DMR14_Body` shared by Body, Mag, Bolt and Trigger (base colour, normal, ORM); `Glow` is untextured. Skins: `skins/dmr14_hunter_standard.png` and `skins/dmr14_hunter_rare.png` (desert-tan arch, amber glow). |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,454 of 4,500 tris: Body 1,160, Mag 116, Bolt 44, Trigger 44, Glow 90. Five parts, two materials. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Pivots: Mag at the top centre where it seats, Bolt at its rest position, Trigger at its pin. Sockets are in `dmr14_hunter.rig.json` and shown in `renders/dmr14_hunter_sockets.png`. `rig_hands.png`: the right hand is on the grip, the left hand under the arch, neither clips anything else. `rig_moved.png`: the Mag dropped 0.6 and rotated 25° clears the Body; the Bolt slides 0.25 back inside its port without touching the Body. The script enforces this with mesh overlap tests. `Sight` follows the ADS rule; see "Sight" below. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | `renders/dmr14_hunter_{hero,side,top}.png`, Cycles CPU, 1280 × 720, 48 samples, denoised. Differences from the sheet are listed below. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

## Sight (ADS rule added 2026-11-28)

The rule from the main session: in aim-down-sights the camera sits on the line through `Sight` along the gun's
forward axis, about 0.55 studs behind the socket, and nothing may cross that line. For this gun the game shows a
full-screen scope overlay at full ADS and hides the model, so the tube was allowed to stay closed.

- **Scope.** `Sight` stays at `[0, 0.30, 1.02]`: on the tube's centre line, inside the eyepiece, 0.1035 from each
  side wall and 0.08 from top and bottom.
- The tube is open end to end anyway (y −0.76 to 0.36), so from 0.70 behind the socket to past the muzzle nothing
  crosses the line, `Glow` included. The closest surface is the glow strip on the tube floor, 0.068 under the line.
  The build measures this on the final meshes (`check_sight` in `wpn_lib.py`); the numbers are in the `sight` block
  of `dmr14_hunter.rig.json`. For a scope the build reports a crossing but does not fail on it.
- `renders/dmr14_hunter_ads.png` is the view from the eye, 0.55 behind the socket, at a 60° vertical field of view,
  without the game's overlay. The magenta dot is 40 studs down the line and marks the exact centre.
- Nothing had to move for this gun. The GLB did not change by a byte; `rig.json` gained the `sight` block and a
  reworded note.

## Differences from the sheet

- **A magazine was added.** The sheet shows none. A short flush box mag sits ahead of the trigger guard because the
  contract's rig needs a `Mag` part; it rocks forward when it drops.
- **The scope is an open tube.** The sheet shows a glowing orange lens. A solid lens would block the ADS camera, so the
  tube is hollow and the glow is a strip on its floor.
- The barrel is a black spine along the top of the arch ending in a muzzle box. On the sheet it is a separate
  rectangular tube that stands a little further forward of the arch.
- The stock is a solid angular block with a raised triangle panel; the sheet's stock has more cut-outs.
- `BLACKLINE` runs level along the arch. On the sheet it follows the curve.
- The bolt handle and ejection port (not on the sheet) are low on the right side of the receiver.

## Not verified here

- Nothing has been imported into Roblox Studio (steps 10–12 belong to the main session).
- The proxy forearms only clear the stock when they angle steeply outward (65° right, 60° left). The hands themselves
  sit cleanly; if real R15 arms clip, the lower rear corner of the stock is the first thing to trim.
- Support is the centre of the left hand, 0.31 below the arch's underside at that point, not a point on the surface.

Reset for the next asset: when all 12 are ticked, note the time spent and anything worth reusing, then start the next
tracker.
