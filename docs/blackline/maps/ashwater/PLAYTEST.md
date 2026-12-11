# Ashwater Caldera: Studio playtest (2026-12-08)

Place: BlackLine (placeId 97244264754755), edit mode plus Play (solo with bots: `/cwmap ashwater`, `/cwsolo`).
Build: `node tools/studio/build-ashwater.mjs --graybox`, giving 1,097 shell parts and 54 lights. No kit or props
yet; see "Not done". The owner-feedback rebuild below changed the count to 1,105 parts and moved the arena to
world X -6000. Route lengths are distances, so they're unchanged.

## Owner feedback fixes (2026-12-08)

The owner's screenshot showed a white multi-storey building floating tilted in the bay, and flat teal part water.

* **Floating tilted building: `Workspace.ApartmentBuilding`.**
  * What it is: a free model that nothing in the repo uses. It has 2,568 parts and 7,701 welds, and every part
    was unanchored.
  * Where it was: in edit mode it stood level, but embedded in Floodline's plaza. Its 52 x 66 x 52 block cut
    through PlatformDeck (Y 105.6), TerraceTeal and PlazaTeal, with its base at Y 80.
  * What happened in Play: physics pushed it out of that geometry. 2.6 s in, its base was tilted about 11° and
    resting in mid-air. When Floodline unloaded, it dropped onto whatever arena sat at the origin, which was
    Ashwater's bay in the screenshot, or fell out of the world.
  * Fix, as the owner chose: all 2,568 parts anchored, PrimaryPart set to the base slab, pivot at the slab's
    bottom centre, level. Parked in `ServerStorage.Unused.ApartmentBuilding`, with a `ParkedReason` attribute,
    so it shows on no map. Place it later with `PivotTo`.
* **Unanchored parts in the arena: 0** out of 1,105 BaseParts. Every builder part is created anchored.
* **Arena moved off the origin.** The builder moves the finished model by (-6000, 0, 0), so nothing that sits
  at the world origin can show up in Ashwater again. All 12 SpawnLocations stand on their pads, at
  X -6186..-5814.
* **Water.**
  * The part water is replaced with Terrain: sand floor at Y -20..-16, water at Y -16..0.
  * A downward ray over the bay hits Water at Y 0.0.
  * Screens: `screens/water_terrain_edit.jpg` (relay island and causeways) and
    `screens/overview_terrain_water_edit.jpg` (spectator view, no building). Both were taken in edit mode with
    `ArenaLighting` applied.
  * Pitfall: with a part floor under the water, Studio kept the Water voxels but rendered only the floor. That
    is why the floor is Terrain now.
* **Less flat.** New materials and a seeded colour jitter per part, plus a lighter, lifted Atmosphere (see the
  README, "Water, materials and lighting").
* **Not re-tested in Play after this change:** swimming across the bay and climbing out on a slipway; bot routes
  through 16-stud-deep water. Emberisle-map was running its own Play tests.

Screens: `screens/shed_exterior_play.jpg`, `screens/shed_interior_play.jpg`, `screens/overview_play.jpg`,
`screens/shed_graybox_edit.jpg`.

## Result

`/cwmap ashwater` loads the arena: the HUD reads "ASHWATER CALDERA - FIRST TO 30 KILLS", Mode TDM, both teams
spawn on their piers, and bots fight across the island and causeways. There were no errors from the map in the
output. The only errors were Roblox CoreGui timeouts and DataStore access in Studio.

The Shipyard shed, the Relay bunker, the Resort hotel, both Fishery warehouses and both spawn buildings are
enterable.

## Doors, stairs and floors (PathfindingService, agent radius 2, can jump)

| Check | Result |
|---|---|
| Shed floor to west mezzanine (stair A) | reached, 99 studs |
| Shed floor to office (north mezzanine) | reached, 95 |
| Yard to east mezzanine by the exterior stair and mezzanine door | reached, 51 |
| Shed dock pit to floor (dock stair) | reached, 100 |
| Relay hall to NE room / SW room | reached, 19 / 19 |
| Relay hall to roof (exterior stair, parapet gap) | reached, 99 |
| Resort lobby to upper-floor room (lobby stair) | reached, 67 |
| Resort lobby to gallery | reached, 96 |
| Blue / red spawn building interiors | reached, 59 / 62 |
| Warehouse A / B interiors (roller door and doors) | reached, 36 / 32 |

## Ladders and roof hatches (real R15 character, Play mode)

| Ladder | Result |
|---|---|
| Shed: east mezzanine to roof hatch | on the roof after 1.4 s of climbing |
| Resort: upper floor to roof hatch | on the roof after 1.3 s |
| Relay: NE room to roof hatch | on the roof after 1.4 s |
| Warehouse A: outside ladder to roof | on the roof after 1.4 s |

**Fixed during the test:**

* With the truss centred in the 4 x 4 hatch (or offset 1 stud), the climber hung about 0.9 studs off the truss
  and caught the slab edge, stalling at Y 29 under a roof at 31. The truss is now centred on the far edge of the
  hole (offset 2), which leaves about 1.1 studs of clear hole behind the climber.
* The relay and shed climbers exited toward a parapet 0.5 and 2.5 studs away (the relay one ended up balanced on
  the parapet outside). Both ladders were flipped, so every climber now steps out toward the middle of the roof.

Pathfinding reports NoPath for the hatches because its agent is 4 studs wide. That's expected, so bots don't use
hatches; they reach the relay roof by its stair.

## Shots (server raycasts against the arena geometry)

| Ray | Result |
|---|---|
| Shed west door (z -20, y 10) | passes |
| Shed west wall (z -30, y 10) | blocked by Wall_W |
| Shed west window, upper course | passes, then stops on the office wall inside |
| Shed west wall, upper course (z -20, y 23.5) | blocked by Wall_W |
| Shed south door / sea gate | pass |
| Relay north door / window | pass |
| Relay north wall | blocked by Wall_N |
| Resort west door / window | pass |
| Invisible collidable parts in the arena | 0 |
| Lamps queryable or collidable | 0 |

## Routes (pathfinding length, walk 16 studs/s, sprint about 21)

| From, to | Studs | Walk | Sprint |
|---|---|---|---|
| Blue pad, island hall | 268 | 16.8 s | 12.7 s |
| Red pad, island hall | 264 | 16.5 s | 12.5 s |
| Blue pad, red pad | 532 | 33.3 s | 25.2 s |
| Blue pad, Shipyard shed (own side) | 304 | 19.0 s | 14.4 s |
| Red pad, Resort lobby (own side) | 296 | 18.5 s | 14.0 s |
| Red pad, Shipyard shed | 534 | 33.4 s | 25.3 s |
| Blue pad, Resort lobby | 546 | 34.1 s | 25.9 s |
| Blue pad, Fishery warehouse A | 352 | 22.0 s | 16.7 s |
| Red pad, Fishery warehouse A | 412 | 25.8 s | 19.5 s |
| Red pad, North Road mid | 394 | 24.7 s | 18.7 s |
| Blue pad, North Road mid (before the yard ramp) | 889 | 55.6 s | 42.1 s |
| Blue pad, North Road mid (with the yard ramp) | 632 | 39.5 s | 30.0 s |

* The island, the contested centre, is even: 268 vs 264. Each side's big building is about 300 studs from its
  own pad and about 540 from the enemy pad.
* The Fishery leans blue and the North Road leans red, so each team has a near flank.
* **Fixed:** blue's only way up to the road was the far-west ramp. I added `YardRoadRamp` at x -230 (the
  counterpart of red's footpath at x 230), which cuts blue's trip to mid-road from 889 to 632 studs. Island
  times were re-measured afterwards and are unchanged (268 / 264).

## Spawn exits

Both spawn pads sit on open pier decks with the spawn building between the pad and the shore. Exits run along
the pier to the shore and to the SW or NE causeway. Neither spawn pad can be seen from the island; the spawn
buildings and the shore heads block the line. The pads are point reflections of each other, so the exits match.

## Bots

* 7 bots for 60 s: paths of 80–665 studs each. Bots used the causeways, the relay hall and the relay roof
  stair. A few waded through the shallow bay (it was 4 studs deep then; it's 16-deep Terrain water now, so they swim).
* Two bots stood still for 36–39 s next to the relay's cover barriers, at both diagonal causeway landings. Both
  positions sit right behind a barrier, which matches BotSystem's Ambush/Cover behaviour. Neither is boxed in, so
  this doesn't look like a geometry trap, but watch for it in the 4v4.

## Fixed in passing

* **Random props under water.** PropSystem stood crates on the bay floor, under the water at Y -4. The bay floor
  then lived in a `Bounds` folder, which PropSystem excludes; the floor is Terrain now, and `Bounds` keeps an
  invisible marker part for the map's extent. After the change, 13 of 13 props landed on land.
* **Interior lighting.** The interiors were black, so I added 54 ceiling lamps: neon panels with a PointLight
  each (range 22, brightness 0.7, no shadows), with no collision and no query.

## Mobile budget

| Item | Count |
|---|---|
| Arena parts | 1,105 |
| PointLights | 54 |
| Kit modules, one of each | 5,264 tris |
| Props as placed (36 instances, once imported) | about 65,400 tris |
| Prop textures | 10 x 1024 px |

The skinned part and triangle count still needs adding after the kit import. Phone performance is not tested
yet.

## Water re-test in Play (2026-12-09)

This was a solo Play test (`/cwmap ashwater`, `/cwsolo`, 7 bots) on the place saved as v193, which hasn't been synced
with the repo. Nothing was saved. Screenshots are the `screens/water_retest_*.jpg` files.

* **Swimming: pass.** The bay holds 16 studs of water (sand at Y -16, surface at Y 0). A player in open water stays
  Swimming at about Y -3 and keeps full health. Next to quay parts the water surface dips to about Y -1.
* **Slipways: 4 of 7 work, and none is reliable.** Each slipway is a 12 × 12 wedge rising from Y -4 to Y 6. In the
  table, "dir" is the way the ramp climbs out of the water (layout axes: +X east, +Z south).

  | Slipway (layout foot, dir) | Result | Cause |
  |---|---|---|
  | Shipyard (-150,20), -X | 0 of 4 | ShipyardYard.QuayEdge leaves a step of about 2.1 studs at the top, and the player sticks at the waterline |
  | Relay south (-30,60), -Z | 2 of 3 | sticks at the waterline |
  | Relay north (30,-60), +Z | 2 of 4 | sticks at the waterline |
  | Fishery (120,150), +Z | 2 of 3 | step of about 1.7 studs at the top |
  | Boardwalk (190,40), +X | 1 of 3 | step of about 1.7 studs at the top |
  | Blue shore (-138,100), -X | 0 of 2 | **SWCauseway deck (Y 4..6) covers the top half of the ramp** |
  | Red shore (138,-100), +X | 0 of 2 | **NECauseway deck covers the top half of the ramp** |

  "Sticks at the waterline" means the character stays Swimming at about Y 0.5 on the underwater part of the ramp and
  never switches to Running. The ramp is steep (10 up over 12 across, about 40°), its bottom 6 studs are under
  water, and the water dips next to the parts.
  Fix ideas, not done yet: move the two shore slipways out from under the causeways; shift the shipyard, fishery and
  boardwalk slipways 2 studs outward so their tops land flush, like the relay slipways; make all slipways gentler
  (about 10 up over 20 across) or add a short exit-water assist.
* **Bots:** in 60 s of normal play no bot went into the water. Two bots dropped into the water by hand behaved
  differently:
  * One jump-climbed the 6-stud shipyard quay wall within about 15 s.
  * One sat Swimming against the relay's west quay wall (no slipway there) for 40+ s, and got out after about
    1-1.5 min.
  
  A code read of `BotSystem` found these water risks (none seen in this test):
  * Sniper overwatch can pick the islet at layout (-100,110), which can't be climbed from the water.
  * The fallback that walks a bot straight at its goal ignores water.
  * The 3rd-strike unstuck (`holdPoint`) only works in Core mode, and Ashwater is a TDM map.
  * A bot in deep water freezes during combat.
  
  These are notes for whoever owns BotSystem. I didn't fix them here.
* **Encounter chambers:** not checked live. The Studio place has no `AshwaterEncounters` module yet (it isn't
  synced), so no chambers were built. A static check of the coordinates in `ENCOUNTERS.md` found no chamber on a
  slipway, a spawn pier or a through swim route. The Greenhouse and Terrace chambers fill dead-end water near the dry
  dock. Check again in Play after a sync.
* **Console:** no Ashwater errors. The only messages were DataStore access being off in Studio, a timeout in
  Roblox's own chat CorePackages, and one missing asset (rbxassetid://81504106).

## Slipway re-test after the fix (2026-12-10)

I rebuilt Ashwater from commit 0a02f1d with `build-ashwater.mjs --no-water`, so Terrain wasn't touched. The base was
place v208. The main session saved the rebuild as v209. Then I ran a solo Play test: 4 tries per slipway, with a jump on try 4 only.
Screenshots are the `screens/slip_retest_*.jpg` files.

* **26 of 28 tries passed**, most in 2.5-3.3 s:
  * Shipyard, relay south, boardwalk, blue shore and red shore: 4 of 4.
  * Relay north and fishery: 3 of 4.
  * Every try with a jump passed.
* **Both misses failed the same way.** The character got about 7 studs up the ramp, to where the ramp meets the
  water surface, then stayed Swimming (FloorMaterial Air) and never switched to Running. The same start, repeated,
  failed about 1 time in 2. That makes it intermittent, not blocked geometry. Possible fixes, not done: a stepped toe
  at the waterline, or nudging the character from Swimming to Running when it touches a Slipway.
* **Encounter chambers, checked live.** There are 171 parts in 3 clusters:
  * west: AshIsland, Greenhouse, Terrace;
  * east-south: Hollow, Hall;
  * east-north: Roost.
  
  All of them sit in the outer bay, at layout |X| 259-440. The nearest chamber part is 110 studs from any slipway,
  66.8 studs from a spawn pier and 75 studs from a spawn point. No chamber sits on the water between slipways.
* **Console:** no errors from Ashwater. One prop-placement note: 3 of 5 furniture pieces were placed.

## Slipways after the SwimController ground fix (2026-12-10)

The main session changed `SwimController`: when your head is above water and walkable ground is under your feet
(a ray down from the root that hits a surface with normal Y >= 0.6), the surface float switches off and the Humanoid
walks. I re-tested in solo Play on place v210 with the map unchanged, and nothing was saved. Screenshots are the
`screens/slip_retest2_*.jpg` files.

* **Slipways: 42 of 42 tries passed, with no jumping, 6 of 6 on each slipway.** That includes the two starts that
  stuck before (relay north 5 studs out on the centre line; fishery 4 studs out and 2 to the side). Most exits took
  1.9-2.2 s. Two blue-shore tries took 3.5 s.
* **Open-water float: pass.** With no input, the head is held between +0.27 and +0.54 above the surface (average
  0.40), the state stays Swimming, and the character never touches the bay floor.
* **UP climb-out onto a plain quay wall: fails, 0 of 5** (tested on the relay's west face, top Y 6). This is a
  separate swim bug, not caused by the ground fix, and it's reported to the main session:
  * From 4 studs out nothing happens, because the climb only looks 3 studs ahead (LedgeReach 3).
  * From 2 studs out the lift fires, but the Humanoid switches to GettingUp as the lift ends, and the upward speed
    collapses. The body peaks about 3 studs short of the quay top and falls back in.

  Slipways don't need it.
* **Console:** no errors from SwimController.

**Climb-out re-test after the vault rewrite (2026-12-10).** The main session replaced the climb with a scripted
0.5 s vault and raised LedgeReach to 4.5. Screenshots are the `screens/climb_retest_*.jpg` files.

* Relay west face, 2 studs out: 5 of 5. From 4 studs out: 5 of 5. Each landed about 0.56 s after Space, 1.5 studs
  onto the quay, with no fall-backs.
* Relay north slipway: 4 of 4 (regression check).
* **Open-water float at (-6100,-3,-100): 0 of 2, caused by a seam in the bay water.**
  * The water writer filled the bay in 64-stud blocks starting at the bay edge, so the cuts fell mid-voxel.
  * The strip of top-layer voxels at z -100..-96 had 0.5 occupancy, which put the surface at about Y -2 there.
  * The float followed that lower surface, so the head sat at about -1.2.
  * 8 studs away the float held +0.39, as designed.
  * Fixed in `AshwaterBuilder.luau` (17cafae): the cuts are now on the voxel grid.
  * Rewritten in Studio with `build-ashwater.mjs --water` on 2026-12-10. In the inner bay's top water layer, partial
    voxels went from 3,732 (0.5-occupancy strips every 64 studs) to 0. The arena model was unchanged (1,106 parts).
  * Float after the rewrite: 4 of 4 spots, including the old seam. The head is held at +0.25..+0.55 (average about
    0.40) and the state stays Swimming. Relay north slipway: 2 of 2. The main session saved it as place v219.
    Screenshot: `screens/water_fix_seam.jpg`.

## Two-client test: steps for the owner

The Studio MCP can only start single-player Play, so these steps need someone at Studio:
1. Test tab > Clients and Servers > 2 players > Start.
2. In the Server window's command bar:
   * `game.ServerStorage.CrosswireDev:Invoke("/cwmap ashwater")`
   * then `game.ServerStorage.CrosswireDev:Invoke("/cwduo")`
3. In all three windows, run this line. Each should print `ashwater` and the same phase, scores and match index:
   `local s=game.ReplicatedStorage.CrosswireState print(s:GetAttribute("ArenaId"), s:GetAttribute("Phase"), s:GetAttribute("ScoreTeal"), s:GetAttribute("ScoreAmber"), s:GetAttribute("MatchIndex"))`
4. Swim with both players. Exit by the relay south slipway (foot (-6030,-4,68)) and the relay north slipway (foot
   (-5970,-4,-68)), and note any try that sticks.
5. Run `Invoke("/cwscore teal")` on the server and check that both HUDs match.
6. Save a screenshot as `screens/water_retest_2clients.jpg`, then press Stop.

## Not done

* **Kit and prop import.** The Studio importer needs screen control, and the access request timed out twice. The
  map currently plays as a graybox. Steps: `README.md` > "Import the kit and props". It's two files, then
  `node tools/studio/build-ashwater.mjs --templates` and a rebuild.
* **Two-client test and full 4v4.** The MCP can't start Clients and Servers; see "Two-client test: steps for the owner".
* **Real phone.**
* ~~Swim climb-out onto quay walls~~ fixed by the main session's vault rewrite: 10 of 10 (see "Climb-out re-test
  after the vault rewrite"). The slipways all work (42 of 42 after the ground fix).
* **Slipway exit markers (955a4b5).** Each slipway top now has an amber band, two posts with neon caps and one
  light: +35 parts and +7 lights, 1,141 BaseParts in total. Rebuilt in Studio on 2026-12-10 with `--no-water` and
  saved as place v225. Not walk-tested in Play yet. From the builder code the posts shouldn't block the exit:
  the ramp is 12 wide (edge at ±6), the posts are centred at ±6.6 and 0.6 wide (inner face at ±6.3), and they
  stand 0.6 studs inland of the ramp top. The band and caps don't collide.
* **Publish.** The slipway rebuild (v209) and the water fix (v219) are saved. v160 was the
  last version published with Ashwater; the vote-card fix and thumbnail (v161) and
  everything after are saved but not published. Publish with File > Publish to Roblox once no other session has
  unsaved edits open. To rebuild Ashwater, run `node tools/studio/build-ashwater.mjs` in any session (`--no-water`
  leaves Terrain alone).
