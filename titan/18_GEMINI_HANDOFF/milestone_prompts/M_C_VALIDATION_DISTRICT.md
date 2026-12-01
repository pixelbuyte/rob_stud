# Milestone C - Technical prototype: VD-01 Clock Hall Quarter

**Status:** NEXT

Prepend `18_GEMINI_HANDOFF/GEMINI_MASTER_PROMPT.md`. Phase dependencies: `05_WORLD_DATA/development_dependencies.json`.

## 1. Exact objective
Build VD-01 (400 x 400 m of Old Town, chunks CH_C06_R08 + CH_C06_R09) end to end in Blender, export it, and hand it to the main session for Studio tests S01-S13.

## 2. Required research references and input files
- `16_TESTING/VALIDATION_DISTRICT_SPEC.md`
- `05_WORLD_DATA/districts/VD01_clock_hall_quarter.json`
- `05_WORLD_DATA/world_config.json, terrain_config.json, water_config.json, transportation_network.json, underground_network.json`
- `05_WORLD_DATA/building_catalog.json, interior_catalog.json, asset_registry.json, material_registry.json, interaction_registry.json`
- `05_WORLD_DATA/collision_config.json, lod_config.json, export_config.json`
- `08_BLENDER_SCRIPTS/poc/poc_modular_wall_export.py (conventions that already worked)`
- `06_VISUAL_REFERENCES/03_DISTRICT_MAPS/TITAN_D03_VD01_OLDTOWN_AERIAL_001.png, 12_MODULAR_ASSETS/TITAN_ASSET_OLDTOWN_KIT_PRODUCTION_001.png, 07_FLOOR_PLANS/TITAN_ROWHOUSE_SECTION_001.png`

## 3. Technical specifications
Terrain: 125 m tiles at 4 m spacing sampled from titan_world.terrain(); river ribbon and 3 m quay walls; streets per street_grids D03 (55 x 40 m blocks, rotated 12 deg, LANE 4.5 m) plus A3 (COL); KIT_MASONRY_OLD modules (WALL 1/2/4 m, WINDOW 2/4 m, DOOR 2 m, corners, shopfront, floors, roofs) with one trim-sheet material and 0.02 m bevels; buildings VD_B01-B22 by the assembler; heroes Clock Hall (34 x 24 m, 45 m tower), Old Stone Bridge (3 arches, 70 m), Quay Market (90 x 18 m); interiors for tier A from interior_catalog; MS_OLD_TOWN station at -16 m with 2 exits; UG_OLDTOWN_DRAIN 3 x 3 m; interaction pivots and sockets for the VD-01 list; collision proxy dimensions; LOD1 ratio 0.45 and LOD2 0.12; budgets T4_urban.

## 4. Construction instructions / scripts
Write and run scripts 00, 01, 02 (VD-01 tiles only), 03, 05, 07, 08, 09 (station + drain), 14, 16, 17, 19, 20, 21 for these two chunks. Every script: argparse --chunks, seed from sub_seed, owned collections only, raise on validation failure.

## 5. Relevant API references
Blender 5.2 API https://docs.blender.org/api/5.2/ (bpy.types.Object, bmesh.ops, bpy.ops.export_scene.gltf); quick reference in `01_RESEARCH/BLENDER_PIPELINE_RESEARCH.md` s.19. Roblox (StreamingEnabled, MeshPart, Model.LevelOfDetail) via `01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md`.

## 6. Expected output files
09_BLENDER_PROJECTS/kits/KIT_MASONRY_OLD.blend; 09_BLENDER_PROJECTS/chunks/CH_C06_R08.blend and CH_C06_R09.blend; 19_EXPORTS/VD01/*.glb (studs); 05_WORLD_DATA/generated/placements_CH_C06_R08.json and _R09.json; 16_TESTING/reports/validate_*.json; renders 06_VISUAL_REFERENCES/20_BLENDER_BLUEPRINTS/TITAN_D03_VD01_*_RENDER_*.png from fixed cameras (aerial SE, square eye level, lane eye level, river from the bridge, station platform, section through VD_B01); BUILD_LOG entries.

## 7. Dependencies
Previous milestone accepted; data validation all PASS.

## 8. Quality requirements
Style guide and district palettes; budgets in lod_config.json; naming per BLENDER_CONSTRUCTION_GUIDE s.1; no real-world landmark copies.

## 9. Validation tests
19_validate_world.py PASS on both chunks; every tier-A room reachable (voxel flood fill); tris per 125 m cell <= 110k; every GLB <= 20k tris with 1 material and re-import bounds equal to x3.57; placements reference only exported asset ids; renders exist for the camera list.

## 10. Completion criteria
All outputs exist and validate; submission written per REVIEW_PROTOCOL.md; main session messaged with the paths to run S01-S13.

## 11. Troubleshooting
Booleans create n-gons: build openings by construction. Terrain seams: sample exact world coordinates. River z-fighting: carve terrain 0.3 m below the bank. Oversized GLB: split per module. Exporter TypeError on 5.3 option names: filter the kwargs.

## 12. Reporting
BUILD_LOG.md entry with exact commands and outputs; submission per REVIEW_PROTOCOL.md; update PROJECT_STATE, TASK_QUEUE, COMPLETED_TASKS, KNOWN_ISSUES, NEXT_ACTIONS, CHANGELOG; run gen_docs.py.
