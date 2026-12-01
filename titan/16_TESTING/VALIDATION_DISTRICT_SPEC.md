# VD-01 Clock Hall Quarter — validation district spec v1.0 (2026-12-01)

Milestone C ("technical prototype"). The owner's rule: prove scale, streaming, interiors and performance on one small
playable district before anything bigger. Data: `05_WORLD_DATA/districts/VD01_clock_hall_quarter.json` (authoritative
positions). Look target: `06_VISUAL_REFERENCES/03_DISTRICT_MAPS/TITAN_D03_VD01_OLDTOWN_AERIAL_001.png`,
`18_GAMEPLAY_PERSPECTIVES/TITAN_D03_LANE_GAMEPLAY_001.png`, `17_WEATHER/TITAN_D03_WEATHER_VARIANTS_001.png`,
`07_FLOOR_PLANS/TITAN_ROWHOUSE_SECTION_001.png`, `12_MODULAR_ASSETS/TITAN_ASSET_OLDTOWN_KIT_PRODUCTION_001.png`.

## 1. Why this district

Old Town (D03) exercises almost everything at small scale: a river (swim, quay walls, bridge), dense lanes, 3-5 storey
interiors with stairs, a landmark with a tower climb, a market hall, a metro station 16 m below, a brick sewer, rooftops,
vehicle access on Riverside Drive, and the T4_urban budget tier. It is ~1 km from the origin (3,250 studs), so precision
is tested separately with probes.

## 2. Footprint

- Bounds x -950..-550, y -850..-450 (400 x 400 m = 0.16 km2), ground 10 m. Chunks CH_C06_R08 + CH_C06_R09.
- River Corran along x ~ -910..-940 (40 m wide, water 12 -> 7 m), stone quay walls 3 m, two stair landings.
- Clock Square (-750, -618) 60 x 40 m, cobbles; Clock Hall (-750, -650) 34 x 24 m + 45 m tower.
- Old Stone Bridge (-930, -500) 70 m, three arches. River Quay Market (-850, -820) 90 x 18 m.
- Metro MS_OLD_TOWN (-750, -600) B3 (-16 m), island platform 120 m, exits on the square at (-775, -605) and (-725, -605).
- UG_OLDTOWN_DRAIN brick vault 3 x 3 m from (-700, -500) to the outfall (-905, -800); hatch from VD_B01 cellar.
- Streets: organic 55 x 40 m blocks rotated 12 degrees (LANE class 4.5 m), A3 Riverside Drive (COL) at x = -880.

## 3. Buildings (22)

| Id | Type | Pos (m) | Floors | Tier | Content |
|---|---|---|---|---|---|
| LM_CLOCK_HALL | civic hall + tower | -750, -650 | 3 + tower | A | chamber, archive basement, spiral stair to clock room, belfry balcony |
| LM_RIVER_QUAY_MARKET | market hall | -850, -820 | 1 | A | 12 stalls, cold store |
| VD_B01 Cafe Corran | rowhouse | -800, -580 | 4 | A | cafe, 2 flats, attic, cellar hatch to the sewer (hidden room) |
| VD_B02 Quayside flats | rowhouse | -760, -568 | 5 | A | shop, 3 flats, attic, roof terrace, fire escape |
| VD_B03 Corner store | rowhouse | -715, -575 | 3 | A | shop with security shutter, flat, attic |
| VD_B04 Police post | civic | -690, -622 | 2 | A | lobby, offices, holding (explorable only), breaker panel |
| VD_B05 Trattoria | restaurant | -812, -628 | 2 | A | dining, kitchen, flat above |
| VD_B06 Terrace rowhouse | rowhouse | -805, -688 | 4 | A | house + flats + roof garden |
| VD_B07-B18 | rowhouses | see JSON | 4 | B | shop + stair + roof; upper floors sealed |
| VD_B19-B22 | warehouses (west bank) | see JSON | 1 | C | exterior + roof |

Tier-A total 9 (6 buildings + hall + market + bridge). Kit: KIT_MASONRY_OLD (+ KIT_CIVIC_BRICK, KIT_COMMERCIAL_LIGHT).

## 4. Interactions to prove

Doors (hinged, double, fire), breakable glass, light switches + breaker circuit, roller shutter, drawers/fridge,
ladders, roof hatches, hidden cellar door, escalator (metro), swimming in the river, physics props (chairs), terminal
in the police post. All via the BLACKLINE Environment kit pattern (server state in attributes, Atomic models).

## 5. Budgets

T4_urban: <= 110k tris, <= 100 draw items, <= 1,200 BaseParts, <= 4 shadowed lights per 125 m cell. Whole VD-01:
<= 1.1M tris authored, place-file delta <= 12 MB.

## 6. Build steps (Blender side, this lane or a construction AI)

1. `00/01` init + env check; 2. terrain + river + quays for the two chunks; 3. street + lane ribbons; 4. kit
KIT_MASONRY_OLD (9 modules + floors/roofs) with the PoC conventions; 5. building assembler for VD_B01-B22; 6. Clock Hall,
bridge, market as hero assets; 7. interiors for tier A; 8. station + sewer; 9. interaction pivots/sockets; 10. collision
dims + LOD1/2; 11. validate (`19_validate_world.py`); 12. export GLBs + `placements_CH_C06_R08.json` /
`placements_CH_C06_R09.json`; 13. renders from the fixed camera list; 14. hand to the main session.

## 7. Studio tests (main session) — pass criteria

| Id | Test | Pass |
|---|---|---|
| S01 | Import `19_EXPORTS/poc/TITAN_Wall_4x3p2_Door.glb` + an asymmetric axis probe | wall = 14.28 x 11.42 x 0.71 studs; door opening 3.57 x 7.85 studs; orientation matches IMPORT_TURN rule; record the importer metre factor (resolves KI-002) |
| S01 result | **Done 2026-12-01** (`STUDIO_RESULTS_S01_S02.md`): size PASS 1:1, pivot bottom-centre, extras lost, root = scene name; orientation undetermined | — |
| S01b result | **Done 2026-12-01**: probe landed exactly per contract `(-x, z, y)`; root Model `TITAN_AxisProbe`; placer rule `yaw = -rad(facing_deg)` (D-017) | — |

Note: `bearing_deg` values on VD_B* rows in `VD01_clock_hall_quarter.json` are the lane-grid rotation (12), not a
facing. Under D-017 the building generator must set each building's `facing_deg` toward its street frontage.
| S02 result | **PASS 2026-12-01**: zero drift standing/aiming at 540 / 8,003 / 14,262 / 19,726 studs; scoped fast turns + vehicles deferred | — |
| S02 | Precision probes: R15 + BLACKLINE rifle scope + wall kit at PROBE_0/8K/EDGE/CORNER (536 / 8,000 / 14,244 / 19,690 studs) | no visible jitter scoped at 8,000; document behaviour at edge/corner (decides D-009 fallback) |
| S03 | Terrain size: fill one 2,048-stud square with Expanded Terrain at VD-01 relief | place-file delta and memory recorded; extrapolate x196 vs 100 MB |
| S04 | Terrain vs MeshPart ground A/B on VD-01 | memory, draw calls, frame time on low-end Android + iPhone |
| S05 | Streaming radii sweep Min 64/128/192, Target 512/768/1024 in VD-01 | no OOM in 20 min; P50 <= 33 ms low-end |
| S06 | Interior traversal: R15 walks entrance -> every tier-A room -> roof; stairs; ladders; hatches | 100 % rooms reachable; no snagging on stairs; camera does not clip at 2.7 m ceilings |
| S07 | Interaction persistence across stream-out/in (doors, lights, shutter, glass) | state restored from attributes every time |
| S08 | Metro: platform -> stair/escalator -> square; train arrival at the platform | streaming pause UI never triggers inside the station on mid devices |
| S09 | Swim in the river, climb out at quay stairs; wade test zone | swim state reliable; no fall-through |
| S10 | Budget audit (MicroProfiler + Developer Console) per cell | within T4_urban numbers |
| S11 | SLIM on the hall/rowhouse shells on a published place with Team Create | impostors appear; no z-fighting |
| S12 | Lighting A/B (Realistic vs Soft; 4 shadowed lights per 256 studs) | mobile frame time within target |
| S13 | Combat sanity: 8 players + bots on VD-01 lanes; WeaponSystem validation unchanged | no false rejects; sightlines <= 800 studs |

Results go to `16_TESTING/results/VD01_<test>_<date>.md` (written by whoever runs them; TITAN records them in
PROJECT_STATE and KNOWN_ISSUES). Milestone C completes when S01-S10 pass or have accepted mitigations.
