# R-90 Striker (`r90_striker`): asset tracker

Reference: `docs/blackline/reference/weapon_r90_striker.png` · Lane: weapons · Budget: 4,000 tris

Built by `blackline/blender/weapons/build_weapons.py --only r90_striker` from `gun_r90_striker.py`.
Last full build 2026-11-28 (rebuilt that day for the ADS rule): 1,932 tris, length 3.03 studs, all contract checks
(including the sight-line and Support checks added that day) and the GLB re-import check passed.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Measured off the sheet's 3/4 final view at about 400 px per stud; numbers are in the docstring of `gun_r90_striker.py`. Bullpup layout: orange wedge shroud, off-white upper shell, black body, compact boxed optic on a rail, thumbhole grip, mag behind the grip. Markings: `BLACKLINE`, `B`, `R-90 ///`, charm with a `B`. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 3.03 studs long (range 3.0–3.4), 0.52 wide (0.57 with the bolt handle), 1.75 tall including the optic. Checked against 0.9-stud proxy hands in `renders/r90_striker_rig_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | 31 source pieces under `SRC_r90_striker` in the `.blend`; the shroud is a tapered frustum and the optic is a short four-wall frame. Parts are boolean-unioned per part, so there are no interior faces; the build fails on any open edge or zero-area face. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Bevel modifier on every additive piece (0.006–0.055), applied before the union. Painted: panel grooves, edge highlights, cavity shading, shroud seam and screws, grip grooves, mag ribs, orange accent lines, all text. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Six orthographic charts per part in one 1024 atlas at 206 px per stud. Nothing is mirrored. **Exception:** 55 faces hidden along their chart axis (inside the optic frame, mag well, port and thumbhole) sit on flat colour swatches and overlap each other there. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | One material `M_R90_Body` shared by Body, Mag, Bolt and Trigger; `Glow` is untextured. Skins: `skins/r90_striker_standard.png` and `skins/r90_striker_rare.png` (violet shroud, violet glow). |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,932 of 4,000 tris: Body 1,614, Mag 100, Bolt 44, Trigger 44, Glow 130. Five parts, two materials. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Pivots: Mag at its top centre in the well under the rear block, Bolt at its rest position in the port, Trigger at its pin. Sockets are in `r90_striker.rig.json` and shown in `renders/r90_striker_sockets.png`. `rig_hands.png`: the right hand is on the grip, the left hand wraps the fore-end, neither clips the Mag, Bolt or charm. `rig_moved.png`: the Mag dropped 0.6 and rotated 25° clears the Body; the Bolt stays inside its port. The script enforces all of this with mesh overlap tests. `Sight` and `Support` have their own sections below. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | `renders/r90_striker_{hero,side,top}.png`, Cycles CPU, 1280 × 720, 48 samples, denoised. Differences from the sheet are listed below. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

## Sight (ADS rule added 2026-11-28)

The rule from the main session: in aim-down-sights the camera sits on the line through `Sight` along the gun's
forward axis, and nothing may cross that line. In the game the first-person copy is drawn at 0.45 scale with `Sight`
`adsDistance` asset studs in front of the eye (1.3 for this gun, about 0.59 world studs), so the eye is behind the
whole gun and the line has to be clear along the gun's full length.

- **Open-frame optic.** The optic is a rectangular frame with no glass face, lens plane or panel, and all four walls
  run from its front face to its back face (y 0.02 to 0.30). `Sight` is `[0, 0.16, 1.045]`: the centre of the opening
  (0.121 from each side wall, 0.09 from roof and floor) and mid-way along the frame.
- **The optic was rebuilt for this rule.** It was a hood 0.47 long around a 0.23 × 0.13 window with a glow strip on its
  floor, 0.053 under the line. It is now 0.28 long around a 0.24 × 0.18 window, which is closer to the sheet's
  compact optic and gives a larger view, and nothing glows inside the window: the optic's lights are a three-sided rim
  on the frame's front face and a bar on each outer side. From the aiming eye only a thin sliver of each side bar's
  rear edge shows beside the frame.
- Nothing, `Glow` included, crosses the line anywhere from a stud behind the butt to a stud past the muzzle, at rest
  or with the bolt back and the mag dropped. The closest surface is the frame itself, 0.09 from the line. Seen end-on
  the socket sits in an enclosed see-through hole 0.242 × 0.18 and is at its centre. The build measures all of this
  on the final meshes and fails otherwise (`check_sight` in `wpn_lib.py`); the numbers are in the `sight` block of
  `r90_striker.rig.json`.
- `renders/r90_striker_ads.png` is the view the game frames: from 1.3 behind the socket at a 58° vertical field of
  view (`adsDistance` and `adsFov` copied from `src/shared/Weapons/Registry.luau` on 2026-11-28; if main retunes them
  the picture goes out of date, the check does not). The magenta dot is 40 studs down the line, so it marks the exact
  centre and is only visible if the line is clear. From there the clear window is about ±4.8° wide and ±3.6° tall.
- **The GLB changed** (optic frame, optic lights, one more rail tooth), and so did both skins and `rig.json`. The
  main session imported an earlier build of this gun, so it needs importing again.

## Support (moved 2026-11-28)

- `Support` is now the palm's contact point: on the underside of the fore-end, on the centre line, 0.02 inside the surface
  (`[0, -0.96, 0.02]`). It was `[0, -0.93, -0.31]`, the centre of a 0.9 hand hanging 0.31 below the fore-end. The game centres its 0.5 first-person hand block on
  the socket and pulls the third-person palm onto it, so with the old value the hand hung under the gun. The
  contract's own example puts Support on the handguard too. It is a surface point, not a hand centre: a rig that
  wants the hand lower has to add its own offset.
- The build now fails unless `Support` is on the centre line, within 0.03 above the underside of the part the left
  hand holds, with at least 0.05 of that part above it, and 0.5 to 2.2 ahead of the Grip (`check_support`).
- `rig_hands.png` was re-rendered. The 0.9 proxy hand centred on the socket swallows the fore-end's cross-section, which is what a wrap looks like at that size.
  Neither hand cube cuts the Mag, Bolt or charm, and both sleeves clear the whole gun.

## Differences from the sheet

- The optic is an open frame with no lens, so the ADS camera can look through it. The sheet draws a lit orange
  window; here the optic's lights are on its front face and outer sides instead. Its top is boxier than the sheet's
  sloped one.
- The `B` is the built-in font's italic B, not the sheet's custom logo shape.
- The bolt handle and ejection port are on the right side of the rear block, which the sheet never shows.
- The shroud is a four-sided taper with chamfered edges; the sheet's has more facets.
- The fore-end under the body is shorter and the trigger guard simpler than on the sheet.

## Not verified here

- This build has not been through Roblox Studio (steps 10–12 belong to the main session, which imported an earlier
  build).
- The gun is compact: the two hand proxies sit 0.06 apart, and the forearm proxies only clear the gun at odd angles
  (right 75° out, left straight down). Whether the real two-handed pose looks natural needs a Studio check.
- How large the optic's window reads in ADS depends on `adsDistance` and `adsFov`, which are main's to tune.

Reset for the next asset: when all 12 are ticked, note the time spent and anything worth reusing, then start the next
tracker.
