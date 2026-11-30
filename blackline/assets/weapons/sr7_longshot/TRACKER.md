# SR-7 Longshot (`sr7_longshot`): asset tracker

Reference: none (no production sheet; brief `docs/blackline/BRIEF.md`, look matched to the DMR-14) · Lane: weapons ·
Budget: 4,500 tris (sniper is not in the contract yet; the DMR budget was used)

Built by `blackline/blender/weapons/build_weapons.py --only sr7_longshot` from `gun_sr7_longshot.py`.
Last full build 2026-11-29: 1,902 tris, length 4.52 studs, all contract checks (sight line, Support, hands, moved
parts including the bolt's lift) and the GLB re-import check passed.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | No sheet exists. Brief from the main session: a long bolt-action sniper with a big scope, a bipod folded under the barrel, a Bolt that pivots on its hinge so it can lift and slide, and the DMR-14's sockets. Proportions, palette and markings are written in the docstring of `gun_sr7_longshot.py`: black receiver, scope and grip, tan forend and stock, steel barrel and bolt, orange bolt knob and trigger, glowing `///`, `BLACKLINE` stencil, `SR-7` panels, B charm. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 4.52 studs long (DMR-14: 3.80; lane range for snipers 4.2–4.8), 0.41 wide (0.59 with the bolt handle), 1.79 tall including the scope. Checked against 0.9-stud proxy hands in `renders/sr7_longshot_rig_hands.png`. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | 38 source pieces (7 of them cutters) under `SRC_sr7_longshot` in the `.blend`. The barrel and the bolt body are 12-sided cylinders; the scope is a boxed tube cut through from end to end; the bolt lies in a channel cut along the top of the receiver, with a slot for its handle through the right-hand top corner. Parts are boolean-unioned per part, so there are no interior faces; the build fails on any open edge or zero-area face. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Bevel modifier on every additive piece except the two cylinders (0.006–0.03), applied before the union. Painted: panel grooves, edge highlights, cavity shading, the forend's accent line, stock seam and edge line, scope ring line and range marks, grip grooves, all text. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | Six orthographic charts per part in one 1024 atlas at 187 px per stud. Nothing is mirrored. **Exception:** 105 faces hidden along their chart axis (inside the bore, brake ports, scope tube, bolt channel, mag well and trigger guard, and on the barrel between the bipod legs) sit on flat colour swatches and overlap each other there. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | One material `M_SR7_Body` shared by Body, Mag, Bolt and Trigger (base colour, normal, ORM); `Glow` is untextured. Two materials in all. Skins: `skins/sr7_longshot_standard.png` and `skins/sr7_longshot_rare.png` (arctic white forend and stock, cyan knob, trigger and glow). |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,902 of 4,500 tris: Body 1,536, Mag 100, Bolt 132, Trigger 44, Glow 90. Five parts, two materials. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | Pivots: Bolt on its own axis at the handle's station (its hinge), Mag at its top centre in the well, Trigger at its pin. Sockets are in `sr7_longshot.rig.json` and shown in `renders/sr7_longshot_sockets.png`. `rig_hands.png`: the right hand is on the grip, the left hand wraps the forend; neither clips the Mag, Bolt or charm, and both sleeves clear the gun. `rig_moved.png`: the Bolt is turned 60° up and slid 0.25 back, the Mag dropped 0.6 and rotated 25°. The script checks with mesh overlap tests that the Bolt clears the Body at five steps of the lift and, lifted, at four steps of 0.26 travel, and that the dropped Mag clears the Body. `Sight`, `Support` and the bolt are below. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | `renders/sr7_longshot_{hero,side,top}.png`, Cycles CPU, 1280 × 720, 48 samples, denoised. There is no sheet to compare with; compared with the DMR-14 renders for the house look instead. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

## Bolt (bolt action)

- The Bolt is one object: a cylinder on its own axis (Blender z 0.585, along Y) with a handle arm and an orange knob
  out to the right (−X). **Its pivot is on that axis at the handle's station, `[0, 0.15, 0.585]`.** This is the hinge
  main asked for; it differs from the contract's "Bolt: rest position, moves along +Y" only in that the Bolt also
  turns.
- To open: turn it +60° about Blender +Y through the pivot, which is **+60° about Roblox +Z** (the handle comes up),
  then slide it back along Blender +Y, **Roblox +Z**, by up to 0.26. Reverse to close.
- The handle moves in a slot cut through the receiver's right-hand top corner and the knob stays 0.03 under the
  scope when lifted. The bolt sits above z 0.45, the top of the 0.9 proxy hand at the Grip.
- The game's `ViewmodelController` only slides a Bolt today (0.26 on the rack, 0.24 on the kick). Sliding this one
  without lifting it first is also clear of the Body, because the slot is open behind the handle.

## Sight (ADS rule of 2026-11-28)

- **Scope**, the same pattern as the DMR-14's. `Sight` is `[0, 0.42, 1.12]`: on the tube's centre line, inside the
  eyepiece, 0.121 from each side wall and 0.085 from top and bottom.
- The tube is open end to end (y −1.15 to 0.52). Nothing, `Glow` included, crosses the line from a stud behind the
  butt to a stud past the muzzle, at rest or with the bolt open and the mag dropped. The closest surface is the glow
  strip on the tube floor, 0.073 under the line. The build measures this on the final meshes (`check_sight`); the
  numbers are in the `sight` block of `sr7_longshot.rig.json`.
- `renders/sr7_longshot_ads.png` uses the DMR-14's ADS values (1.2 behind the socket, 30°), because `Registry.luau`
  has no SR-7 entry yet. The lane assumed the game hides this model behind the scope overlay at full ADS, as it does
  for the DMR-14.

## Support

- `Support` is the palm's contact point on the underside of the forend, on the centre line and 0.02 inside the
  surface: `[0, -1.30, 0.18]`, the same convention as the DMR-14.

## Lane decisions that are not in the contract

- **Kind `sniper`.** `ASSET_CONTRACT.md` has no sniper row. The lane used a length range of 4.2–4.8 studs (longer
  than the DMR's 3.6–4.0) and the DMR's 4,500-triangle budget. Main should confirm or change these.
- **The bipod does not deploy.** It is folded forward under the barrel and joined into `Body`, as asked. Making it
  deploy would need two more parts with hinge pivots.
- The scope check accepts kind `scope` on the sniper as well as the marksman rifle.

## Not verified here

- Nothing has been imported into Roblox Studio (steps 10–12 belong to the main session).
- The proxy forearms clear the gun at steep angles (right 65° out, left 70° out).
- ADS values are borrowed from the DMR-14 until main adds a registry entry.
- The lifted bolt has only been checked against the gun, not against a hand: the right hand has to leave the grip
  to work it, which is animation work.

Reset for the next asset: when all 12 are ticked, note the time spent and anything worth reusing, then start the next
tracker.
