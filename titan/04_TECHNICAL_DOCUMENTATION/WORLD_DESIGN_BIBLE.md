# TITAN: ZERO FRONTIER — World Design Bible v1.0 (2026-12-01)

The game design document for the world. Numbers live in `05_WORLD_DATA/*.json`; this file explains intent. Where the
two disagree, the JSON wins and this file is fixed. District-by-district facts (bounds, elevations, chunks, landmark
coordinates in metres and studs) are generated into `DISTRICT_BREAKDOWN.md`.

## 1. Identity

**Pitch.** A single coastal region, the Corran Frontier: a harbour city at the head of a bay, ringed by industry,
suburbs, farmland, desert plateau and snow mountains, all reachable on foot, by car, by train, by boat and by cable
car. It is an expansion of BLACKLINE (Roblox FPS): the same weapons, movement and kits, in a world built to be
explored as well as fought over.

**Tone.** Grounded, warm, lived-in "stylized realism": beveled medium-poly architecture, clean PBR materials,
weathering, strong silhouettes, regional colour. Not grey concrete everywhere, not neon overload, not a hollow
diorama. Every district must be recognisable from a single screenshot.

**Scale (long-term target).** 8 x 8 km (64 km2), 35 districts, 79 landmarks, 318 tier-A enterable buildings as the
long-term quota (progressive: 6 in VD-01, 30 at Milestone D, 120, 220, then the rest). 16-128 players across modes.

## 2. Coordinate identity (summary of DECISIONS D-001..D-004)

- Metres, +X east, +Y north, +Z up; origin = map centre at sea level; Roblox = (x*3.57, z*3.57, -y*3.57).
- Map grid 1 km A-H x 1-8 (A1 = north-west). Build chunks 500 m, `CH_Ccc_Rrr`. Seed 20261201.
- Downtown sits at the origin on purpose: the densest, most precision-sensitive play is within 1.6 km of (0, 0).

## 3. Geography (why it is shaped this way)

| Element | Where | Logic |
|---|---|---|
| Sea + Aster Bay | South; bay inlet x -1000..1050, head at y -1580 | The city exists because of the sheltered bay. |
| Corran River | Reservoir (north) -> gorge -> Corran Heights -> Old Town -> bay NW corner | Old Town grew at the lowest bridging point; the river organises the west of the city. |
| Halden Dam + Reservoir | x -500..300, y 2300..2700; lake surface 285 m | Hydro power for the city; drowned old village on the lake bed (dive POI). |
| Varr Highlands | North-west + north rim, peaks to 1,180 m | Natural world boundary north; weather (snow) zone; long sightlines. |
| Greywood Forest + Caverns | West slopes | Moisture from the sea hits the western slopes; limestone caves below. |
| Ashfall Flats (desert) | East plateau behind a 170 m escarpment | Rain shadow of the north-east range; dust-storm weather zone. |
| Corran Fields | North-east valley | Irrigated by the Halden canal from the dam tailrace: the reason farming works next to a desert. |
| Ironworks / Harbor / Eastport / Airport | South-east flat coastal plain | Heavy industry wants flat land, the port and the railway. |
| Brackwater | Low delta west of the bay | Levee breach on the old Brackwater channel flooded it: story in the geometry. |
| Kestrel Island | South of the bay mouth | Old naval fort guarding the bay; joined by a causeway to Point Lumen. |

Transitions are gradual on purpose: suburbs -> forest edge -> highlands in the west; industry -> escarpment -> desert
in the east; farmland -> quarry -> north-east range. No two unrelated biomes touch without a reason.

## 4. Design principles (from `03_GAME_ANALYSIS/GAME_WORLD_DESIGN_LESSONS.md` and the owner directives)

1. **Density beats size.** Modes use 1-3 km2 (16-32 players) or 6-16 km2 regions (64-128); the whole 64 km2 is for
   free roam. (Lesson: Battlefield 2042's maps were admitted too big/open/flat; Warzone Urzikstan cut players and
   area.) Play areas are drawn on `TITAN_GAMEPLAY_CODE_001`.
2. **Two-tier landmarks.** Far: Titan Spire, Foundry Stacks, Halden Dam, Aster Bay Bridge, Mount Varr, Wonderpier
   wheel, STS cranes, Helix Dome. Near: clock towers, gates, water towers, signage, coloured route markers.
   Something new should catch the eye every ~30 seconds of travel.
3. **Lanes and approaches.** Every objective space has 2-3 readable lanes and at least 3 approaches, including one
   vertical (roof, stair, ladder) and, in the core, one underground (metro, drain, garage).
4. **Handcraft the important, generate the filler.** Landmarks and VD-01 are hand-authored; generic blocks are
   generated from kits + seeds; nothing is generated that the data does not describe.
5. **Graybox first, art second, measure always.** No district gets art before its blockout passes traversal,
   sightline and budget checks (VD-01 tests).
6. **Destruction is state, not physics.** Pre-built intact/damaged/broken variants owned by the server (BLACKLINE
   DestructionService). No replicated debris.
7. **No empty boxes.** A building is tier A, B, C or D (building_catalog.json). D-tier masses never stand within 60 m
   of a walkable street without an A/B/C building in front. Every A-tier room has a purpose and furniture.
8. **No traps, mobs or automated enemies** (owner rule). Interactions are player-driven.
9. **Originality.** No real-world landmark copies (images #4/#7/#25 resemble real towers: the 3D models must not),
   no recreated game maps, no brand names. East-Asian-inspired Lantern Quarter is an original composition.

## 5. Districts at a glance

35 districts (32 surface, 3 underground). Full sheet per district: `DISTRICT_BREAKDOWN.md`. Priority 1 = build first.

| Priority | Districts |
|---|---|
| 1 | D01 Central Metropolis, D03 Historical Old Town (VD-01 lives here) |
| 2 | D02 Financial, D04 Lantern Quarter, D07 Ironworks, D09 Harbor, D20 Union Central, D21 Metro, D22 Concourse Below |
| 3 | D05 Suburbs, D06 Northgate Heights, D08 Airport (P3), D11 Waterfront, D27 University, D29 Brackwater, D30 Meridian Yards, D32 Corran Heights, D33 Galleria, D34 Starlight Row |
| 4 | D12 Resort, D13 Kestrel Island, D14 Halden Village, D19 Dam, D23 Stadium, D24 Wonderpier, D25 Medical, D26 Helix, D35 NE Stack |
| 5 | D15 Highlands, D16 Greywood, D17 Corran Fields, D18 Ashfall, D28 Redcut Quarry, D31 Caverns |

## 6. Hero landmarks (design intent)

- **Titan Spire** (120, -150): 320 m, 58 m square base tapering to a slim lantern crown with a lit ring at 300 m.
  Original silhouette: square-to-cruciform taper with four vertical fins, not a round needle on a pod.
- **Aster Bay Bridge**: 2,032 m suspension bridge, 900 m main span, towers at x -425 / 475 (160 m), deck 62 m,
  maintenance catwalk under the deck, climbable tower ladders (no free-climb of cables at launch).
- **Halden Dam**: 640 m crest at 292 m, spillway chute with operable gates, inspection galleries, turbine hall.
- **Clock Hall + Old Stone Bridge**: the VD-01 heart; council chamber, archive basement, clock room, belfry.
- **Union Central Station**: stone hall + iron-and-glass shed; mainline platforms + metro below + depot.
- **Foundry Stacks, STS cranes, Wonderpier wheel, Helix Dome, Kestrel Fort, Point Lumen**: far landmarks
  marking the east, south-east, west, north-east and south edges.

## 7. Traversal and movement

Walk, run, crouch, slide, vault (<= 1.1 m), mantle, ladders, swim, dive, wade (flood zones slow movement),
drive, ride (metro, mainline, freight flatcars, cable car, funicular, boats). Vertical layers everywhere in the core:
street, podium roofs, skybridges, rooftops, underground concourse, metro. Movement features beyond BLACKLINE's
current set (vault/mantle/swim/ladder) are runtime work for the main session (`ROBLOX_INTEGRATION_GUIDE.md` s.6).

## 8. Interiors

Tier rules, floor heights, door/window/stair sizes and the no-dead-room rule: `building_catalog.json`.
Room programs: `interior_catalog.json` (49 templates). Interiors reuse one floor plate per building type; only the
furnished floors of tier-A buildings get unique dressing. Sealed floors are sealed with a visible reason
(fire doors, construction hoarding), never an invisible wall.

## 9. Underground

Levels B1 -5.5 m, B2 -11, B3 -16, B4 -24 below street. Three metro lines (Red N-S, Blue E-W deep, Green to the
harbor/airport), 15 stations, Union Plaza triple interchange under the Concourse Below mall; Grand Culvert storm
drain to the bay; Old Town brick sewer; utility loop; garages; Helix sublevel; Kestrel bunker; dam galleries; a
flooded disused metro spur to a drowned Brackwater station (dive route); Greywood Caverns with an underground river
that surfaces in the reservoir. Data: `underground_network.json`; map `TITAN_UNDERGROUND_CODE_001`.

## 10. Dynamic world

Day/night (48-minute day), weather states with regional limits (snow only in the highlands, dust only in the east),
rain wetness on materials, fog in the bay and forest hollows, moving trains/cable cars/cranes, flowing water.
Implementation: client-side weather near the camera, server time value; no heavy global effects (research s.10.8).

## 11. What Blender builds vs what Roblox runs

| Blender (visual + prep) | Roblox / Luau (runtime, main session) |
|---|---|
| Terrain tiles / heightmap, roads, bridges, buildings, interiors, props, vegetation meshes | Streaming config, chunk Folders, Atomic models, SLIM |
| Modular kits with sockets, pivots, LOD meshes, collision proxy dims | Collision Parts, collision groups, physics |
| Destruction state meshes (intact / damaged / broken) | DestructionService state machine (BLACKLINE) |
| Moving parts separated with pivots + metadata (titan_interact) | Doors, elevators, trains, cable cars, cranes, vehicles, swim/dive |
| Materials, trim sheets, texture bakes | MaterialVariants, SurfaceAppearance, lighting, weather, audio zones |
| Placement data (JSON) | Placer that clones templates, validates, streams |

## 12. Modes the world supports (proposals; mode design belongs to the main game)

Free roam/exploration; district TDM and Core objective (BLACKLINE modes on 1-3 km2 areas); large conquest across
a 6-16 km2 region; extraction routes between districts. Each play area is a set of chunks and can run as its own
reserved server so a 16-player match never streams 64 km2.
