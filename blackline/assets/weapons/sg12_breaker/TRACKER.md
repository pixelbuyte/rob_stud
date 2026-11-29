# SG-12 Breaker (`sg12_breaker`): asset tracker

Reference: `docs/blackline/reference/weapon_sg12_breaker.png` · Lane: weapons · Budget: 3,500 tris

Built by `blackline/blender/weapons/build_weapons.py --only sg12_breaker` from `gun_sg12_breaker.py`.
Last full build 2026-11-28 (rebuilt that day for the ADS rule): 1,532 tris, length 2.80 studs, all contract checks
(including the sight-line and Support checks added that day) and the GLB re-import check passed.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Measured off the sheet's side view at 420 px per stud; numbers are in the docstring of `gun_sg12_breaker.py`. Big orange octagonal muzzle block, white upper, black body, small boxed sight on the top block, orange grip foot, stub stock. Markings: `SG-12 ///`, hex `B` badge, charm with a `B`. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 2.80 studs long (range 2.6–3.0), 0.61 wide at the muzzle block, 1.48 tall including the sight. Checked against 0.9-stud proxy hands in `renders/sg12_breaker_rig_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | 27 source pieces under `SRC_sg12_breaker` in the `.blend`; the muzzle block is an octagonal prism with a lofted nose and the sight is a short four-wall frame. Parts are boolean-unioned per part, so there are no interior faces; the build fails on any open edge or zero-area face. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Bevel modifier on every additive piece (0.006–0.03), applied before the union. Painted: panel grooves, edge highlights, cavity shading, muzzle-block seams, badge and pump-plate screws, pump vent slots, grip grooves, orange accents, all text. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Six orthographic charts per part in one 1024 atlas at 211 px per stud. Nothing is mirrored. **Exception:** 54 faces hidden along their chart axis (inside the bore, sight frame, ports and trigger guard, and on the Pump behind its side plates) sit on flat colour swatches and overlap each other there. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | One material `M_SG12_Body` shared by Body, Pump and Trigger; `Glow` is untextured. Skins: `skins/sg12_breaker_standard.png` and `skins/sg12_breaker_rare.png` (green block and foot, green glow). |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,532 of 3,500 tris: Body 1,240, Pump 188, Trigger 44, Glow 60. Four parts, two materials. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Pivots: Pump at its rest position, Trigger at its pin. Sockets are in `sg12_breaker.rig.json` and shown in `renders/sg12_breaker_sockets.png`. `rig_hands.png`: the right hand is on the grip, the left hand wraps the Pump, neither clips the charm. `rig_moved.png` shows the Pump 0.25 back, as the contract asks. The game moves it further (0.32 on the rack, 0.34 on the fire kick), so the Pump was shortened to leave 0.36 of room behind it and the script checks that it clears the Body over the whole 0.34 with mesh overlap tests. `Sight` and `Support` have their own sections below. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | `renders/sg12_breaker_{hero,side,top}.png`, Cycles CPU, 1280 × 720, 48 samples, denoised. Differences from the sheet are listed below. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

## Sight (ADS rule added 2026-11-28)

The rule from the main session: in aim-down-sights the camera sits on the line through `Sight` along the gun's
forward axis, and nothing may cross that line. In the game the first-person copy is drawn at 0.45 scale with `Sight`
`adsDistance` asset studs in front of the eye (1.4 for this gun, about 0.63 world studs), so the eye is behind the
whole gun and the line has to be clear along the gun's full length.

- **Open-frame optic.** The sheet's detail, final and first-person panels show a small hooded box on the top block,
  and the main session's message lists the SG-12 under reflex and holo optics. The first build read it as a plain
  block and put iron sights on it (two ears and a front post). **That was wrong and has been replaced**: the box is
  now a rectangular frame with no glass face, lens plane or panel, all four walls running from its front face to its
  back face (y −0.17 to 0.07), and there is no front post.
- `Sight` is `[0, -0.05, 0.915]`: the centre of the opening (0.115 from each side wall, 0.08 from roof and floor)
  and mid-way along the frame. It was `[0, 0.02, 0.88]`, level with the tops of the old iron sights.
- Nothing, `Glow` included, crosses the line anywhere from a stud behind the butt to a stud past the muzzle, at rest
  or with the pump back. The closest surface is the frame itself, 0.08 from the line. Seen end-on the socket sits in
  an enclosed see-through hole 0.23 × 0.16 and is at its centre. The build measures all of this on the final meshes
  and fails otherwise (`check_sight` in `wpn_lib.py`); the numbers are in the `sight` block of
  `sg12_breaker.rig.json`.
- Nothing glows inside the window or under the eye. The frame's lights are on its outer sides (from the aiming eye
  only a thin sliver of each one's rear edge shows beside the frame), and the top light ahead of it is hidden behind
  the frame in ADS. Two lights were removed: the one on top of the stock and the one on the rear body just behind
  the sight block.
- `renders/sg12_breaker_ads.png` is the view the game frames: from 1.4 behind the socket at a 62° vertical field of
  view (`adsDistance` and `adsFov` copied from `src/shared/Weapons/Registry.luau` on 2026-11-28; if main retunes them
  the picture goes out of date, the check does not). The magenta dot is 40 studs down the line, so it marks the exact
  centre and is only visible if the line is clear. From there the clear window is about ±4.3° wide and ±3.0° tall.
  The orange shape at the bottom of the window is the top of the muzzle block, 0.135 under the line.
- **The GLB changed** (sight frame instead of iron sights, sight block widened, lights moved, Pump shortened by
  0.09), and so did both skins and `rig.json`. The
  main session imported the earlier build of this gun, so it needs importing again.

## Support (moved 2026-11-28)

- `Support` is now the palm's contact point: on the underside of the Pump, on the centre line, 0.02 inside the surface
  (`[0, -1.165, -0.05]`). It was `[0, -1.12, -0.38]`, the centre of a 0.9 hand hanging 0.31 below the Pump. The game centres its 0.5 first-person hand block on
  the socket and pulls the third-person palm onto it, so with the old value the hand hung under the gun. The
  contract's own example puts Support on the handguard too. It is a surface point, not a hand centre: a rig that
  wants the hand lower has to add its own offset.
- The build now fails unless `Support` is on the centre line, within 0.03 above the underside of the part the left
  hand holds, with at least 0.05 of that part above it, and 0.5 to 2.2 ahead of the Grip (`check_support`).
- `rig_hands.png` was re-rendered. The 0.9 proxy hand centred on the socket swallows the Pump and reaches the barrel housing above it and the back of the muzzle block, which is what a wrap looks like at that size.
  Neither hand cube reaches the charm, and both sleeves clear the whole gun.

## Differences from the sheet

- **No magazine.** The sheet shows neither a mag nor a pump. The lower fore-end with its white vented plates is the
  `Pump`, and the `MagWell` socket marks a shell loading port under the barrel housing.
- The charm hangs under the muzzle block. On the sheet it hangs from the trigger guard, which is inside the right hand
  of a blocky R15 character.
- The glowing `///` bars are on the left side only; the right side has the ejection port there and a small painted `///`.
- The boxed sight is an open frame, so the ADS camera can look through it. On the sheet its front face looks closed.
  The frame is also taller and shorter than the sheet's low box (about 1.85 times as tall, 0.7 times as long), to give
  the ADS window a usable height, and its lights are on its sides where the sheet has them on the top block.
- The Pump is 0.41 long. It was 0.50 before it was shortened for the game's 0.34 travel.
- The lower body is simpler than the sheet's stepped underside, and there is a gap behind the Pump for its travel.

## Not verified here

- This build has not been through Roblox Studio (steps 10–12 belong to the main session, which imported the earlier
  build in its commit cf21445).
- The Support socket rides on the Pump. Moving the left hand with the Pump during the pump action is rig-code work.
- The proxy forearms clear the gun at steep angles (right 65° out, left 70° down).
- The exported `Body` has one zero-area triangle (three points in a line, made when an n-gon is triangulated). The
  build's own test looks at faces before triangulation and does not see it. It is harmless and was left alone,
  because fixing it in the generator would also change the DMR-14 GLB, which is already imported.
- How large the sight's window reads in ADS depends on `adsDistance` and `adsFov`, which are main's to tune.

Reset for the next asset: when all 12 are ticked, note the time spent and anything worth reusing, then start the next
tracker.
