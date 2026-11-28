# SG-12 Breaker (`sg12_breaker`): asset tracker

Reference: `docs/blackline/reference/weapon_sg12_breaker.png` · Lane: weapons · Budget: 3,500 tris

Built by `blackline/blender/weapons/build_weapons.py --only sg12_breaker` from `gun_sg12_breaker.py`.
Last full build 2026-11-28: 1,576 tris, length 2.80 studs, all contract checks (including the sight-line check added that day) and the GLB re-import check passed.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Measured off the sheet's side view at 420 px per stud; numbers are in the docstring of `gun_sg12_breaker.py`. Big orange octagonal muzzle block, white upper, black body, orange grip foot, stub stock. Markings: `SG-12 ///`, hex `B` badge, charm with a `B`. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 2.80 studs long (range 2.6–3.0), 0.61 wide at the muzzle block, 1.33 tall. Checked against 0.9-stud proxy hands in `renders/sg12_breaker_rig_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | 27 source pieces under `SRC_sg12_breaker` in the `.blend`; the muzzle block is an octagonal prism with a lofted nose. Parts are boolean-unioned per part, so there are no interior faces; the build fails on any open edge or zero-area face. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Bevel modifier on every piece (0.006–0.03), applied before the union. Painted: panel grooves, edge highlights, cavity shading, muzzle-block seams, badge and pump-plate screws, pump vent slots, grip grooves, orange accents, all text. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Six orthographic charts per part in one 1024 atlas at 219 px per stud. Nothing is mirrored. **Exception:** 61 faces hidden along their chart axis (inside the bore, ports and trigger guard) sit on flat colour swatches and overlap each other there. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | One material `M_SG12_Body` shared by Body, Pump and Trigger; `Glow` is untextured. Skins: `skins/sg12_breaker_standard.png` and `skins/sg12_breaker_rare.png` (green block and foot, green glow). |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,576 of 3,500 tris: Body 1,284, Pump 188, Trigger 44, Glow 60. Four parts, two materials. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Pivots: Pump at its rest position, Trigger at its pin. Sockets are in `sg12_breaker.rig.json` and shown in `renders/sg12_breaker_sockets.png`. `rig_hands.png`: the right hand is on the grip, the left hand on the Pump, neither clips anything else. `rig_moved.png`: the Pump slides 0.25 back without touching the Body at rest, halfway or at full travel. The script enforces this with mesh overlap tests. `Sight` follows the ADS rule; see "Sight" below. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | `renders/sg12_breaker_{hero,side,top}.png`, Cycles CPU, 1280 × 720, 48 samples, denoised. Differences from the sheet are listed below. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

## Sight (ADS rule added 2026-11-28)

The rule from the main session: in aim-down-sights the camera sits on the line through `Sight` along the gun's
forward axis, about 0.55 studs behind the socket, and nothing may cross that line.

- **Iron sights only.** This gun has no reflex or holo optic (the sheet shows a plain top block), so the iron-sight
  clause applies. `Sight` is now `[0, 0.02, 0.93]`: on the bore line, at the rear sight, 0.05 above its top edge
  (measured top 0.88). It was at z 0.88, which put the camera line along the top face of the front post.
- From 0.70 behind the socket to past the muzzle nothing crosses the line, `Glow` included. The closest surface is the
  front post's top, 0.05 under it. The build measures this on the final meshes and fails otherwise (`check_sight` in
  `wpn_lib.py`); the numbers are in the `sight` block of `sg12_breaker.rig.json`.
- `renders/sg12_breaker_ads.png` is the view from the eye, 0.55 behind the socket, at a 60° vertical field of view.
  The magenta dot is 40 studs down the line, so it marks the exact centre and is only visible if the line is clear.
- Only the socket moved. The GLB did not change by a byte; `rig.json` is the only file that changed.

## Differences from the sheet

- **No magazine.** The sheet shows neither a mag nor a pump. The lower fore-end with its white vented plates is the
  `Pump`, and the `MagWell` socket marks a shell loading port under the barrel housing.
- The charm hangs under the muzzle block. On the sheet it hangs from the trigger guard, which is inside the right hand
  of a blocky R15 character.
- The glowing `///` bars are on the left side only; the right side has the ejection port there and a small painted `///`.
- Iron sights (rear notch block and front post) were added for ADS. The sheet has a plain top block.
- The lower body is simpler than the sheet's stepped underside, and there is a gap behind the Pump for its travel.

## Not verified here

- Nothing has been imported into Roblox Studio (steps 10–12 belong to the main session).
- The Support socket rides on the Pump. Moving the left hand with the Pump during the pump action is rig-code work.

Reset for the next asset: when all 12 are ticked, note the time spent and anything worth reusing, then start the next
tracker.
