# P-9 Sidekick (`p9_sidekick`): asset tracker

Reference: none (no production sheet; brief `docs/blackline/BRIEF.md` secondary weapons, look matched to the Titan-12
and R-90) · Lane: weapons · Budget: 2,500 tris (contract sidearm budget; main asked for under 3,000)

Built by `blackline/blender/weapons/build_weapons.py --only p9_sidekick` from `gun_p9_sidekick.py`.
Last full build 2026-11-29: 924 tris, length 1.24 studs, all contract checks (sight line, Support, hands, moved parts)
and the GLB re-import check passed.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | No sheet exists. Brief from the main session: a light, fast semi-auto pistol in the Titan-12 / R-90 look, smaller and slimmer than the Titan-12. Proportions, palette and markings are written in the docstring of `gun_p9_sidekick.py`: black frame, graphite slide with an orange face, white panels over the grip, orange trigger and accents, glowing `///`, `BLACKLINE` stencil, `P-9`, B charm. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 1.24 studs long (range 1.2–1.5; Titan-12 is 1.44), 0.40 wide across the grip panels and 0.38 across the slide (Titan-12: 0.47 and 0.44), 1.14 tall. Checked against 0.9-stud proxy hands in `renders/p9_sidekick_rig_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | 20 source pieces (4 of them cutters) under `SRC_p9_sidekick` in the `.blend`. The Slide is a hollow shell over a barrel that belongs to the Body, and the grip has a real mag well cut through it. Parts are boolean-unioned per part, so there are no interior faces; the build fails on any open edge or zero-area face. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Bevel modifier on every additive piece (0.006–0.025), applied before the union. Painted: panel grooves, edge highlights, cavity shading, rear slide serrations, grip grooves and its orange back-strap line, the orange slide face, the accent line over the glow bars, all text. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Six orthographic charts per part in one 1024 atlas at 323 px per stud. Nothing is mirrored. **Exception:** 52 faces hidden along their chart axis (inside the bore, slide channel, mag well, port and trigger guard) sit on flat colour swatches and overlap each other there. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | One material `M_P9_Body` shared by Body, Slide, Mag and Trigger (base colour, normal, ORM); `Glow` is untextured. Two materials in all. Skins: `skins/p9_sidekick_standard.png` and `skins/p9_sidekick_rare.png` (navy panels, cyan trigger and glow). |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 924 of 2,500 tris: Body 496, Slide 204, Mag 100, Trigger 44, Glow 80. Five parts, two materials. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Pivots: Slide at its rest position, Mag at its top centre in the well, Trigger at its pin. Sockets are in `p9_sidekick.rig.json` and shown in `renders/p9_sidekick_sockets.png`. `rig_hands.png`: the right hand is on the grip under the slide, the left hand cups it from the front of the grip; neither clips the Slide or the charm. `rig_moved.png`: the Slide travels 0.25 back without touching the Body at rest or anywhere along its travel and uncovers the barrel; the Mag dropped 0.6 and rotated 25° is clear of the grip. The script enforces this with mesh overlap tests. `Sight` and `Support` are below. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | `renders/p9_sidekick_{hero,side,top}.png`, Cycles CPU, 1280 × 720, 48 samples, denoised. There is no sheet to compare with; compared with the Titan-12 and R-90 renders for the house look instead. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

## Sight (ADS rule of 2026-11-28)

- **Iron sights**, like the Titan-12. `Sight` is `[0, 0.18, 0.75]`: on the bore line, at the rear sight, 0.05 above its
  top edge (0.70). The front post's top is level with the ears, 0.05 under the line; the notch is 0.108 wide.
- Nothing, `Glow` included, crosses the line from a stud behind the gun to a stud past the muzzle, at rest or in the
  moved pose. The build measures this on the final meshes (`check_sight`); the numbers are in the `sight` block of
  `p9_sidekick.rig.json`.
- `renders/p9_sidekick_ads.png` uses the Titan-12's ADS values (1.7 behind the socket, 62°), because
  `Registry.luau` has no P-9 entry yet. The sights are part of `Slide` and move with it; the socket does not.

## Support (main session, 2026-11-29)

- `Support` is the left palm's contact point **on the front strap of the grip**, under the trigger guard, on the
  centre line and 0.02 inside the surface: `[0, -0.10, -0.12]`. It is 0.16 from the Grip, so the two hand blocks
  overlap in the cupped hold.
- The build fails unless `Support` is on the centre line, within 0.03 of a forward-facing surface of the grip, with
  at least 0.05 of grip behind it (`check_support`, new `SUPPORT_FACE = "front"` mode).

## Differences from the Titan-12 family

- Smaller and slimmer: 1.24 long against 1.44, slide 0.38 wide against 0.44, slim grip.
- Graphite slide with an orange face instead of the Titan-12's white slide and glowing muzzle rim; the white is on
  the grip panels.

## Not verified here

- Nothing has been imported into Roblox Studio (steps 10–12 belong to the main session).
- **Hold.** With Support on the grip's front strap the two 0.9 proxy hands nearly coincide. Whether real R15 arms
  look right in this hold needs a Studio check.
- **Mag path.** The well is slanted: slide the mag out along Roblox (0, −0.96, 0.27) for about 0.5 before swinging it.
- ADS values are borrowed from the Titan-12 until main adds a registry entry.

Reset for the next asset: when all 12 are ticked, note the time spent and anything worth reusing, then start the next
tracker.
