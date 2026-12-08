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

## Not done

* **Kit and prop import.** The Studio importer needs screen control, and the access request timed out twice. The
  map currently plays as a graybox. Steps: `README.md` > "Import the kit and props". It's two files, then
  `node tools/studio/build-ashwater.mjs --templates` and a rebuild.
* **Two-client test and full 4v4.**
* **Real phone.**
* **Play re-test after the water change** (swim, slipway exits, bots in deep water).
* **Not saved.** The place was not saved; that also covers the parked ApartmentBuilding. Ashwater is in the open Studio's `ServerStorage.CrosswireArenas`;
  rerun `node tools/studio/build-ashwater.mjs` in any session to rebuild it.
