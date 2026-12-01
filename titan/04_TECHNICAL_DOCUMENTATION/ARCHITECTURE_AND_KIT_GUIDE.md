# TITAN — Architecture, modular kit and procedural building guide v1.0

Data: `building_catalog.json` (34 archetypes, tiers, rules), `interior_catalog.json` (49 room templates),
`asset_registry.json` (356 assets incl. 233 building modules in 17 kit families), `material_registry.json` (82 materials).

## 1. Dimensions (metres; studs = x3.57)

| Element | Size | Studs |
|---|---|---|
| R15 avatar height / eye | 1.46 / 1.3 | 5.2 / 4.6 |
| Interior door (clear) | 1.0 x 2.1 | 3.57 x 7.5 (BLACKLINE door_wood leaf 3.995 x 7.46) |
| Exterior door | 1.12 x 2.2 | 4.0 x 7.85 |
| Double door | 2.0 x 2.4 | 7.14 x 8.57 |
| Corridor min width | 1.8 | 6.4 |
| Ceiling min | 2.7 | 9.6 |
| Floor-to-floor | res 3.0, old town 3.4, office 3.9, retail ground 4.5, industrial 8-22 | 10.7 / 12.1 / 13.9 / 16.1 |
| Stair rise / run / width | 0.175 / 0.28 / >= 1.2 | 0.62 / 1.0 / 4.3 |
| Walls | ext 0.3, int 0.15, party 0.25 | 1.07 / 0.54 / 0.89 |
| Parapet / balcony rail | 1.05 | 3.75 |
| Vault max / crawl | 1.1 / 0.9 | 3.9 / 3.2 |

## 2. Kit families (17)

RESIDENTIAL_TIMBER, RESIDENTIAL_MASONRY, MASONRY_OLD, OFFICE_CURTAIN, INDUSTRIAL_STEEL, SHOPHOUSE, ADOBE, TIMBER_ALPINE,
TIMBER_LOG, TIMBER_FARM, PANEL_WHITE, CIVIC_BRICK, COMMERCIAL_LIGHT, TERRACOTTA, COASTAL_TIMBER, PARKING, FAIRGROUND.
Each family: WALL_SOLID 1/2/4 m, WALL_WINDOW 2/4 m, WALL_DOOR 2 m, corners in/out, ground shopfront 4 m (urban
families), FLOOR 2x2/4x4, stair opening 4x6, CEILING 4x4, ROOF_PARAPET 4 m. One material per module via the family
trim sheet; 0.02 m bevels; sockets `S_Left/S_Right/S_Top`.

## 3. Procedural building assembler (07_generate_buildings.py)

Inputs: footprint polygon, archetype, kit family, floors, seed. Steps:
1. **Facade rhythm:** split each facade edge into bays of 4 m (2 m fillers, 1 m trims); seed picks the rhythm pattern
   (e.g. W-W-D-W, W-S-W) from the archetype's allowed list.
2. **Ground floor:** shopfront / door bays from archetype (shop rowhouses: shopfront on the street side).
3. **Upper floors:** window bays; balconies on every 2nd floor for APT types; fire escape on lane facades of rowhouses.
4. **Roof:** archetype roof type (flat+parapet, gable, hip, mansard, sawtooth) and features (hatch, chimneys, HVAC,
   water tank, roof garden for tier A where listed).
5. **Core:** stair core position = back-centre for rowhouses, centre for slabs/towers; elevator if `elevator: true`.
6. **Interior:** floor plate split by the interior template room list (rect packing along a corridor or around the core);
   doors placed on shared walls; furniture sets from the template; lights per room.
7. **Variation:** palette variant, roof type, facade rhythm, plan seed, kit family = 5 axes; no two neighbours may share
   all five (catalog rule_variety).
8. **Tier handling:** A = all built floors furnished; B = ground + 1-2 floors + core + roof, other floors as a sealed
   plate behind fire doors; C = exterior + roof (fire escape) only; D = merged LOD mass.

## 4. Destruction-ready assets

Designated assets (glass panes, doors, shutters, light fixtures, some interior partitions, crates) ship three states:
intact / damaged / broken + small debris pieces, exactly like BLACKLINE's rig.json kits (`src/shared/Environment/Kit/*`).
Load-bearing walls and building shells are never destructible (performance + streaming).

## 5. Style rules (per district palettes in `district_manifest.json`)

Avoid: all-grey concrete, uniform boxes, excessive neon, giant empty rooms. Use: material variation per building,
weathering decals, clutter sets per room purpose, strong roof silhouettes, regional colour (see
`06_VISUAL_REFERENCES/04_ARCHITECTURE/TITAN_STYLE_GUIDE_001.png`).
