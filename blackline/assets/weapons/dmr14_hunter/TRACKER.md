# DMR-14 Hunter (`dmr14_hunter`): asset tracker

Reference: `docs/blackline/reference/weapon_dmr14_hunter.png` · Lane: weapons · Budget: 4,500 tris

Built by `blackline/blender/weapons/build_weapons.py --only dmr14_hunter` from `gun_dmr14_hunter.py`.
Last full build 2026-11-28: 1,454 tris, length 3.80 studs, all contract checks (including the sight-line and Support checks added that day) and the GLB re-import check passed.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Measured off the sheet's blockout and detail panels at about 102 px per stud; numbers are in the docstring of `gun_dmr14_hunter.py`. Long olive arch with a black spine, black receiver, boxed scope, angular stock. Markings: `BLACKLINE`, `DMR-14`, `///`, a triangle emblem, charm with a triangle. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 3.80 studs long (range 3.6–4.0), 0.54 wide including the bolt handle, 1.59 tall. Checked against 0.9-stud proxy hands in `renders/dmr14_hunter_rig_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | 25 source pieces (cutters included) under `SRC_dmr14_hunter` in the `.blend`; the arch is one 15-point profile extruded across the width. Parts are boolean-unioned per part, so there are no interior faces; the build fails on any open edge or zero-area face. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Bevel modifier on every additive piece, applied before the union. Painted: panel grooves, edge highlights, cavity shading, the orange line along the arch, scope vent marks, grip grooves, stock accents, all text and the triangle emblem. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Six orthographic charts per part in one 1024 atlas at 210 px per stud. Nothing is mirrored. **Exception:** 51 faces hidden along their chart axis (inside the bore, scope tube, port and trigger guard) sit on flat colour swatches and overlap each other there. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | One material `M_DMR14_Body` shared by Body, Mag, Bolt and Trigger (base colour, normal, ORM); `Glow` is untextured. Skins: `skins/dmr14_hunter_standard.png` and `skins/dmr14_hunter_rare.png` (desert-tan arch, amber glow). |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,454 of 4,500 tris: Body 1,160, Mag 116, Bolt 44, Trigger 44, Glow 90. Five parts, two materials. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Pivots: Mag at the top centre where it seats, Bolt at its rest position, Trigger at its pin. Sockets are in `dmr14_hunter.rig.json` and shown in `renders/dmr14_hunter_sockets.png`. `rig_hands.png`: the right hand is on the grip, the left hand wraps the arch, neither clips the Mag, Bolt or charm. `rig_moved.png`: the Mag dropped 0.6 and rotated 25° clears the Body; the Bolt slides 0.25 back inside its port without touching the Body. The script enforces this with mesh overlap tests. `Sight` and `Support` have their own sections below. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | `renders/dmr14_hunter_{hero,side,top}.png`, Cycles CPU, 1280 × 720, 48 samples, denoised. Differences from the sheet are listed below. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

## Sight (ADS rule added 2026-11-28)

The rule from the main session: in aim-down-sights the camera sits on the line through `Sight` along the gun's
forward axis, and nothing may cross that line. In the game the first-person copy is drawn at 0.45 scale with `Sight`
`adsDistance` asset studs in front of the eye (1.2 for this gun, about 0.54 world studs), so the eye is behind the
whole gun. For this gun the game shows a full-screen scope overlay at full ADS and hides the model, so the rule
allows the tube to stay closed.

- **Scope.** `Sight` stays at `[0, 0.30, 1.02]`: on the tube's centre line, inside the eyepiece, 0.1035 from each
  side wall and 0.08 from top and bottom.
- The tube is open end to end anyway (all four walls from y −0.76 to 0.36), and the build holds it to the same test
  as the other guns: nothing, `Glow` included, crosses the line anywhere from a stud behind the butt to a stud past
  the muzzle, at rest or with the bolt back and the mag dropped. The closest surface is the glow strip on the tube
  floor, 0.068 under the line. The build measures this on the final meshes and fails otherwise (`check_sight` in
  `wpn_lib.py`); the numbers are in the `sight` block of `dmr14_hunter.rig.json`.
- The glow strip on the tube floor is visible through the tube while the ADS blend still draws the model. If it
  flares in Studio, moving it to the outside of the scope is a small change.
- `renders/dmr14_hunter_ads.png` is the view the game frames, without its overlay: from 1.2 behind the socket at a
  30° vertical field of view (`adsDistance` and `adsFov` copied from `src/shared/Weapons/Registry.luau` on
  2026-11-28; if main retunes them the picture goes out of date, the check does not). The magenta dot is 40 studs
  down the line and marks the exact centre.
- The `Sight` socket did not move. Of the files the game uses, only `rig.json` changed (`Support`, the `sight` block
  and the notes): the GLB and both skins are byte-identical to the build before the rule, so nothing needs
  re-importing. The `.blend` and the hands, sockets and ADS renders were rewritten.

## Support (moved 2026-11-28)

- `Support` is now the palm's contact point: on the underside of the arch, on the centre line, 0.02 inside the surface
  (`[0, -1.75, 0.43]`). It was `[0, -1.75, 0.10]`, the centre of a 0.9 hand hanging 0.31 below the arch. The game centres its 0.5 first-person hand block on
  the socket and pulls the third-person palm onto it, so with the old value the hand hung under the gun. The
  contract's own example puts Support on the handguard too. It is a surface point, not a hand centre: a rig that
  wants the hand lower has to add its own offset.
- The build now fails unless `Support` is on the centre line, within 0.03 above the underside of the part the left
  hand holds, with at least 0.05 of that part above it, and 0.5 to 2.2 ahead of the Grip (`check_support`).
- `rig_hands.png` was re-rendered. The 0.9 proxy hand centred on the socket swallows the arch's cross-section, which is what a wrap looks like at that size.
  Neither hand cube cuts the Mag, Bolt or charm, and both sleeves clear the whole gun.

## Differences from the sheet

- **A magazine was added.** The sheet shows none. A short flush box mag sits ahead of the trigger guard because the
  contract's rig needs a `Mag` part; it rocks forward when it drops.
- **The scope is an open tube.** The sheet shows a glowing orange lens. A solid lens would block the ADS camera, so the
  tube is hollow and the glow is a strip on its floor.
- The barrel is a black spine along the top of the arch ending in a muzzle box. On the sheet it is a separate
  rectangular tube that stands a little further forward of the arch.
- The stock is a solid angular block with a raised triangle panel; the sheet's stock has more cut-outs.
- `BLACKLINE` is a straight line of text tilted 10° up the arch. On the sheet it follows the curve.
- The bolt handle and ejection port (not on the sheet) are low on the right side of the receiver.

## Not verified here

- The main session imported this gun (its commit cf21445 says so). The GLB has not changed since; step 10 is main's
  to tick. Nothing else here has been through Studio.
- The proxy forearms only clear the gun at steep angles (right 85° down, left 75° out). The hands themselves sit
  cleanly; if real R15 arms clip, the lower rear corner of the stock is the first thing to trim.
- How the glow strip on the scope tube's floor looks while the ADS blend still draws the model.
- The exported `Body` has one zero-area triangle (three points in a line, made when an n-gon is triangulated). The
  build's own test looks at faces before triangulation and does not see it. It is harmless and was left alone,
  because fixing it would change this GLB, which is already imported.

Reset for the next asset: when all 12 are ticked, note the time spent and anything worth reusing, then start the next
tracker.
