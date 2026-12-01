# VISUAL MASTER INDEX

Generated 2026-12-01 15:21 by `05_WORLD_DATA/tools/gen_docs.py`. Higgsfield spend for this set: **32.5 credits** (cap 50; balance 225.22 -> 192.72).

**Rule:** the world data and the code-drawn maps are authoritative. AI images show look and feel; where they disagree with the data, the data wins (review notes say where).

## Code-drawn technical maps (0 credits, exact)

| File (.svg + .png) | Purpose |
|---|---|
| `06_VISUAL_REFERENCES/00_MASTER_WORLD/TITAN_WORLD_MASTER_CODE_001` | IMAGE 001 master map: relief, districts, roads, rail, metro, 79 numbered landmarks, grid, legend |
| `06_VISUAL_REFERENCES/00_MASTER_WORLD/TITAN_WORLD_REFERENCE_FOR_AI_001(_crop)` | Text-free reference fed to the image model (geography lock) |
| `06_VISUAL_REFERENCES/03_DISTRICT_MAPS/TITAN_DISTRICT_BOUNDARY_CODE_001` | IMAGE 006 district boundary blueprint |
| `06_VISUAL_REFERENCES/02_TERRAIN_BLUEPRINTS/TITAN_ELEVATION_CODE_001` | IMAGE 005 terrain + 50 m contours |
| `06_VISUAL_REFERENCES/10_TRANSPORTATION/TITAN_TRANSPORT_CODE_001` | IMAGE 007 transport network with ids |
| `06_VISUAL_REFERENCES/09_UNDERGROUND/TITAN_UNDERGROUND_CODE_001` | IMAGE 008 underground blueprint |
| `06_VISUAL_REFERENCES/21_ROBLOX_IMPLEMENTATION/TITAN_CHUNK_GRID_CODE_001` | IMAGE 010 streaming/chunk map with budget tiers and precision rings |
| `06_VISUAL_REFERENCES/00_MASTER_WORLD/TITAN_ACCESSIBILITY_CODE_001` | IMAGE 009 building accessibility map |
| `06_VISUAL_REFERENCES/00_MASTER_WORLD/TITAN_GAMEPLAY_CODE_001` | IMAGE 011 gameplay overview: play areas per mode |
| `06_VISUAL_REFERENCES/00_MASTER_WORLD/TITAN_WORLD_MASTER_LABELLED_001` | IMAGE 002 labelled satellite: AI satellite + code labels |
| `06_VISUAL_REFERENCES/00_MASTER_WORLD/TITAN_WORLD_RELIEF_BASE_001.png` | Raster relief base (1024 px) |
| `06_VISUAL_REFERENCES/CONTACT_SHEET_001` | Review contact sheet of the concept images |

## AI images (Higgsfield)

| # | File | Model (requested / backend) | Cr | Review | Notes |
|---|---|---|---|---|---|
| 1 | `06_VISUAL_REFERENCES/00_MASTER_WORLD/TITAN_WORLD_MASTER_AI_001.png` | nano_banana_pro / nano_banana_2 | 2.0 | REJECTED (labels) / kept as style reference | Geography follows the reference, but many labels are misplaced (Old Town east of downtown, Halden Village NW, Wonderpier/Sunreach/Union Station SE, duplicate Galleria/Redcut). Do NOT use its labels. Use TITAN_WORLD_MASTER_LABELLED_001 or TITAN_WORLD_MASTER_CODE_001. |
| 2 | `06_VISUAL_REFERENCES/01_SATELLITE_MAPS/TITAN_WORLD_SATELLITE_001.png` | nano_banana_pro / nano_banana_2 | 2.0 | ACCEPTED | Geography matches the code reference (bay, island, causeway, bridge, river, reservoir, dam, quarry NE, fields, desert E, runway SE, ring road). Deviations: Helix Campus (D26) drawn as a logistics park; Ironworks (D07) sparse; runway ~150 m north of data. Base image for TITAN_WORLD_MASTER_LABELLED_001. |
| 3 | `06_VISUAL_REFERENCES/00_MASTER_WORLD/TITAN_WORLD_AERIAL_001.png` | nano_banana_pro / nano_banana_2 | 2.0 | ACCEPTED (mood) | Strong cinematic overview. Deviations: farmland shown west (data: north-east), sea shown beyond the northern mountains (data: land), container quay inside the bay. Needle tower silhouette resembles a real tower: model an original crown/taper. |
| 4 | `06_VISUAL_REFERENCES/03_DISTRICT_MAPS/TITAN_D01_DOWNTOWN_AERIAL_001.png` | nano_banana_pro / nano_banana_2 | 2.0 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | Sail-shaped hotel and needle tower resemble real-world landmarks: use for mood/composition only; Aster Crown Hotel and Titan Spire must be original designs. |
| 5 | `06_VISUAL_REFERENCES/03_DISTRICT_MAPS/TITAN_D07_D09_D10_INDUSTRIAL_COAST_001.png` | nano_banana_pro / nano_banana_2 | 2.0 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 6 | `06_VISUAL_REFERENCES/09_UNDERGROUND/TITAN_UNDERGROUND_CUTAWAY_001.png` | nano_banana_pro / nano_banana_2 | 2.0 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | Labels match the brief (B1 concourse, B2 parking/service, B3 red+green, B4 blue, culvert). Depths authoritative in underground_network.json. |
| 7 | `06_VISUAL_REFERENCES/00_MASTER_WORLD/TITAN_WORLD_ISOMETRIC_001.png` | nano_banana_pro / nano_banana_2 | 2.0 | ACCEPTED (mood + relief) | Relief layout matches (peaks NW, dam/reservoir N, escarpment + quarry E/NE, bay, island). Downtown needle resembles a real-world observation tower: do not copy; Titan Spire design is original (see WORLD_DESIGN_BIBLE). |
| 8 | `06_VISUAL_REFERENCES/04_ARCHITECTURE/TITAN_STYLE_GUIDE_001.png` | nano_banana_pro / nano_banana_2 | 2.0 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | Eight regional columns with swatches; hex codes in the image are illustrative; district_manifest palettes are authoritative. |
| 9 | `06_VISUAL_REFERENCES/12_MODULAR_ASSETS/TITAN_ASSET_OLDTOWN_KIT_PRODUCTION_001.png` | nano_banana_pro / nano_banana_2 | 2.0 | ACCEPTED | Usable 8-stage kit sheet. Panel 1 dimension labels are swapped (floor/wall); authoritative sizes are in asset_registry.json. |
| 10 | `06_VISUAL_REFERENCES/03_DISTRICT_MAPS/TITAN_D03_VD01_OLDTOWN_AERIAL_001.png` | nano_banana_pro / nano_banana_2 | 2.0 | ACCEPTED | Excellent VD-01 target look: river with quay walls, 3-arch bridge, clock hall on square, two metro canopies, covered market, rowhouses with roof terraces, warehouses on the far bank. Layout is illustrative; VD01_clock_hall_quarter.json positions win. |
| 11 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D01_STREET_GAMEPLAY_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 12 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D03_LANE_GAMEPLAY_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 13 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D04_NIGHT_MARKET_RAIN_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 14 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D21_METRO_PLATFORM_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 15 | `06_VISUAL_REFERENCES/06_BUILDING_INTERIORS/TITAN_D22_CONCOURSE_MALL_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 16 | `06_VISUAL_REFERENCES/06_BUILDING_INTERIORS/TITAN_D07_ASSEMBLY_HALL_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 17 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D10_CONTAINER_MAZE_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 18 | `06_VISUAL_REFERENCES/06_BUILDING_INTERIORS/TITAN_D08_TERMINAL1_DERELICT_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 19 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D14_VILLAGE_SNOW_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 20 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D19_DAM_CREST_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 21 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D29_FLOODED_STREET_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 22 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D24_WONDERPIER_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 23 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_BAY_BRIDGE_DRIVE_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 24 | `06_VISUAL_REFERENCES/17_WEATHER/TITAN_D18_DUST_STORM_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 25 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_ROOFTOP_SKYLINE_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | Needle tower resembles a real-world observation tower: mood only. |
| 26 | `06_VISUAL_REFERENCES/06_BUILDING_INTERIORS/TITAN_APARTMENT_INTERIOR_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 27 | `06_VISUAL_REFERENCES/06_BUILDING_INTERIORS/TITAN_OFFICE_FLOOR_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 28 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D26_HELIX_CAMPUS_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 29 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D17_FARMLAND_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 30 | `06_VISUAL_REFERENCES/09_UNDERGROUND/TITAN_D31_CRYSTAL_GROTTO_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 31 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D13_KESTREL_FORT_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 32 | `06_VISUAL_REFERENCES/15_DESTRUCTION_STATES/TITAN_DESTRUCTION_STATES_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 33 | `06_VISUAL_REFERENCES/17_WEATHER/TITAN_D03_WEATHER_VARIANTS_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | Same-geometry weather sheet as requested (sunrise, midday, night rain, fog). |
| 34 | `06_VISUAL_REFERENCES/07_FLOOR_PLANS/TITAN_ROWHOUSE_SECTION_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |
| 35 | `06_VISUAL_REFERENCES/18_GAMEPLAY_PERSPECTIVES/TITAN_D20_UNION_STATION_001.png` | seedream_5_0_flash / seedream_5_0_flash | 0.5 | ACCEPTED (spot-checked on CONTACT_SHEET_001.png) | On brief; look-and-feel reference. Geometry/positions come from the data, not the image. |

## Not yet produced (next production queue)

Per-district packages beyond the hero set (top-down district maps at 1:2,500 by code; day/night pairs; per-building front/side/top/section sheets; vehicle sheets; interaction sheets; 17-stage world-assembly sequence). These should be produced from Blender renders of the real blockout once Milestone C/D exist (zero credits, guaranteed consistent), with AI images only for mood. See `00_MASTER_INDEX/TASK_QUEUE.json` tasks T-IMG-*.
