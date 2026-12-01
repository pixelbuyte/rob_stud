# TITAN district breakdown (generated)

Generated 2026-12-01 14:57 by `05_WORLD_DATA/tools/gen_docs.py` from `district_manifest.json`, `derived/district_stats.json`, `world_chunks.json`, `underground_network.json`, `transportation_network.json`. Do not edit by hand. Coordinates: metres (x east, y north, z up); studs = Roblox (X, Y, Z) with Z = -north.

## D01 Central Metropolis  (D01_CENTRAL)

- **Theme:** downtown core. **Layer:** surface. **Density:** urban_core. **Biome:** urban.
- **Bounds (m):** x -400..400, y -700..400
- **Area:** 0.88 km2 (100.0 % land). **Elevation:** mean 19.8 m, range 15.9..23.8 m (base 18 m, flatten 0.95).
- **Map grid:** D4, D5, E4, E5. **Adjacent:** D02, D03, D04, D06, D27, D34.
- **Chunks (6):** CH_C07_R07, CH_C08_R07, CH_C07_R08, CH_C08_R08, CH_C07_R09, CH_C08_R09
- **Architecture:** Late-modern glass and stone towers on a 120 m block grid, podium retail, plazas, skybridges Heights 30-320 m.
- **Silhouette:** Titan Spire (320 m) needle with a lit crown, stepped towers around Union Plaza
- **Materials:** MAT_GLASS_CURTAIN_BLUE, MAT_STONE_PALE, MAT_STEEL_BRUSHED
- **Palette:** #2E3A46 #8FA3B5 #D9D2C5 #C89B5C #F2EEE6
- **Atmosphere / sound:** Busy, reflective, warm stone at street level, cool glass above
- **Gameplay:** landmark hub, vertical combat, rooftop traversal, metro interchange. Union Plaza is the world's social hub; rooftops linked by skybridges; underground mall below.
- **Building quotas:** A_enterable 20, B_partial 30, C_roof_only 20, D_backdrop 40
- **Build priority:** 1 (first milestone D)
- **Metro:** Union Plaza (interchange) ['M1', 'M2', 'M3'] at [0, -150] level B3+B4
- **Roads touching:** A1, A2

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_TITAN_SPIRE Titan Spire | 120, -150, 18 | (428, 64, 536) | 58, 58, 320 | 0 | B | Lobby, sky lobby at 160 m, observation deck at 300 m reachable by express elevator; other floors sealed. |
| LM_UNION_PLAZA Union Plaza | 0, -250, 18 | (0, 64, 892) | 160, 110, 0 | 0 | A | Fountains, metro entrances x4, skylights of the Concourse Below atrium. |
| LM_SKYBRIDGE_LOOP Skybridge Loop | 0, 0, 58 | (0, 207, 0) | 420, 300, 4 | 0 | A | Six skybridges at 40 m connecting podium roofs around Union Plaza. |

- **Images:** `06_VISUAL_REFERENCES/03_DISTRICT_MAPS/TITAN_D01_DOWNTOWN_AERIAL_001.png`, `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D01_STREET_GAMEPLAY_001.png`

## D02 Financial District  (D02_FINANCIAL)

- **Theme:** banking towers. **Layer:** surface. **Density:** urban_core. **Biome:** urban.
- **Bounds (m):** x 400..1100, y -300..500
- **Area:** 0.56 km2 (100.0 % land). **Elevation:** mean 25.5 m, range 21.5..29.7 m (base 24 m, flatten 0.95).
- **Map grid:** E4, E5, F4, F5. **Adjacent:** D01, D06, D25, D30, D34, D35.
- **Chunks (6):** CH_C08_R07, CH_C09_R07, CH_C10_R07, CH_C08_R08, CH_C09_R08, CH_C10_R08
- **Architecture:** Dark glass towers, granite bases, columned bank halls, corporate atriums Heights 40-240 m.
- **Silhouette:** Meridian Twin Towers joined by a sky lobby bridge at 150 m
- **Materials:** MAT_GLASS_CURTAIN_DARK, MAT_GRANITE_DARK, MAT_BRONZE
- **Palette:** #1F2428 #4A5560 #B08D57 #E6E1D8
- **Atmosphere / sound:** Clean, cold, formal; few trees, many reflections
- **Gameplay:** tall sightlines, atrium interiors, underground parking. Bank vault interior (no loot traps).
- **Building quotas:** A_enterable 10, B_partial 20, C_roof_only 15, D_backdrop 25
- **Build priority:** 2 (first milestone F)
- **Metro:** Financial District ['M2'] at [750, 100] level B4
- **Roads touching:** A1, A2, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_MERIDIAN_TWINS Meridian Twin Towers | 760, 150, 24 | (2,713, 86, -536) | 110, 46, 240 | 0 | B | Two 46x46 m towers 64 m apart, sky lobby bridge at 150 m. |
| LM_EXCHANGE_HALL Frontier Exchange Hall | 600, -150, 24 | (2,142, 86, 536) | 70, 50, 28 | 0 | A |  |

## D03 Historical Old Town  (D03_OLD_TOWN)

- **Theme:** old riverside town. **Layer:** surface. **Density:** urban. **Biome:** urban.
- **Bounds (m):** x -1150..-400, y -1100..-200
- **Area:** 0.72 km2 (94.4 % land). **Elevation:** mean 16.2 m, range 0.4..41.7 m (base 10 m, flatten 0.85).
- **Map grid:** C5, C6, D5, D6. **Adjacent:** D01, D04, D11, D27.
- **Chunks (9):** CH_C05_R08, CH_C06_R08, CH_C07_R08, CH_C05_R09, CH_C06_R09, CH_C07_R09, CH_C05_R10, CH_C06_R10, CH_C07_R10
- **Architecture:** 3-5 storey masonry rowhouses, arcades, slate and clay roofs, cobbled lanes, stone quays Heights 9-45 m.
- **Silhouette:** Clock Hall tower (45 m) and the three-arch Old Stone Bridge over the Corran
- **Materials:** MAT_BRICK_OCHRE, MAT_PLASTER_CREAM, MAT_SLATE_ROOF, MAT_COBBLE
- **Palette:** #B5653A #E3CFA3 #5C6670 #7A8C5A #3D3A36
- **Atmosphere / sound:** Warm lamplight, narrow lanes, river mist at dawn
- **Gameplay:** close-quarters lanes, dense enterable interiors, validation district. VALIDATION DISTRICT VD-01 sits here (16_TESTING/VALIDATION_DISTRICT_SPEC.md).
- **Building quotas:** A_enterable 28, B_partial 20, C_roof_only 10, D_backdrop 0
- **Build priority:** 1 (first milestone C)
- **Metro:** Old Town ['M3'] at [-750, -600] level B3
- **Roads touching:** A2, A3, H1, H6, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_CLOCK_HALL Clock Hall | -750, -650, 10 | (-2,678, 36, 2,320) | 34, 24, 45 | 0 | A | Council chamber, archive basement, stair to the clock room and belfry balcony. |
| LM_OLD_STONE_BRIDGE Old Stone Bridge | -930, -500, 10 | (-3,320, 36, 1,785) | 12, 70, 14 | 90 | A | Three masonry arches over the Corran. |
| LM_RIVER_QUAY_MARKET River Quay Market | -850, -820, 8 | (-3,034, 29, 2,927) | 90, 18, 7 | 0 | A |  |

- **Images:** `06_VISUAL_REFERENCES/03_DISTRICT_MAPS/TITAN_D03_VD01_OLDTOWN_AERIAL_001.png`, `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D03_LANE_GAMEPLAY_001.png`, `06_VISUAL_REFERENCES/17_WEATHER/TITAN_D03_WEATHER_VARIANTS_001.png`

## D04 Lantern Quarter  (D04_LANTERN)

- **Theme:** East-Asian-inspired commercial quarter (original). **Layer:** surface. **Density:** urban. **Biome:** urban.
- **Bounds (m):** x -400..400, y -1100..-700
- **Area:** 0.32 km2 (100.0 % land). **Elevation:** mean 12.7 m, range 10.5..14.6 m (base 12 m, flatten 0.95).
- **Map grid:** D5, D6, E5, E6. **Adjacent:** D01, D03, D11, D34.
- **Chunks (4):** CH_C07_R09, CH_C08_R09, CH_C07_R10, CH_C08_R10
- **Architecture:** 2-6 storey shophouses with arcades, layered signage, rooftop gardens, covered market lanes, a ceremonial gate; original designs, no real-world landmark copies Heights 8-30 m.
- **Silhouette:** Lantern Gate and the stepped roofs of the Night Market hall
- **Materials:** MAT_PLASTER_RED, MAT_TIMBER_LACQUER, MAT_TILE_ROOF_GREEN, MAT_PAPER_LANTERN
- **Palette:** #A8322D #E0B04A #2F5D50 #F4E6C8 #1E1A18
- **Atmosphere / sound:** Dense, lantern-lit at night, steam and rain glow
- **Gameplay:** market lanes, rooftop hopping, night ambience. Signage light is warm, not neon overload.
- **Building quotas:** A_enterable 24, B_partial 16, C_roof_only 6, D_backdrop 0
- **Build priority:** 2 (first milestone G)
- **Metro:** Lantern Quarter ['M1'] at [0, -900] level B3
- **Roads touching:** A1, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_LANTERN_GATE Lantern Gate | 0, -705, 12 | (0, 43, 2,517) | 24, 6, 16 | 180 | C |  |
| LM_NIGHT_MARKET Night Market Hall | -150, -900, 12 | (-536, 43, 3,213) | 80, 40, 14 | 0 | A |  |

- **Images:** `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D04_NIGHT_MARKET_RAIN_001.png`

## D05 Residential Suburbs  (D05_SUBURBS)

- **Theme:** suburban neighbourhoods. **Layer:** surface. **Density:** suburban. **Biome:** suburban.
- **Bounds (m):** x -3600..-2000, y -1000..800; x -2000..-1300, y 100..800
- **Area:** 3.37 km2 (100.0 % land). **Elevation:** mean 49.3 m, range 18.2..106.7 m (base 25 m, flatten 0.6).
- **Map grid:** A4, A5, B4, B5, C4. **Adjacent:** D16, D23, D24, D33.
- **Chunks (20):** CH_C00_R06, CH_C01_R06, CH_C02_R06, CH_C03_R06, CH_C04_R06, CH_C05_R06, CH_C00_R07, CH_C01_R07, CH_C02_R07, CH_C03_R07, CH_C04_R07, CH_C05_R07, CH_C00_R08, CH_C01_R08, CH_C02_R08, CH_C03_R08, CH_C00_R09, CH_C01_R09, CH_C02_R09, CH_C03_R09
- **Architecture:** Detached 1-2 storey houses with garages and yards on curving streets, a school, strip mall, courts Heights 4-12 m.
- **Silhouette:** Water tower and Westgate School gym
- **Materials:** MAT_SIDING_PAINTED, MAT_BRICK_RED, MAT_ASPHALT_SHINGLE
- **Palette:** #C9B79C #7D8F69 #A65E46 #E8E4DA #4F6D7A
- **Atmosphere / sound:** Quiet, leafy, sprinklers, dogs barking
- **Gameplay:** house-to-house, backyard flanks, vehicle chases on loops. 
- **Building quotas:** A_enterable 30, B_partial 40, C_roof_only 10, D_backdrop 0
- **Build priority:** 3 (first milestone G)
- **Roads touching:** A14, A4, A6, H1, H5, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_WESTGATE_SCHOOL Westgate School | -2600, 300, 30 | (-9,282, 107, -1,071) | 90, 60, 12 | 0 | A |  |
| LM_WATER_TOWER_WEST Westgate Water Tower | -3100, 500, 44 | (-11,067, 157, -1,785) | 14, 14, 42 | 0 | C |  |
| LM_COMMUNITY_CENTER Westgate Community Center | -2400, -300, 20 | (-8,568, 71, 1,071) | 50, 40, 10 | 0 | A |  |

## D06 Northgate Heights  (D06_HIGHRISE)

- **Theme:** high-rise apartment district. **Layer:** surface. **Density:** urban. **Biome:** urban.
- **Bounds (m):** x -400..400, y 400..1000
- **Area:** 0.48 km2 (100.0 % land). **Elevation:** mean 35.3 m, range 28.4..40.4 m (base 32 m, flatten 0.9).
- **Map grid:** D4, E4. **Adjacent:** D01, D02, D20, D27, D30.
- **Chunks (4):** CH_C07_R06, CH_C08_R06, CH_C07_R07, CH_C08_R07
- **Architecture:** Concrete and brick slab towers (12-30 floors) around courtyards, balconies, basketball courts Heights 36-100 m.
- **Silhouette:** Five courtyard towers with rooftop water tanks
- **Materials:** MAT_CONCRETE_PAINTED, MAT_BRICK_BROWN, MAT_METAL_RAILING
- **Palette:** #8A8F94 #B98A64 #D8D3C8 #3E6B7E
- **Atmosphere / sound:** Laundry lines, echoing courtyards, stairwell lights
- **Gameplay:** stairwell climbs, balcony sightlines, elevator interactions. 
- **Building quotas:** A_enterable 8, B_partial 12, C_roof_only 10, D_backdrop 10
- **Build priority:** 3 (first milestone G)
- **Metro:** Northgate Heights ['M1'] at [0, 700] level B3
- **Roads touching:** A1, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_HEIGHTS_COURTS Northgate Courts | 0, 700, 32 | (0, 114, -2,499) | 220, 160, 100 | 0 | A | Five 30-floor towers, two fully enterable stair cores per tower, sports courts in the courtyard. |

## D07 Ironworks Industrial Zone  (D07_IRONWORKS)

- **Theme:** heavy industry. **Layer:** surface. **Density:** industrial. **Biome:** industrial.
- **Bounds (m):** x 1100..1700, y -1650..-300; x 1700..3200, y -2000..-300
- **Area:** 3.39 km2 (100.0 % land). **Elevation:** mean 16.8 m, range 6.1..61.0 m (base 8 m, flatten 0.9).
- **Map grid:** F5, F6, G5, G6, H5, H6. **Adjacent:** D08, D09, D10, D18, D25, D26, D34.
- **Chunks (20):** CH_C10_R08, CH_C11_R08, CH_C12_R08, CH_C13_R08, CH_C14_R08, CH_C10_R09, CH_C11_R09, CH_C12_R09, CH_C13_R09, CH_C14_R09, CH_C10_R10, CH_C11_R10, CH_C12_R10, CH_C13_R10, CH_C14_R10, CH_C10_R11, CH_C11_R11, CH_C12_R11, CH_C13_R11, CH_C14_R11
- **Architecture:** Steel-frame factory halls, sawtooth roofs, conveyors, pipe racks, gantry cranes, catwalks, loading docks Heights 8-120 m.
- **Silhouette:** Four Foundry Stacks (120 m) visible from the bay
- **Materials:** MAT_CORRUGATED_STEEL, MAT_CONCRETE_RAW, MAT_RUST, MAT_SAFETY_YELLOW
- **Palette:** #6B5B4E #A35A2C #D9B23A #4A4F55 #9AA0A6
- **Atmosphere / sound:** Steam vents, rumbling machinery, sodium lamps
- **Gameplay:** long halls, catwalk verticality, machinery interactions, crane operation. 
- **Building quotas:** A_enterable 12, B_partial 10, C_roof_only 10, D_backdrop 0
- **Build priority:** 2 (first milestone G)
- **Roads touching:** A13, A2, A7, A8, A8S, H4, H7, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_FOUNDRY_STACKS Foundry Stacks | 2400, -1100, 8 | (8,568, 29, 3,927) | 60, 20, 120 | 90 | C | Four 120 m stacks with service ladders and a top platform. |
| LM_ASSEMBLY_HALL_7 Assembly Hall 7 | 2000, -700, 8 | (7,140, 29, 2,499) | 220, 90, 24 | 90 | A | Moving assembly line, overhead crane, control booth, catwalk ring. |
| LM_GANTRY_CRANE_YARD Gantry Crane Yard | 2700, -1600, 8 | (9,639, 29, 5,712) | 160, 60, 30 | 90 | A |  |

- **Images:** `06_VISUAL_REFERENCES/03_DISTRICT_MAPS/TITAN_D07_D09_D10_INDUSTRIAL_COAST_001.png`, `06_VISUAL_REFERENCES/06_BUILDING_INTERIORS/TITAN_D07_ASSEMBLY_HALL_001.png`

## D08 Frontier International Airport  (D08_AIRPORT)

- **Theme:** airport (active cargo side, derelict Terminal 1). **Layer:** surface. **Density:** industrial. **Biome:** urban.
- **Bounds (m):** x 2650..3950, y -3450..-2000
- **Area:** 1.95 km2 (100.0 % land). **Elevation:** mean 9.2 m, range 5.1..44.9 m (base 6 m, flatten 0.97).
- **Map grid:** G7, G8, H7, H8. **Adjacent:** D07, D10, D18.
- **Chunks (9):** CH_C13_R12, CH_C14_R12, CH_C15_R12, CH_C13_R13, CH_C14_R13, CH_C15_R13, CH_C13_R14, CH_C14_R14, CH_C15_R14
- **Architecture:** Curved-roof terminal, derelict 1970s Terminal 1, hangars, control tower, parking structure, runways Heights 6-62 m.
- **Silhouette:** Control tower (62 m) and the wave roof of Terminal 2
- **Materials:** MAT_CONCRETE_PANEL, MAT_GLASS_CURTAIN_GREEN, MAT_ASPHALT_RUNWAY
- **Palette:** #C7C9C6 #5E6B73 #E2A23B #2B2F33
- **Atmosphere / sound:** Wind, distant jet whine (ambient), runway lights
- **Gameplay:** aircraft interiors, hangar fights, runway vehicle sprints, helipads. Runway 09/27 2,600 m x 45 m along y=-2700; crosswind runway 14/32 1,500 m.
- **Building quotas:** A_enterable 6, B_partial 4, C_roof_only 4, D_backdrop 0
- **Build priority:** 3 (first milestone G)
- **Metro:** Frontier International ['M3'] at [3000, -2350] level B3
- **Roads touching:** H4, H6

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_CONTROL_TOWER Frontier Control Tower | 3000, -2250, 6 | (10,710, 21, 8,032) | 16, 16, 62 | 0 | A |  |
| LM_TERMINAL_1_DERELICT Terminal 1 (derelict) | 3200, -2150, 6 | (11,424, 21, 7,676) | 260, 70, 18 | 90 | A | Abandoned check-in hall, baggage tunnels, collapsed jet bridges. |
| LM_HANGAR_3 Hangar 3 | 3700, -2300, 6 | (13,209, 21, 8,211) | 90, 70, 26 | 0 | A | Houses an enterable airliner. |
| LM_RUNWAY_09_27 Runway 09/27 | 3300, -2700, 6 | (11,781, 21, 9,639) | 2600, 45, 0 | 90 | A | Runway extends 2,600 m: x 2700..3950 is in-world; the rest continues onto reclaimed land to x 3950 (shortened in-world to 1,250 m). |

- **Images:** `06_VISUAL_REFERENCES/06_BUILDING_INTERIORS/TITAN_D08_TERMINAL1_DERELICT_001.png`

## D09 Aster Shipping Harbor  (D09_HARBOR)

- **Theme:** working harbor. **Layer:** surface. **Density:** industrial. **Biome:** coastal.
- **Bounds (m):** x 900..1700, y -2500..-1650
- **Area:** 0.64 km2 (89.1 % land). **Elevation:** mean 3.2 m, range -2.9..7.4 m (base 3 m, flatten 0.95).
- **Map grid:** E6, E7, F6, F7. **Adjacent:** D07, D10.
- **Chunks (6):** CH_C09_R11, CH_C10_R11, CH_C11_R11, CH_C09_R12, CH_C10_R12, CH_C11_R12
- **Architecture:** Brick waterfront warehouses, harbour master office, finger piers, dry dock, fish market Heights 6-40 m.
- **Silhouette:** Docked cargo ship MV Halcyon Drift and two quay cranes
- **Materials:** MAT_BRICK_RED, MAT_TIMBER_WET, MAT_CONCRETE_QUAY
- **Palette:** #7A3B2E #2F4A5A #D6C9A8 #E05A2B
- **Atmosphere / sound:** Gulls, horns, rope creak, wet quays
- **Gameplay:** ship interiors, pier fights, boat launches. 
- **Building quotas:** A_enterable 10, B_partial 8, C_roof_only 6, D_backdrop 0
- **Build priority:** 2 (first milestone G)
- **Metro:** Aster Harbor ['M3'] at [1250, -1900] level B3
- **Roads touching:** H7

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_HALCYON_DRIFT MV Halcyon Drift | 1080, -2050, 0 | (3,856, 0, 7,318) | 28, 190, 42 | 180 | A | Docked bulk carrier: bridge, crew decks, engine room, holds. |
| LM_HARBOR_MASTER Harbour Master Office | 1250, -1750, 3 | (4,462, 11, 6,248) | 30, 20, 22 | 0 | A |  |
| LM_DRY_DOCK Aster Dry Dock | 1450, -2350, -8 | (5,176, -29, 8,390) | 220, 40, 12 | 0 | A |  |

- **Images:** `06_VISUAL_REFERENCES/03_DISTRICT_MAPS/TITAN_D07_D09_D10_INDUSTRIAL_COAST_001.png`

## D10 Eastport Container Terminal  (D10_CONTAINER)

- **Theme:** container port. **Layer:** surface. **Density:** industrial. **Biome:** coastal.
- **Bounds (m):** x 1700..2650, y -3150..-2000
- **Area:** 1.08 km2 (100.0 % land). **Elevation:** mean 4.3 m, range 1.8..19.1 m (base 3 m, flatten 0.97).
- **Map grid:** F7, F8, G7, G8. **Adjacent:** D07, D08, D09.
- **Chunks (9):** CH_C11_R12, CH_C12_R12, CH_C13_R12, CH_C11_R13, CH_C12_R13, CH_C13_R13, CH_C11_R14, CH_C12_R14, CH_C13_R14
- **Architecture:** Stacked container maze, ship-to-shore cranes, straddle carriers, reefer racks, customs shed Heights 3-75 m.
- **Silhouette:** Five blue STS cranes (75 m) at the quay
- **Materials:** MAT_CONTAINER_PAINTED, MAT_CONCRETE_QUAY, MAT_STEEL_PAINTED_BLUE
- **Palette:** #2E5E8C #C0392B #E6A532 #7F8C8D #2C3E50
- **Atmosphere / sound:** Metallic clangs, beeping reversing trucks
- **Gameplay:** procedural container maze, crane climbing, openable containers. 
- **Building quotas:** A_enterable 4, B_partial 6, C_roof_only 4, D_backdrop 0
- **Build priority:** 3 (first milestone G)
- **Metro:** Eastport ['M3'] at [2000, -2550] level B3
- **Roads touching:** H4, H6, H7

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_STS_CRANES Eastport STS Cranes | 2100, -3080, 3 | (7,497, 11, 10,996) | 400, 30, 75 | 90 | A | Five ship-to-shore cranes, climbable stairs to the operator cab. |
| LM_CUSTOMS_SHED Customs Shed | 2400, -2200, 3 | (8,568, 11, 7,854) | 80, 40, 12 | 0 | A |  |

- **Images:** `06_VISUAL_REFERENCES/03_DISTRICT_MAPS/TITAN_D07_D09_D10_INDUSTRIAL_COAST_001.png`, `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D10_CONTAINER_MAZE_001.png`

## D11 Aster Waterfront  (D11_WATERFRONT)

- **Theme:** luxury waterfront. **Layer:** surface. **Density:** urban. **Biome:** coastal.
- **Bounds (m):** x -700..950, y -1650..-1100
- **Area:** 0.96 km2 (85.4 % land). **Elevation:** mean 5.2 m, range -3.8..17.8 m (base 4 m, flatten 0.9).
- **Map grid:** D6, E6. **Adjacent:** D03, D04, D34.
- **Chunks (8):** CH_C06_R10, CH_C07_R10, CH_C08_R10, CH_C09_R10, CH_C06_R11, CH_C07_R11, CH_C08_R11, CH_C09_R11
- **Architecture:** Glassy residential towers with stepped terraces, marina, boardwalk, yacht club, hotel Heights 12-140 m.
- **Silhouette:** Aster Crown Hotel sail-shaped tower
- **Materials:** MAT_GLASS_CLEAR, MAT_STONE_WHITE, MAT_TEAK_DECK
- **Palette:** #F4F1EA #2B6F8F #C8A26B #9CC7C8
- **Atmosphere / sound:** Sea breeze, sunset glow, yacht halyards
- **Gameplay:** boats, marina, luxury interiors. 
- **Building quotas:** A_enterable 10, B_partial 8, C_roof_only 4, D_backdrop 0
- **Build priority:** 3 (first milestone G)
- **Metro:** Aster Waterfront ['M1'] at [0, -1400] level B3
- **Roads touching:** A1, A3, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_ASTER_CROWN_HOTEL Aster Crown Hotel | 350, -1450, 4 | (1,250, 14, 5,176) | 50, 40, 140 | 160 | B |  |
| LM_MARINA Aster Marina | -300, -1620, 0 | (-1,071, 0, 5,783) | 400, 120, 0 | 0 | A |  |

## D12 Sunreach Beach Resort  (D12_RESORT)

- **Theme:** beach resort. **Layer:** surface. **Density:** suburban. **Biome:** coastal.
- **Bounds (m):** x -3950..-2750, y -2100..-1300
- **Area:** 0.96 km2 (83.3 % land). **Elevation:** mean 13.4 m, range -11.1..40.6 m (base 4 m, flatten 0.6).
- **Map grid:** A6, A7, B6, B7. **Adjacent:** D24.
- **Chunks (9):** CH_C00_R10, CH_C01_R10, CH_C02_R10, CH_C00_R11, CH_C01_R11, CH_C02_R11, CH_C00_R12, CH_C01_R12, CH_C02_R12
- **Architecture:** Low white resort blocks, palm courtyards, pools, beach club, pier Heights 4-28 m.
- **Silhouette:** Sunreach Pier with a domed pavilion
- **Materials:** MAT_STUCCO_WHITE, MAT_TERRACOTTA_ROOF, MAT_TEAK_DECK
- **Palette:** #F7F3E8 #E7B07A #2AA0A8 #4E8B3A
- **Atmosphere / sound:** Surf, pool chatter, golden hour
- **Gameplay:** open beaches, pool areas, boats. 
- **Building quotas:** A_enterable 8, B_partial 6, C_roof_only 4, D_backdrop 0
- **Build priority:** 4 (first milestone G)
- **Roads touching:** A6, H1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_SUNREACH_HOTEL Sunreach Hotel | -3300, -1650, 4 | (-11,781, 14, 5,890) | 140, 40, 28 | 160 | A |  |
| LM_SUNREACH_PIER Sunreach Pier | -3200, -2060, 2 | (-11,424, 7, 7,354) | 12, 320, 14 | 180 | A |  |

## D13 Kestrel Island  (D13_KESTREL)

- **Theme:** island settlement + decommissioned naval station. **Layer:** surface. **Density:** rural. **Biome:** coastal.
- **Bounds (m):** x -1000..0, y -3950..-3100
- **Area:** 0.9 km2 (71.1 % land). **Elevation:** mean 16.0 m, range -7.5..38.0 m (base 8 m, flatten 0.0).
- **Map grid:** D8. **Adjacent:** .
- **Chunks (4):** CH_C06_R14, CH_C07_R14, CH_C06_R15, CH_C07_R15
- **Architecture:** Fishing cottages on a harbour, an old naval fort turned research outpost, radio mast Heights 4-55 m.
- **Silhouette:** Kestrel Fort bastions and the radio mast
- **Materials:** MAT_STONE_GREY, MAT_TIMBER_PAINTED, MAT_CONCRETE_WEATHERED
- **Palette:** #6E7B7F #C2B59B #2F5D73 #B23A2E
- **Atmosphere / sound:** Wind, foghorn, waves on rocks
- **Gameplay:** isolated objective, boat/causeway approach, fort sublevel. 
- **Building quotas:** A_enterable 8, B_partial 6, C_roof_only 0, D_backdrop 0
- **Build priority:** 4 (first milestone G)
- **Roads touching:** A16

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_KESTREL_FORT Kestrel Fort | -450, -3550, 30 | (-1,606, 107, 12,674) | 140, 120, 18 | 0 | A | Bastions + sublevel bunker (no traps). |

- **Images:** `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D13_KESTREL_FORT_001.png`

## D14 Halden Village  (D14_HALDEN_VILLAGE)

- **Theme:** alpine lakeside village. **Layer:** surface. **Density:** rural. **Biome:** alpine.
- **Bounds (m):** x 600..1600, y 2900..3650
- **Area:** 0.7 km2 (100.0 % land). **Elevation:** mean 379.5 m, range 352.8..429.1 m (base 365 m, flatten 0.55).
- **Map grid:** E1, E2, F1, F2. **Adjacent:** .
- **Chunks (9):** CH_C09_R00, CH_C10_R00, CH_C11_R00, CH_C09_R01, CH_C10_R01, CH_C11_R01, CH_C09_R02, CH_C10_R02, CH_C11_R02
- **Architecture:** Timber-and-stone chalets, steep roofs, chapel, inn, cable car base station, lake jetty Heights 5-30 m.
- **Silhouette:** Chapel spire and the Halden Skyline cable car pylons crossing the lake
- **Materials:** MAT_TIMBER_DARK, MAT_STONE_FIELD, MAT_SLATE_ROOF
- **Palette:** #5B4636 #D8D2C4 #3F5E4A #A33A2B #EDEFF2
- **Atmosphere / sound:** Cow bells, wind chimes, crisp air, snow in winter
- **Gameplay:** cable car, village CQB, lake swimming. 
- **Building quotas:** A_enterable 14, B_partial 8, C_roof_only 0, D_backdrop 0
- **Build priority:** 4 (first milestone G)
- **Roads touching:** A11, H2

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_HALDEN_CHAPEL Halden Chapel | 1050, 3250, 372 | (3,748, 1,328, -11,602) | 16, 30, 34 | 0 | A |  |
| LM_CABLECAR_BASE Halden Skyline base station | 900, 3200, 365 | (3,213, 1,303, -11,424) | 30, 20, 16 | 300 | A | Aerial tram to Northwall Station across the reservoir (1.66 km). |

- **Images:** `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D14_VILLAGE_SNOW_001.png`

## D15 Varr Highlands  (D15_VARR_HIGHLANDS)

- **Theme:** snow-covered mountains. **Layer:** surface. **Density:** wild. **Biome:** alpine.
- **Bounds (m):** x -4000..-1500, y 2400..4000; x -1500..600, y 3650..4000
- **Area:** 4.84 km2 (99.8 % land). **Elevation:** mean 755.2 m, range 370.3..1230.9 m (base 600 m, flatten 0.0).
- **Map grid:** A1, A2, B1, B2, C1, C2, D1, E1. **Adjacent:** D16.
- **Chunks (25):** CH_C00_R00, CH_C01_R00, CH_C02_R00, CH_C03_R00, CH_C04_R00, CH_C05_R00, CH_C06_R00, CH_C07_R00, CH_C08_R00, CH_C09_R00, CH_C00_R01, CH_C01_R01, CH_C02_R01, CH_C03_R01, CH_C04_R01, CH_C00_R02, CH_C01_R02, CH_C02_R02, CH_C03_R02, CH_C04_R02, CH_C00_R03, CH_C01_R03, CH_C02_R03, CH_C03_R03, CH_C04_R03
- **Architecture:** Granite peaks, snowfields, mountain huts, observation station, avalanche galleries Heights 3-25 m.
- **Silhouette:** Mount Varr (1,180 m) and the Northwall observation station
- **Materials:** MAT_ROCK_GRANITE, MAT_SNOW, MAT_TIMBER_DARK
- **Palette:** #F2F5F7 #8C949B #3E4A52 #2E5E3E
- **Atmosphere / sound:** Howling wind, crunching snow, thin echoes
- **Gameplay:** long-range sightlines, hiking routes, caves, cable car summit. 
- **Building quotas:** A_enterable 3, B_partial 2, C_roof_only 0, D_backdrop 0
- **Build priority:** 5 (first milestone G)
- **Roads touching:** A11, A15, H2, H5

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_MOUNT_VARR Mount Varr summit | -2900, 3500, 1180 | (-10,353, 4,213, -12,495) | 40, 40, 0 | 0 | A |  |
| LM_NORTHWALL_STATION Northwall Observation Station | -600, 3850, 760 | (-2,142, 2,713, -13,744) | 40, 24, 14 | 180 | A |  |
| LM_VARR_FALLS Varr Falls | -1800, 2900, 380 | (-6,426, 1,357, -10,353) | 14, 10, 42 | 90 | A |  |
| LM_VARR_PASS_TUNNEL Varr Pass Tunnel | -3550, 3550, 640 | (-12,674, 2,285, -12,674) | 12, 900, 8 | 350 | A |  |

## D16 Greywood Forest  (D16_GREYWOOD)

- **Theme:** dense forest. **Layer:** surface. **Density:** wild. **Biome:** forest.
- **Bounds (m):** x -4000..-1700, y 800..2400
- **Area:** 3.68 km2 (100.0 % land). **Elevation:** mean 288.2 m, range 101.8..658.8 m (base 150 m, flatten 0.0).
- **Map grid:** A2, A3, A4, B2, B3, B4, C2, C3, C4. **Adjacent:** D05, D15, D32.
- **Chunks (20):** CH_C00_R03, CH_C01_R03, CH_C02_R03, CH_C03_R03, CH_C04_R03, CH_C00_R04, CH_C01_R04, CH_C02_R04, CH_C03_R04, CH_C04_R04, CH_C00_R05, CH_C01_R05, CH_C02_R05, CH_C03_R05, CH_C04_R05, CH_C00_R06, CH_C01_R06, CH_C02_R06, CH_C03_R06, CH_C04_R06
- **Architecture:** Conifer and mixed forest, ranger tower, cabins, logging camp, trails Heights 3-28 m.
- **Silhouette:** Greywood fire lookout tower on the ridge
- **Materials:** MAT_TIMBER_LOG, MAT_FOREST_FLOOR, MAT_ROCK_MOSSY
- **Palette:** #2F4A2E #5C7A3A #6B4E31 #A9B3A0
- **Atmosphere / sound:** Birdsong, creaking trunks, filtered light, fog in hollows
- **Gameplay:** stealth, trail exploration, cave entrances. 
- **Building quotas:** A_enterable 6, B_partial 4, C_roof_only 0, D_backdrop 0
- **Build priority:** 5 (first milestone G)
- **Roads touching:** A15, H5

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_GREYWOOD_LOOKOUT Greywood fire lookout | -3000, 2000, 380 | (-10,710, 1,357, -7,140) | 6, 6, 28 | 0 | A |  |
| LM_LOGGING_CAMP Logging camp | -2600, 1100, 190 | (-9,282, 678, -3,927) | 120, 80, 10 | 0 | A |  |

## D17 Corran Fields  (D17_CORRAN_FIELDS)

- **Theme:** rural farmland. **Layer:** surface. **Density:** rural. **Biome:** farmland.
- **Bounds (m):** x 1900..3950, y 1200..2700
- **Area:** 3.0 km2 (99.7 % land). **Elevation:** mean 178.1 m, range 136.2..243.5 m (base 145 m, flatten 0.5).
- **Map grid:** F2, F3, G2, G3, H2, H3. **Adjacent:** D18, D26, D28.
- **Chunks (20):** CH_C11_R02, CH_C12_R02, CH_C13_R02, CH_C14_R02, CH_C15_R02, CH_C11_R03, CH_C12_R03, CH_C13_R03, CH_C14_R03, CH_C15_R03, CH_C11_R04, CH_C12_R04, CH_C13_R04, CH_C14_R04, CH_C15_R04, CH_C11_R05, CH_C12_R05, CH_C13_R05, CH_C14_R05, CH_C15_R05
- **Architecture:** Patchwork fields, farmhouses, barns, grain silos, windbreak tree lines, irrigation canal Heights 4-34 m.
- **Silhouette:** Corran Co-op grain silos (34 m)
- **Materials:** MAT_TIMBER_PAINTED, MAT_CORRUGATED_STEEL, MAT_CROP_FIELD
- **Palette:** #C9A64B #6F8B3D #A3442E #E9DFC7
- **Atmosphere / sound:** Tractor hum, crickets, open sky
- **Gameplay:** open-field vehicle play, barn interiors, long sightlines. 
- **Building quotas:** A_enterable 10, B_partial 8, C_roof_only 0, D_backdrop 0
- **Build priority:** 5 (first milestone G)
- **Roads touching:** A10, A13, A8, H3

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_GRAIN_SILOS Corran Co-op silos | 2800, 1900, 152 | (9,996, 543, -6,783) | 40, 20, 34 | 0 | A |  |

- **Images:** `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D17_FARMLAND_001.png`

## D18 Ashfall Flats  (D18_ASHFALL)

- **Theme:** desert settlement on the eastern plateau. **Layer:** surface. **Density:** rural. **Biome:** desert.
- **Bounds (m):** x 3200..3950, y -2000..1200
- **Area:** 2.24 km2 (100.0 % land). **Elevation:** mean 178.5 m, range 95.7..205.5 m (base 195 m, flatten 0.45).
- **Map grid:** H3, H4, H5, H6. **Adjacent:** D07, D08, D17, D26.
- **Chunks (14):** CH_C14_R05, CH_C15_R05, CH_C14_R06, CH_C15_R06, CH_C14_R07, CH_C15_R07, CH_C14_R08, CH_C15_R08, CH_C14_R09, CH_C15_R09, CH_C14_R10, CH_C15_R10, CH_C14_R11, CH_C15_R11
- **Architecture:** Sandstone and adobe compounds, a caravan market, solar array, water tower, wind pumps Heights 3-22 m.
- **Silhouette:** Ashfall water tower and the solar field
- **Materials:** MAT_ADOBE, MAT_SANDSTONE, MAT_SHADE_CLOTH
- **Palette:** #D8B07A #A86B3C #6E8A99 #F1E3C6
- **Atmosphere / sound:** Dry wind, dust devils, heat shimmer
- **Gameplay:** compound fights, dust storms (weather), escarpment climbs. 
- **Building quotas:** A_enterable 12, B_partial 8, C_roof_only 0, D_backdrop 0
- **Build priority:** 5 (first milestone G)
- **Roads touching:** A10, A7, A8, A8S, H3

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_ASHFALL_WATER_TOWER Ashfall water tower | 3620, -300, 198 | (12,923, 707, 1,071) | 10, 10, 26 | 0 | C |  |
| LM_SOLAR_FIELD Ashfall solar field | 3700, 700, 215 | (13,209, 768, -2,499) | 300, 200, 4 | 0 | A |  |
| LM_CARAVAN_MARKET Caravan market | 3550, -500, 205 | (12,674, 732, 1,785) | 90, 60, 8 | 0 | A |  |

- **Images:** `06_VISUAL_REFERENCES/17_WEATHER/TITAN_D18_DUST_STORM_001.png`

## D19 Halden Dam  (D19_HALDEN_DAM)

- **Theme:** hydroelectric dam. **Layer:** surface. **Density:** industrial. **Biome:** urban.
- **Bounds (m):** x -500..300, y 2300..2700
- **Area:** 0.32 km2 (71.9 % land). **Elevation:** mean 260.1 m, range 185.2..320.2 m (base 190 m, flatten 0.0).
- **Map grid:** D2, E2. **Adjacent:** .
- **Chunks (4):** CH_C07_R02, CH_C08_R02, CH_C07_R03, CH_C08_R03
- **Architecture:** Concrete arch-gravity dam 640 m long, 100 m high, spillway, turbine hall, switchyard Heights 10-102 m.
- **Silhouette:** Dam wall with spillway chute and crest road
- **Materials:** MAT_CONCRETE_DAM, MAT_STEEL_PAINTED_GREEN
- **Palette:** #B8B5AC #4C6B5E #E0C45C
- **Atmosphere / sound:** Roaring water, transformer hum
- **Gameplay:** crest crossing, turbine hall interior, spillway gates, inspection galleries. 
- **Building quotas:** A_enterable 3, B_partial 2, C_roof_only 0, D_backdrop 0
- **Build priority:** 4 (first milestone G)
- **Roads touching:** A9

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_HALDEN_DAM Halden Dam | -100, 2560, 190 | (-357, 678, -9,139) | 640, 30, 102 | 90 | A | Crest road at 292 m; inspection galleries inside; spillway at the centre. |
| LM_TURBINE_HALL Turbine hall | -100, 2420, 190 | (-357, 678, -8,639) | 120, 40, 30 | 90 | A |  |

- **Images:** `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D19_DAM_CREST_001.png`

## D20 Union Central Railway Hub  (D20_UNION_CENTRAL)

- **Theme:** railway station and yards. **Layer:** surface. **Density:** urban. **Biome:** urban.
- **Bounds (m):** x -500..1100, y 1000..1500
- **Area:** 0.8 km2 (100.0 % land). **Elevation:** mean 50.8 m, range 39.7..76.8 m (base 42 m, flatten 0.95).
- **Map grid:** D3, E3, F3. **Adjacent:** D06, D30, D32, D35.
- **Chunks (4):** CH_C07_R05, CH_C08_R05, CH_C09_R05, CH_C10_R05
- **Architecture:** Grand stone station hall with an iron-and-glass train shed, freight yards, signal boxes Heights 8-48 m.
- **Silhouette:** Station clock tower and arched train shed
- **Materials:** MAT_STONE_PALE, MAT_IRON_PAINTED, MAT_GLASS_SHED
- **Palette:** #D8CBB0 #3B4C5A #8C2F2F #E5E0D4
- **Atmosphere / sound:** Announcements, rolling stock, pigeons
- **Gameplay:** train boarding, yard fights between wagons, metro depot below. 
- **Building quotas:** A_enterable 4, B_partial 4, C_roof_only 2, D_backdrop 0
- **Build priority:** 2 (first milestone G)
- **Metro:** Union Central ['M1'] at [0, 1250] level B3
- **Roads touching:** A1, A17, H2

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_UNION_CENTRAL_STATION Union Central Station | 0, 1250, 42 | (0, 150, -4,462) | 180, 90, 48 | 0 | A |  |
| LM_SIGNAL_BOX Signal box | 700, 1300, 42 | (2,499, 150, -4,641) | 12, 8, 10 | 0 | A |  |

- **Images:** `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D20_UNION_STATION_001.png`

## D21 Underground Metro Network  (D21_METRO)

- **Theme:** subway. **Layer:** underground. **Density:** underground. **Biome:** urban.
- **Bounds (m):** x -2700..3200, y -2600..1300 | depth [-5.5, -24]
- **Architecture:** Tiled platforms, ribbed tunnels, mezzanines, maintenance bays
- **Silhouette:** -
- **Materials:** MAT_TILE_METRO, MAT_CONCRETE_TUNNEL
- **Palette:** #E8E2D0 #2F6E8F #B23A2E #3C8A3C
- **Atmosphere / sound:** Tunnel wind, rail screech, PA chimes
- **Gameplay:** fast travel by train, tunnel flanks. 
- **Building quotas:** A_enterable 0, B_partial 0, C_roof_only 0, D_backdrop 0
- **Build priority:** 2 (first milestone G)

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_UNION_PLAZA_INTERCHANGE Union Plaza metro interchange | 0, -150, 2 | (0, 7, 536) | 140, 40, 0 | 0 | A |  |
| LM_METRO_DEPOT Metro depot | 300, 1250, 26 | (1,071, 93, -4,462) | 260, 60, 8 | 90 | A |  |

- **Images:** `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D21_METRO_PLATFORM_001.png`

## D22 Concourse Below  (D22_CONCOURSE)

- **Theme:** underground shopping complex. **Layer:** underground. **Density:** underground. **Biome:** urban.
- **Bounds (m):** x -300..300, y -500..100 | depth [-5.5, -11]
- **Architecture:** Two-level mall under Union Plaza with a skylit atrium, food court, transit links
- **Silhouette:** -
- **Materials:** MAT_TERRAZZO, MAT_GLASS_SHOPFRONT, MAT_STEEL_BRUSHED
- **Palette:** #EDE7DC #C79A4B #2C3E50
- **Atmosphere / sound:** Escalator hum, muzak
- **Gameplay:** indoor commerce hub, metro access. 
- **Building quotas:** A_enterable 1, B_partial 0, C_roof_only 0, D_backdrop 0
- **Build priority:** 2 (first milestone G)

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_CONCOURSE_ATRIUM Concourse Below atrium | 0, -250, 7 | (0, 25, 892) | 60, 40, 11 | 0 | A |  |

- **Images:** `06_VISUAL_REFERENCES/06_BUILDING_INTERIORS/TITAN_D22_CONCOURSE_MALL_001.png`

## D23 Titan Arena Stadium  (D23_STADIUM)

- **Theme:** sports stadium. **Layer:** surface. **Density:** urban. **Biome:** urban.
- **Bounds (m):** x -2000..-1300, y -1450..-760
- **Area:** 0.49 km2 (100.0 % land). **Elevation:** mean 9.5 m, range 4.8..17.0 m (base 8 m, flatten 0.95).
- **Map grid:** C5, C6. **Adjacent:** D05, D24, D29, D33.
- **Chunks (4):** CH_C04_R09, CH_C05_R09, CH_C04_R10, CH_C05_R10
- **Architecture:** Bowl stadium with a cantilevered roof ring, concourses, locker rooms, broadcast gantry Heights 10-48 m.
- **Silhouette:** Roof ring with four light masts
- **Materials:** MAT_CONCRETE_PRECAST, MAT_MEMBRANE_ROOF, MAT_SEATING_RED
- **Palette:** #C0392B #ECF0F1 #34495E #27AE60
- **Atmosphere / sound:** Echoing bowl, PA
- **Gameplay:** arena-within-world event space. 
- **Building quotas:** A_enterable 1, B_partial 4, C_roof_only 0, D_backdrop 0
- **Build priority:** 4 (first milestone G)
- **Roads touching:** A5, H1, H6, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_TITAN_ARENA Titan Arena | -1650, -1100, 8 | (-5,890, 29, 3,927) | 260, 220, 48 | 0 | A |  |

## D24 Wonderpier Park  (D24_WONDERPIER)

- **Theme:** abandoned amusement park. **Layer:** surface. **Density:** urban. **Biome:** urban.
- **Bounds (m):** x -2750..-2000, y -1700..-1000
- **Area:** 0.56 km2 (100.0 % land). **Elevation:** mean 11.4 m, range 5.5..32.4 m (base 6 m, flatten 0.85).
- **Map grid:** B6. **Adjacent:** D05, D12, D23, D29.
- **Chunks (4):** CH_C02_R10, CH_C03_R10, CH_C02_R11, CH_C03_R11
- **Architecture:** Rusting rides, ferris wheel, wooden coaster, funhouse, arcade halls; overgrown Heights 3-80 m.
- **Silhouette:** 80 m ferris wheel and the coaster lift hill
- **Materials:** MAT_PAINT_PEELING, MAT_RUST, MAT_TIMBER_WEATHERED
- **Palette:** #D35454 #F2C14E #4AA3A2 #6D5D4B
- **Atmosphere / sound:** Creaking metal, wind through gondolas
- **Gameplay:** playground verticality, funhouse interiors. 
- **Building quotas:** A_enterable 6, B_partial 8, C_roof_only 0, D_backdrop 0
- **Build priority:** 4 (first milestone G)
- **Roads touching:** A6, H1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_FERRIS_WHEEL Wonderpier wheel | -2400, -1450, 6 | (-8,568, 21, 5,176) | 80, 12, 80 | 90 | A |  |
| LM_TIMBER_COASTER Timber coaster | -2550, -1200, 6 | (-9,104, 21, 4,284) | 200, 120, 34 | 0 | A |  |
| LM_FUNHOUSE Funhouse | -2250, -1150, 6 | (-8,032, 21, 4,106) | 40, 30, 14 | 0 | A |  |

- **Images:** `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D24_WONDERPIER_001.png`

## D25 St. Corran Medical Campus  (D25_MEDICAL)

- **Theme:** hospital campus. **Layer:** surface. **Density:** urban. **Biome:** urban.
- **Bounds (m):** x 1100..1700, y -300..400
- **Area:** 0.42 km2 (100.0 % land). **Elevation:** mean 28.4 m, range 22.1..38.0 m (base 26 m, flatten 0.95).
- **Map grid:** F4, F5. **Adjacent:** D02, D07, D35.
- **Chunks (4):** CH_C10_R07, CH_C11_R07, CH_C10_R08, CH_C11_R08
- **Architecture:** White and glass hospital towers, emergency bay, rooftop helipad, parking deck, research wing Heights 10-70 m.
- **Silhouette:** Main tower with the rooftop helipad H-marker
- **Materials:** MAT_PANEL_WHITE, MAT_GLASS_CLEAR, MAT_LINO_HOSPITAL
- **Palette:** #F5F7F8 #5FA8D3 #2E7D32 #B0BEC5
- **Atmosphere / sound:** Sterile hum, quiet corridors
- **Gameplay:** long corridors, helipad, parking deck. 
- **Building quotas:** A_enterable 4, B_partial 4, C_roof_only 0, D_backdrop 0
- **Build priority:** 4 (first milestone G)
- **Metro:** St. Corran Medical ['M2'] at [1400, 0] level B4
- **Roads touching:** A2, H4, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_MEDICAL_TOWER_HELIPAD St. Corran main tower | 1400, 50, 26 | (4,998, 93, -178) | 60, 40, 70 | 0 | A |  |

## D26 Helix Research Campus  (D26_HELIX)

- **Theme:** futuristic research campus. **Layer:** surface. **Density:** suburban. **Biome:** urban.
- **Bounds (m):** x 1900..3200, y -300..1200
- **Area:** 1.95 km2 (100.0 % land). **Elevation:** mean 99.6 m, range 66.5..131.8 m (base 90 m, flatten 0.7).
- **Map grid:** F3, F4, F5, G3, G4, G5, H3, H4, H5. **Adjacent:** D07, D17, D18, D35.
- **Chunks (16):** CH_C11_R05, CH_C12_R05, CH_C13_R05, CH_C14_R05, CH_C11_R06, CH_C12_R06, CH_C13_R06, CH_C14_R06, CH_C11_R07, CH_C12_R07, CH_C13_R07, CH_C14_R07, CH_C11_R08, CH_C12_R08, CH_C13_R08, CH_C14_R08
- **Architecture:** Curved white labs, timber-and-glass pavilions, a research dome, landscaped terraces, test track Heights 6-55 m.
- **Silhouette:** Helix Dome (geodesic, 55 m)
- **Materials:** MAT_PANEL_WHITE, MAT_GLASS_CLEAR, MAT_TIMBER_LIGHT
- **Palette:** #F2F4F5 #4FB3BF #A7C957 #2D3142
- **Atmosphere / sound:** Clean, quiet, soft hum, fountains
- **Gameplay:** lab interiors, sublevel, elevated metro terminus. 
- **Building quotas:** A_enterable 6, B_partial 4, C_roof_only 0, D_backdrop 0
- **Build priority:** 4 (first milestone G)
- **Metro:** Helix Research (elevated) ['M2'] at [2500, 600] level elevated +8
- **Roads touching:** A10, A13, H2, H3, H4

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_HELIX_DOME Helix Dome | 2600, 700, 95 | (9,282, 339, -2,499) | 70, 70, 55 | 0 | A |  |
| LM_HELIX_SUBLEVEL Helix sublevel | 2600, 650, 75 | (9,282, 268, -2,320) | 120, 60, 6 | 0 | A |  |

- **Images:** `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D26_HELIX_CAMPUS_001.png`

## D27 University District  (D27_UNIVERSITY)

- **Theme:** university campus. **Layer:** surface. **Density:** urban. **Biome:** urban.
- **Bounds (m):** x -1150..-400, y -200..900
- **Area:** 0.88 km2 (92.0 % land). **Elevation:** mean 33.8 m, range 10.9..84.5 m (base 22 m, flatten 0.85).
- **Map grid:** C4, C5, D4, D5. **Adjacent:** D01, D03, D06.
- **Chunks (9):** CH_C05_R06, CH_C06_R06, CH_C07_R06, CH_C05_R07, CH_C06_R07, CH_C07_R07, CH_C05_R08, CH_C06_R08, CH_C07_R08
- **Architecture:** Brick and stone halls around quads, library, science block, student housing, riverside boathouse Heights 8-40 m.
- **Silhouette:** Library dome and bell tower
- **Materials:** MAT_BRICK_RED, MAT_STONE_PALE, MAT_COPPER_ROOF_GREEN
- **Palette:** #8E3B2F #D9CBB0 #4B7F52 #6A8CA6
- **Atmosphere / sound:** Bells, chatter, leaves
- **Gameplay:** quad crossings, library interior. 
- **Building quotas:** A_enterable 10, B_partial 8, C_roof_only 0, D_backdrop 0
- **Build priority:** 3 (first milestone G)
- **Metro:** University ['M2'] at [-800, 250] level B4
- **Roads touching:** A14, A2, A3, A4, A9, H5, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_UNIVERSITY_LIBRARY University library | -780, 450, 22 | (-2,785, 79, -1,606) | 60, 60, 40 | 0 | A |  |
| LM_BOATHOUSE Boathouse | -930, 150, 20 | (-3,320, 71, -536) | 30, 14, 8 | 90 | A |  |

## D28 Redcut Quarry  (D28_REDCUT)

- **Theme:** mining quarry. **Layer:** surface. **Density:** industrial. **Biome:** desert.
- **Bounds (m):** x 2700..3950, y 2700..3950
- **Area:** 1.44 km2 (100.0 % land). **Elevation:** mean 371.5 m, range 170.0..592.8 m (base 260 m, flatten 0.0).
- **Map grid:** G1, G2, H1, H2. **Adjacent:** D17.
- **Chunks (9):** CH_C13_R00, CH_C14_R00, CH_C15_R00, CH_C13_R01, CH_C14_R01, CH_C15_R01, CH_C13_R02, CH_C14_R02, CH_C15_R02
- **Architecture:** Terraced open pit, crusher plant, conveyors, haul roads, rusted excavator, flooded lower bench Heights 4-40 m.
- **Silhouette:** Crusher tower and conveyor bridge over the pit
- **Materials:** MAT_ROCK_RED, MAT_RUST, MAT_CORRUGATED_STEEL
- **Palette:** #A0522D #D2A679 #5C5552 #E3B23C
- **Atmosphere / sound:** Gravel crunch, wind in the pit
- **Gameplay:** bench verticality, machinery. 
- **Building quotas:** A_enterable 3, B_partial 3, C_roof_only 0, D_backdrop 0
- **Build priority:** 5 (first milestone G)
- **Roads touching:** A10

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_QUARRY_PIT Redcut pit | 3350, 3350, 170 | (11,960, 607, -11,960) | 500, 500, 130 | 0 | A |  |
| LM_CRUSHER_PLANT Crusher plant | 2950, 3050, 300 | (10,532, 1,071, -10,888) | 60, 40, 40 | 0 | A |  |

## D29 Brackwater  (D29_BRACKWATER)

- **Theme:** flooded neighbourhood. **Layer:** surface. **Density:** suburban. **Biome:** coastal.
- **Bounds (m):** x -2000..-950, y -3000..-1450
- **Area:** 1.5 km2 (74.7 % land). **Elevation:** mean 3.3 m, range -16.8..15.7 m (base 1.0 m, flatten 0.8).
- **Map grid:** C6, C7. **Adjacent:** D23, D24.
- **Chunks (12):** CH_C04_R10, CH_C05_R10, CH_C06_R10, CH_C04_R11, CH_C05_R11, CH_C06_R11, CH_C04_R12, CH_C05_R12, CH_C06_R12, CH_C04_R13, CH_C05_R13, CH_C06_R13
- **Architecture:** Half-submerged 2-3 storey houses and shops, boardwalk rescue routes, levee breach, lighthouse point Heights 4-30 m.
- **Silhouette:** Point Lumen lighthouse and a tilted church spire
- **Materials:** MAT_SIDING_WATERDAMAGED, MAT_BRICK_WET, MAT_TIMBER_WET
- **Palette:** #4E5D5A #8A9A8E #B89F7A #2E4D5C
- **Atmosphere / sound:** Dripping, lapping water, gulls, eerie calm
- **Gameplay:** wading/swimming routes, rooftop island hopping, boats in streets. 
- **Building quotas:** A_enterable 16, B_partial 20, C_roof_only 0, D_backdrop 0
- **Build priority:** 3 (first milestone G)
- **Roads touching:** A3, A5, H6, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_POINT_LUMEN Point Lumen lighthouse | -1180, -2950, 14 | (-4,213, 50, 10,532) | 10, 10, 32 | 0 | A |  |
| LM_TILTED_CHURCH Tilted church | -1550, -1900, 1 | (-5,534, 4, 6,783) | 20, 36, 28 | 0 | A |  |
| LM_LEVEE_BREACH Levee breach | -1300, -1650, 2 | (-4,641, 7, 5,890) | 60, 20, 4 | 30 | A |  |

- **Images:** `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D29_FLOODED_STREET_001.png`

## D30 Meridian Yards  (D30_MERIDIAN_YARDS)

- **Theme:** major construction zone. **Layer:** surface. **Density:** urban. **Biome:** urban.
- **Bounds (m):** x 400..1100, y 500..1000
- **Area:** 0.35 km2 (100.0 % land). **Elevation:** mean 38.7 m, range 33.2..44.4 m (base 36 m, flatten 0.9).
- **Map grid:** E4, F4. **Adjacent:** D02, D06, D20, D35.
- **Chunks (3):** CH_C08_R06, CH_C09_R06, CH_C10_R06
- **Architecture:** Unfinished 40-floor tower skeleton, tower cranes, scaffolding, site offices, excavated basement Heights 4-160 m.
- **Silhouette:** Skeleton tower with two tower cranes
- **Materials:** MAT_CONCRETE_RAW, MAT_SCAFFOLD, MAT_SAFETY_YELLOW
- **Palette:** #9DA3A6 #F1C40F #E67E22 #2C3E50
- **Atmosphere / sound:** Clanking, wind through rebar
- **Gameplay:** open-frame verticality, crane rides. 
- **Building quotas:** A_enterable 4, B_partial 4, C_roof_only 0, D_backdrop 0
- **Build priority:** 3 (first milestone G)
- **Roads touching:** A1, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_SKELETON_TOWER Meridian skeleton tower | 750, 750, 36 | (2,678, 129, -2,678) | 50, 50, 160 | 0 | A | Open floor plates, stair core complete to floor 40, temporary hoist. |
| LM_TOWER_CRANES Tower cranes | 700, 800, 36 | (2,499, 129, -2,856) | 70, 6, 190 | 45 | A |  |

## D31 Greywood Caverns  (D31_CAVERNS)

- **Theme:** underground caverns. **Layer:** underground. **Density:** underground. **Biome:** urban.
- **Bounds (m):** x -2800..-2000, y 1700..2500 | depth [-10, -90]
- **Architecture:** Limestone caverns, an underground river, crystal grotto, old mine galleries
- **Silhouette:** -
- **Materials:** MAT_ROCK_LIMESTONE, MAT_CRYSTAL_EMISSIVE, MAT_TIMBER_MINE
- **Palette:** #5A5148 #2E6F86 #9AD1D4
- **Atmosphere / sound:** Dripping, deep reverb
- **Gameplay:** exploration, hidden rooms. 
- **Building quotas:** A_enterable 0, B_partial 0, C_roof_only 0, D_backdrop 0
- **Build priority:** 5 (first milestone G)

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_CRYSTAL_GROTTO Crystal grotto | -2400, 2100, 140 | (-8,568, 500, -7,497) | 80, 60, 25 | 0 | A |  |
| LM_OLD_MINE_ADIT Old mine adit | -2750, 2450, 520 | (-9,818, 1,856, -8,746) | 4, 300, 3 | 120 | A |  |

- **Images:** `06_VISUAL_REFERENCES/09_UNDERGROUND/TITAN_D31_CRYSTAL_GROTTO_001.png`

## D32 Corran Heights  (D32_CORRAN_HEIGHTS)

- **Theme:** hillside neighbourhood. **Layer:** surface. **Density:** suburban. **Biome:** suburban.
- **Bounds (m):** x -1700..-500, y 1100..1900
- **Area:** 0.96 km2 (94.8 % land). **Elevation:** mean 144.2 m, range 63.3..211.6 m (base 100 m, flatten 0.0).
- **Map grid:** C3, D3. **Adjacent:** D16, D20.
- **Chunks (6):** CH_C04_R04, CH_C05_R04, CH_C06_R04, CH_C04_R05, CH_C05_R05, CH_C06_R05
- **Architecture:** Terraced houses on switchback streets, stair alleys, funicular, hilltop water tower, overlook cafe Heights 5-20 m.
- **Silhouette:** Funicular track and hilltop water tower above the city
- **Materials:** MAT_STUCCO_COLOURED, MAT_TERRACOTTA_ROOF, MAT_STONE_RETAINING
- **Palette:** #E2725B #F4D35E #5BA8A0 #EAE2D6 #6B4E3D
- **Atmosphere / sound:** Breezy, city hum below
- **Gameplay:** elevation advantage, stair alleys, funicular. 
- **Building quotas:** A_enterable 18, B_partial 14, C_roof_only 0, D_backdrop 0
- **Build priority:** 3 (first milestone G)
- **Roads touching:** A14, A17, A9, H5

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_HEIGHTS_FUNICULAR Heights funicular | -800, 1300, 70 | (-2,856, 250, -4,641) | 4, 600, 0 | 330 | A | Two-car funicular from Northline Avenue (-750, 1050) to the hilltop (-1100, 1650). |
| LM_HILLTOP_WATER_TOWER Hilltop water tower | -1200, 1750, 165 | (-4,284, 589, -6,248) | 12, 12, 30 | 0 | C |  |

## D33 Westgate Galleria  (D33_GALLERIA)

- **Theme:** massive shopping center. **Layer:** surface. **Density:** urban. **Biome:** urban.
- **Bounds (m):** x -2000..-1300, y -760..100
- **Area:** 0.63 km2 (100.0 % land). **Elevation:** mean 17.4 m, range 12.7..29.3 m (base 14 m, flatten 0.95).
- **Map grid:** C4, C5. **Adjacent:** D05, D23.
- **Chunks (6):** CH_C04_R07, CH_C05_R07, CH_C04_R08, CH_C05_R08, CH_C04_R09, CH_C05_R09
- **Architecture:** Three-level mall with a glass barrel-vault arcade, anchor stores, parking decks, cinema Heights 12-36 m.
- **Silhouette:** Glass barrel vault and the Galleria pylon sign
- **Materials:** MAT_PANEL_METAL, MAT_GLASS_CLEAR, MAT_TERRAZZO
- **Palette:** #E9E4DA #D17A22 #2C5F7C #6C757D
- **Atmosphere / sound:** Indoor reverb, escalator hum
- **Gameplay:** huge indoor space, parking decks, metro station. 
- **Building quotas:** A_enterable 1, B_partial 6, C_roof_only 0, D_backdrop 0
- **Build priority:** 3 (first milestone G)
- **Metro:** Westgate Galleria ['M2'] at [-1650, -350] level B4
- **Roads touching:** A2, A4, A5, H1, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_GALLERIA_VAULT Westgate Galleria | -1650, -350, 14 | (-5,890, 50, 1,250) | 360, 140, 36 | 90 | A |  |

## D34 Starlight Row  (D34_STARLIGHT_ROW)

- **Theme:** downtown entertainment district. **Layer:** surface. **Density:** urban_core. **Biome:** urban.
- **Bounds (m):** x 400..1100, y -1100..-300
- **Area:** 0.56 km2 (100.0 % land). **Elevation:** mean 15.0 m, range 12.1..18.4 m (base 14 m, flatten 0.95).
- **Map grid:** E5, E6, F5, F6. **Adjacent:** D01, D02, D04, D07, D11.
- **Chunks (9):** CH_C08_R08, CH_C09_R08, CH_C10_R08, CH_C08_R09, CH_C09_R09, CH_C10_R09, CH_C08_R10, CH_C09_R10, CH_C10_R10
- **Architecture:** Theatres, music halls, restaurants, hotel, arcade, rooftop bars, covered promenade; signage lit warm/white Heights 10-90 m.
- **Silhouette:** Starlight Theatre marquee and the Prism Hotel
- **Materials:** MAT_TERRACOTTA_FACADE, MAT_GLASS_CLEAR, MAT_MARQUEE_LIGHTS
- **Palette:** #2B2D42 #EF233C #F7B538 #EDF2F4
- **Atmosphere / sound:** Music spill, crowds, warm marquees (restrained neon)
- **Gameplay:** night ambience, theatre interiors, rooftop bars. 
- **Building quotas:** A_enterable 16, B_partial 12, C_roof_only 6, D_backdrop 0
- **Build priority:** 3 (first milestone G)
- **Metro:** Starlight Row ['M3'] at [750, -700] level B3
- **Roads touching:** A1, A2, A7, H7, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_STARLIGHT_THEATRE Starlight Theatre | 700, -650, 14 | (2,499, 50, 2,320) | 60, 80, 30 | 0 | A |  |
| LM_PRISM_HOTEL Prism Hotel | 950, -900, 14 | (3,392, 50, 3,213) | 40, 40, 90 | 0 | B |  |

## D35 Northeast Stack  (D35_NE_STACK)

- **Theme:** highway interchange. **Layer:** surface. **Density:** infrastructure. **Biome:** urban.
- **Bounds (m):** x 1100..1900, y 400..1200
- **Area:** 0.64 km2 (100.0 % land). **Elevation:** mean 59.6 m, range 41.4..84.0 m (base 50 m, flatten 0.8).
- **Map grid:** F3, F4. **Adjacent:** D02, D20, D25, D26, D30.
- **Chunks (6):** CH_C10_R05, CH_C11_R05, CH_C10_R06, CH_C11_R06, CH_C10_R07, CH_C11_R07
- **Architecture:** Four-level stack interchange, ramps, sound walls, a truck stop and gas station Heights 0-32 m.
- **Silhouette:** Curving four-level ramps
- **Materials:** MAT_CONCRETE_BRIDGE, MAT_ASPHALT, MAT_SIGN_GREEN
- **Palette:** #9EA3A8 #2E7D32 #F5F5F5 #FFB300
- **Atmosphere / sound:** Traffic roar
- **Gameplay:** vehicle hub, under-ramp fights. 
- **Building quotas:** A_enterable 2, B_partial 2, C_roof_only 0, D_backdrop 0
- **Build priority:** 4 (first milestone G)
- **Roads touching:** A17, H2, H3, H4, R1

| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |
|---|---|---|---|---|---|---|
| LM_NE_STACK Northeast Stack | 1500, 800, 50 | (5,355, 178, -2,856) | 600, 600, 32 | 0 | A |  |
| LM_TRUCK_STOP Stack truck stop | 1750, 1050, 50 | (6,248, 178, -3,748) | 80, 50, 8 | 0 | A |  |

## Connector landmarks

| Landmark | Position m | Studs | Dims m | Notes |
|---|---|---|---|---|
| LM_KESTREL_CAUSEWAY Kestrel Causeway | -1030, -3110, 2 | (-3,677, 7, 11,103) | 10, 290, 3 |  |
| LM_CANAL_LOCK Canal lock and sluice | 1500, 2100, 175 | (5,355, 625, -7,497) | 30, 12, 6 |  |
| LM_ASTER_BAY_BRIDGE Aster Bay Bridge | 25, -2830, 62 | (89, 221, 10,103) | 2035, 32, 160 | Main span 900 m between towers at x=-425 and x=475; deck 62 m above sea; tower tops 160 m. |
| LM_CORRAN_VIADUCT Corran Viaduct | -830, 1220, 75 | (-2,963, 268, -4,355) | 420, 14, 40 |  |

## Connector zones (unassigned land, each with a purpose)

| Id | Area km2 | Centroid m | Mean elev m | Borders | Purpose |
|---|---|---|---|---|---|
| CZ01 | 7.09 | [1252, 2167] | 326.1 | D08, D14, D15, D16, D17, D18, D19, D20, D28, D32, D35 | upland forest/scrub, trails, campsite, quarry track, wind turbines |
| CZ02 | 1.08 | [-3667, -450] | 75.4 | D05, D12, D16, D24 | coastal hills or greenbelt: trails, viewpoint, farm track, picnic area, utility site |
| CZ03 | 0.78 | [-1101, -221] | 68.9 | D03, D05, D06, D11, D16, D20, D23, D27, D29, D32, D33 | coastal hills or greenbelt: trails, viewpoint, farm track, picnic area, utility site |
| CZ04 | 0.58 | [-2417, -2050] | 41.1 | D12, D24, D29 | coastal hills or greenbelt: trails, viewpoint, farm track, picnic area, utility site |
| CZ05 | 0.37 | [1380, -2772] | 23.9 | D09, D10 | coastal hills or greenbelt: trails, viewpoint, farm track, picnic area, utility site |
| CZ06 | 0.14 | [1800, 50] | 66.7 | D07, D25, D26, D35 | road verge / pocket park / gas station / bus stop |
| CZ07 | 0.12 | [1000, -1400] | 24.2 | D07, D09, D11, D34 | road verge / pocket park / gas station / bus stop |
| CZ08 | 0.07 | [493, 3450] | 425.3 | D14, D15 | upland forest/scrub, trails, campsite, quarry track, wind turbines |
| CZ09 | 0.04 | [-950, -2300] | 2.4 | D29 | road verge / pocket park / gas station / bus stop |
| CZ10 | 0.03 | [2517, -3283] | 24.0 | D08, D10 | road verge / pocket park / gas station / bus stop |
