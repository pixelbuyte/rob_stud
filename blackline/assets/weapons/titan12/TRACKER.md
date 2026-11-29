# Titan-12 (`titan12`): asset tracker

Reference: `docs/blackline/reference/weapon_titan12.png` · Lane: weapons · Budget: 2,500 tris

Built by `blackline/blender/weapons/build_weapons.py --only titan12` from `gun_titan12.py`.
Last full build 2026-11-28: 1,060 tris, length 1.44 studs, all contract checks (including the sight-line and Support checks added that day) and the GLB re-import check passed.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Read from the sheet's 3/4 final view and small side view; numbers are in the docstring of `gun_titan12.py`. Chunky pistol: white slide over a black frame, tall muzzle block with a glowing orange square rim, orange trigger. Markings: `BLACKLINE ///`, `TITAN-12`, glowing `///`, a square X emblem, charm with a `B`. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 1.44 studs long (range 1.2–1.5), 0.47 wide, 1.27 tall. Checked against 0.9-stud proxy hands in `renders/titan12_rig_hands.png`. The slide starts at z 0.47, just above the top of the grip hand (0.45). |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | 23 source pieces (5 of them cutters) under `SRC_titan12` in the `.blend`. The Slide is a hollow shell over a barrel that belongs to the Body, and the grip has a real mag well cut through it. Parts are boolean-unioned per part, so there are no interior faces; the build fails on any open edge or zero-area face. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Bevel modifier on every additive piece (0.006–0.03), applied before the union. Painted: panel grooves, edge highlights, cavity shading, slide serrations, grip grooves and its orange back-strap line, the X emblem, the accent line over the glow bars, all text. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Six orthographic charts per part in one 1024 atlas at 274 px per stud. Nothing is mirrored. **Exception:** 46 faces hidden along their chart axis (inside the bore, slide channel, mag well, port and trigger guard) sit on flat colour swatches and overlap each other there. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | One material `M_TITAN12_Body` shared by Body, Slide, Mag and Trigger (base colour, normal, ORM); `Glow` is untextured. Skins: `skins/titan12_standard.png` and `skins/titan12_rare.png` (navy slide, cyan trigger and glow). |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,060 of 2,500 tris: Body 584, Slide 248, Mag 84, Trigger 44, Glow 100. Five parts, two materials. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Pivots: Slide at its rest position, Mag at its top centre in the well, Trigger at its pin. Sockets are in `titan12.rig.json` and shown in `renders/titan12_sockets.png`. `rig_hands.png`: the right hand is on the grip under the slide, the left hand cups it from below, around the bottom of the grip and the mag's base plate; neither clips the Slide. `rig_moved.png`: the Slide travels 0.25 back without touching the Body at rest, halfway or at full travel, and uncovers the barrel; the Mag dropped 0.6 and rotated 25° is clear of the grip. The script enforces this with mesh overlap tests. `Sight` and `Support` have their own sections below. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | `renders/titan12_{hero,side,top}.png`, Cycles CPU, 1280 × 720, 48 samples, denoised. Differences from the sheet are listed below. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

## Sight (ADS rule added 2026-11-28)

The rule from the main session: in aim-down-sights the camera sits on the line through `Sight` along the gun's
forward axis, and nothing may cross that line. In the game the first-person copy is drawn at 0.45 scale with `Sight`
`adsDistance` asset studs in front of the eye (1.7 for this gun, about 0.77 world studs), so the eye is behind the
whole gun and the line has to be clear along the gun's full length.

- **Iron sights only.** This gun has no reflex or holo optic. The sheet shows plain top blocks, but the main
  session's message lists the Titan-12 under optics, so irons need main's confirmation. `Sight` is `[0, 0.21, 0.81]`:
  on the bore line, at the rear sight, 0.05 above its top edge (measured top 0.76). It was at z 0.755, which put the
  camera line through the top of the front post. The 0.05 is taken in asset studs, like every other number in
  `rig.json`.
- Nothing, `Glow` included, crosses the line anywhere from a stud behind the butt to a stud past the muzzle, at rest
  or with the slide back and the mag dropped. The closest surface is the front post's top (on `Slide`), 0.05 under
  the line. Seen end-on the socket has open sky above it, the rear sight is a pair of ears next to the bore line with a
  notch between them (floor 0.68), and the front post stands level with the ears. The build measures all of this on the final meshes and fails otherwise (`check_sight` in
  `wpn_lib.py`); the numbers are in the `sight` block of `titan12.rig.json`.
- The sights are part of `Slide`. The socket is a fixed point in gun space; when the slide cycles the sight geometry
  moves 0.25 back along the line and nothing rises into it.
- `renders/titan12_ads.png` is the view the game frames: from 1.7 behind the socket at a 62° vertical field of view
  (`adsDistance` and `adsFov` copied from `src/shared/Weapons/Registry.luau` on 2026-11-28; if main retunes them the
  picture goes out of date, the check does not). The magenta dot is 40 studs down the line, so it marks the exact
  centre and is only visible if the line is clear.
- Of the files the game uses, only `rig.json` changed: the GLB and both skins are byte-identical to the build before
  the rule. The `.blend` and the hands, sockets and ADS renders were rewritten.

## Support (moved 2026-11-28)

- `Support` is now the palm's contact point: the middle of the Mag's base plate (the sidearm's cupped hold), on the centre line, 0.02 inside the surface
  (`[0, 0.125, -0.485]`). It was `[0, 0.04, -0.60]`, the centre of a 0.9 hand, 0.095 below the base plate. The game centres its 0.5 first-person hand block on
  the socket and pulls the third-person palm onto it, so with the old value the hand hung under the gun. The
  contract's own example puts Support on the handguard too. It is a surface point, not a hand centre: a rig that
  wants the hand lower has to add its own offset.
- The build now fails unless `Support` is on the centre line, within 0.03 above the underside of the part the left
  hand holds, with at least 0.05 of that part above it, and within 0.8 of the Grip (`check_support`).
- `rig_hands.png` was re-rendered. The two 0.9 proxy hands now overlap by 0.415 in Z; the game's 0.5 hand block centred here holds the bottom of the grip and just overlaps the right hand's block.
  Neither hand cube cuts the Slide, and both sleeves clear the whole gun.

## Differences from the sheet

- The slide is a plain box shell with a black top rib. The sheet's white upper has a stepped profile with a raised
  rear and black inserts on top.
- Iron sights (two rear ears and a front post) were added on the slide for ADS. The sheet has plain top blocks.
- The charm hangs from the frame just ahead of the trigger guard. On the sheet it hangs from the guard's front bar,
  which would put the token inside the right hand.
- The painted `///` after `BLACKLINE` is on the left side only; the right side has the ejection port there.
- The X emblem and the line over the glow bars are painted. The sheet's emission map lights them.
- The rear overhang is shorter than on the sheet (0.32 behind the grip centre) so a forearm can leave the hand at an
  angle without cutting the back of the gun.

## Not verified here

- Nothing has been imported into Roblox Studio (steps 10–12 belong to the main session).
- **Cupped hold.** Support is under the grip, as the contract says for sidearms. The two 0.9 proxy hands overlap by
  0.415 in Z, and the rig check lets a forearm proxy touch the other hand for this gun only. Whether real R15 arms
  look right in this hold needs a Studio check.
- **Mag path.** The contract's moved pose (0.6 down, 25°) is clear of the grip, but the well is slanted, so a mag
  moved straight down passes through the grip wall on the way. Slide it out along Blender (0, 0.24, −0.97), which is
  Roblox (0, −0.97, 0.24), for about 0.6, then swing it. This is in the `notes` of `titan12.rig.json`.
- The sights are part of `Slide`, so the sight picture moves 0.25 back when the slide cycles while the `Sight` socket
  stays put. How that reads in ADS needs a Studio check.
- The main session has not yet confirmed that iron sights are acceptable on this gun, or that the 0.05 is in asset
  studs.

Reset for the next asset: when all 12 are ticked, note the time spent and anything worth reusing, then start the next
tracker.
