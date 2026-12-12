# Ember Isle playtest (2026-12-07)

A solo match with 7 bots on `/cwmap emberisle`, in Roblox Studio on the BlackLine place. It was driven through
Studio's MCP server by `tools/emberisle/playtest_emberisle.mjs`. The raw numbers are in `playtest/report.json`
(the last full run). The place was not saved or published.

**Result: playable.**
- The match goes live on Ember Isle, with the HUD reading "EMBER ISLE · FIRST TO 30 KILLS".
- Both teams spawn in their own yards.
- All 7 bots moved and both teams scored kills.
- A real character walked up every stair: both bases, the relay, the warehouse mezzanine, the resort, and all four
  houses, from the ground floor to the upper floor to the roof.
- Pathfinding found a route from each team's spawn to every floor and roof.
- There are no invisible walls. Walls stop shots, and openings let them through.

## What was checked, and how

| Check | Method | Result |
|---|---|---|
| Match on the map | `/cwmap emberisle`, then `/cwsolo` | Live, `ArenaId = EmberIsle`, 7 bots, player spawned in their team's yard (BLUE at x 6476, RED at x 5524) |
| Invisible walls | Every part in the arena that is nearly see-through (Transparency 0.9 or more) but collides or is queryable | **None** (SpawnLocations and the camera marker excluded) |
| Queryable skins | Skin meshes that collide or answer raycasts | None (the kit isn't imported yet, so no skins exist) |
| Walls block shots | 72 horizontal rays (every 5°, 90 studs) from inside each ground floor, using the game's filter (characters and bots excluded) | See the table below. No ray hit an invisible part |
| Doors, stairs, roofs | `PathfindingService` routes from each spawn to every floor and roof (agent radius 2, height 5, can jump) | 27 of 27 routes found |
| Real movement | The player's own character follows those paths with `Humanoid:MoveTo` (WalkSpeed 24) | 15 of 15 reached the target |
| Bots | Positions and score before and after about 230 s of play | 7 of 7 moved more than 10 studs; score 2–2 at the end of the run (earlier runs 4–2, 3–1, 0–3) |

### Shots from inside each building (72 rays)

| Building | Hit its own wall | Left through an opening | Hit something outside |
|---|---|---|---|
| RED base | 62 | 10 | 0 |
| BLUE base | 62 | 10 | 0 |
| Relay station | 53 | 19 | 0 |
| Warehouse | 59 | 6 | 7 |
| Resort | 49 | 23 | 0 |
| House A | 59 | 9 | 4 |

The rays that leave go through doors and windows: the resort has the most glass and the pool-terrace doors. No
wall lets a shot through where there's no opening.

### Route lengths (pathfinding, from the team spawn)

Times are at the default walk speed of 16 studs/s.

| Route | Length | Walk time |
|---|---|---|
| RED spawn to RED roof (helipad) | 148 | 9.2 s |
| BLUE spawn to BLUE roof (helipad) | 159 | 9.9 s |
| RED spawn to relay roof | 640 | 40 s |
| BLUE spawn to relay roof | 624 | 39 s |
| RED spawn to warehouse mezzanine (RED's flank) | 385 | 24 s |
| BLUE spawn to resort upper floor (BLUE's flank) | 468 | 29 s |
| BLUE spawn to House A / B / D roof | 373 / 359 / 391 | 22 to 24 s |
| BLUE spawn to House C roof | 499 | 31 s |
| BLUE spawn to warehouse mezzanine (enemy flank) | 1005 | 63 s |
| RED spawn to resort upper floor (enemy flank) | 1069 | 67 s |
| RED spawn to BLUE spawn | 1024 | 64 s |

**Fairness:**
- The middle is even: 640 vs 624 studs to the relay roof, a 1 s difference.
- Each team's own flank building is close: RED's warehouse is 24 s away, BLUE's resort 29 s.
- The enemy's flank building is about 65 s away for both teams.
- BLUE's flank is 5 s longer, but it has five buildings (four houses and the resort) against RED's one warehouse
  plus the port yard. Watch whether that difference matters in 4v4.

**Pace:** spawn to spawn is long for TDM, at 64 s on foot. The relay island is 40 s from either spawn, so first
contact comes at about 30–40 s. If 4v4 feels empty, the cheapest fix is to move the spawn yards about 60 studs
forward, in front of the bases rather than behind them.

### Character walks (stairs, real physics)

| Leg | Result | Time |
|---|---|---|
| RED spawn to RED roof | reached | 24.6 s |
| BLUE spawn to BLUE roof | reached | 25.6 s |
| RED spawn to warehouse mezzanine | reached | 56.9 s |
| Resort lobby to upper floor to roof | reached | 10.6 s + 14.9 s |
| House A / B / C / D, ground to upper floor | reached | 6.9 / 7.0 / 7.8 / 7.5 s |
| House A / B / C / D, upper floor to roof | reached | 6.6 / 7.1 / 6.9 / 7.2 s |
| Relay upper floor to roof | reached | 8.3 s |

These times include the test's own waits (up to 4 s whenever a waypoint is slow), so use the pathfinding table for
route times.

## Problems found and fixed during the playtest

1. **The house roof ladders couldn't be used.** Each house reached its roof by a ladder (TrussPart) through a 4 x
   4 hatch, fenced by rails on both open sides. Neither pathfinding nor a real character could get out at the top.
   A bigger hatch didn't help either. **Fix:** every house has a real roof stair (6 wide, 37°), landing 4.5 studs
   from the back parapet.
2. **The houses rose on every rebuild.** House floors came from a live terrain raycast, and each build's
   foundation raised the terrain, so floors went 12, then 14, then 18. **Fix:** the town floor is fixed at Y 12, as
   in the heightmap. The resort (10) and the warehouse (6) already used fixed heights.
3. **The house ground stairs only worked in one house in four.** They were identical in every house, but the
   navmesh path hugged the ramp's room-side edge, and the climber's shoulders hit the upper floor. The landing was
   2.5 studs from the wall, and the only way to the upper door was a 3.5-stud strip. Which houses worked depended
   on how each house fell on the 4-stud navmesh grid. **Fix:**
   - The stair is now 10 wide, in a stairwell that matches it.
   - It lands 4.5 studs from the wall.
   - It has one rail, on the room side.
   - The upper partition door moved to the back, beside the landing.
   - House D now faces +Z, like the other three.
4. **Interiors were overexposed in play.** Warm lamps at brightness 1.6 overlapped and turned grey concrete into
   flat cream. **Fix:** brightness 0.55, with range 15% shorter. Rooms now read as concrete with depth.
5. **A seam in the sea.** The open-ocean ring had a floor at Y -20, while the island grid's sea floor at its edge
   is at -38, so a lighter strip showed through the water. **Fix:** the ring floor is now level with the grid edge.
6. **Water tuning.** Following the owner's note on Ashwater's flat water, the sea is real Terrain water: colour
   28,112,138, transparency 0.3, reflectance 0.55, wave size 0.12, under the map's hazy Atmosphere. In play it
   reads as blue-teal water with waves around the bridge piers (`play_channel_bridge.jpg`).
   * **Caveat:** Edit-mode captures from far away draw the channels dark grey. Judge the water in play.

## Counts

| | Count |
|---|---|
| Parts in the arena (all BaseParts: shells, stairs, cover boxes, dressing) | 1,782 |
| Lights | 105 |
| Spawn points | 16 (8 per team) |
| Enterable buildings | RED base, BLUE base, relay station, warehouse, resort, 4 houses (9), plus 3 tunnels |
| Kit triangles (26 GLB modules, `assets/kit/emberisle/kit_report.json`) | 48,580 in total, not in the place yet |
| Terrain | 1200 x 800 grid at 4 studs (96 chunks), plus a 1000-stud ocean ring |

### Largest kit modules

| Module | Triangles |
|---|---|
| harbor_crane | 5,418 |
| patrol_boat | 4,618 |
| tunnel_portal | 4,610 |
| armored_truck | 4,471 |
| town_house | 3,386 |

## Prop colliders (2026-12-10 and 2026-12-11)

Every kit prop a player can reach blocks players. 18 props get invisible box colliders from
`tools/emberisle/colliders.json`, fitted and scored against the kit GLBs by `tools/emberisle/collider_fit.mjs`.
Cover props collide with their own mesh.

| Test | Result | Build tested |
|---|---|---|
| Props (`--props`): walk into 17 props, pass through a portal and under both swing bars, stand on 5 props | 25 of 25 | Place version 225 |
| Full playtest | 27 of 27 routes, 14 of 14 walks, 7 of 7 bots | One step before version 225 (the freight lift was still a cage, not one solid block) |
| Interior playtest | 13 of 13 routes, 6 of 6 walks, 7 of 7 bots | The same |
| Collider gate (`collider_fit.mjs --all`, no Studio) | 18 of 18 props | `colliders.json` of 2026-12-11 |

**Changed on 2026-12-11, not in the place yet.** Studio was closed, so two props were refitted and scored against
their GLBs only. Place version 225 still has their older boxes. The other 16 props are unchanged.

| Prop | Problem | Now | Hover area before → after (square studs) |
|---|---|---|---|
| Patrol boat | The deck collider sat about 1 stud above the deck, level with the rails | Deck collider level with the deck; nine hand-made boxes for the rails and the foredeck fitting (22 boxes) | 440 of 638 → 102 of 744, mostly rail tops |
| Summit pylon | Boxes for things on the deck lifted players off it | Sloped deck fitted from the mesh as 11 tilted boxes (24 boxes) | 288 of 694 → 30 of 581 |

The full playtest's shot check reports 2 `invisibleHits` at the Resort. Both are the base colliders of the two
resort palms, so they are expected.

## Not done yet

- **Boat and pylon colliders in Studio.** Rebuild (`node tools/emberisle/build_emberisle.mjs`), then rerun
  `--props`. The pylon walk-into check picks a collider by index, and the pylon's boxes are in a new order, so
  check that it still walks into the structure on the deck.
- **Shots through see-through colliders.** Roblox ignores CanQuery = false on a part that collides, so the
  builder tags the `see` colliders `ShotThrough` (chain fence, pylon frame, boat rails). The weapon and bot
  raycasts in `src` exclude that tag. After a rebuild: fire through the chain fence, and check that a bot spots a
  player through it.
- **Playtests on the final build.** The full and interior playtests haven't been rerun since the freight lift
  became a solid block.
- **Cover props.** No walk-into test yet for props that collide with their own mesh (barriers, containers,
  trucks, boulders).
- **Collider tops in Studio.** The hover figures compare box tops with the GLBs. They haven't been compared with
  the imported meshes in the place.
- **Kit import.** Done on 2026-12-09 through Open Cloud (see the README). This playtest ran before it, with
  same-size Studio boxes for cover props and bare part shells for buildings.
- **Wider tests.** A two-client test, a full 4v4 (spawn exits, whether the relay is worth holding) and a check on a
  real phone.
- **Config in the place.** "EmberIsle" was added to the place's `Config.Arenas.Rotation` in Studio only, and the
  place was not saved. The repo's `src/shared/Config.luau` already lists it (that line went in with Ashwater's
  commit 2519bfd). A Rojo sync or `tools/studio/sync.mjs` brings it into the place.

## Screenshots (`playtest/`)

| File | What |
|---|---|
| `play_channel_bridge.jpg` | In play: the west channel under the bridge piers, the relay island beyond |
| `play_red_base.jpg` | In play: the RED base from its yard |
| `play_red_base_stairs.jpg` | In play: inside the RED base, a stair and the stairwell |
| `play_red_base_upper.jpg` | In play: the RED base upper floor, rooms and doorways |
| `play_town.jpg` | In play: a town house from the street, a bot by the door |
| `edit_overview.jpg` | Edit: the whole island from the spectator camera (RED left, BLUE right, relay centre, volcano north) |
| `edit_red_base.jpg` | Edit: the RED base roof with the helipad, flag and beacon |
| `edit_town.jpg` | Edit: the four town houses with their roof stairwells |

## Rerun

```
node tools/emberisle/write_terrain.mjs --clear        # terrain, water and ocean ring (--ocean-only for just the ring)
node tools/emberisle/build_emberisle.mjs              # arena into ServerStorage.CrosswireArenas.EmberIsle
node tools/emberisle/playtest_emberisle.mjs           # full suite, writes playtest/report.json
node tools/emberisle/playtest_emberisle.mjs --walks-only --walks houseA_floor:houseA_upper   # one leg
node tools/emberisle/playtest_emberisle.mjs --props   # prop colliders and swing bars, writes playtest/report_props.json
node tools/emberisle/collider_fit.mjs --all           # score every prop's colliders against its GLB (no Studio)
node tools/emberisle/collider_fit.mjs patrol_boat --auto --write   # refit one prop
```
