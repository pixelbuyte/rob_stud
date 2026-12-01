# Milestone F - Full-world blockout

**Status:** After D's pipeline is stable.

Prepend `18_GEMINI_HANDOFF/GEMINI_MASTER_PROMPT.md`. Phase dependencies: `05_WORLD_DATA/development_dependencies.json`.

## 1. Exact objective
All 256 chunks at blockout detail: terrain tiles, water, roads, bridges, building masses coloured by tier, landmark masses, metro tunnels as boxes.

## 2. Required research references and input files
- `All world data`

## 3. Technical specifications
Blockout masses only; budgets far below limits; one top-down orthographic render per chunk.

## 4. Construction instructions / scripts
Batch runner over chunk ids with resume; one Blender process per chunk.

## 5. Relevant API references
Blender 5.2 API https://docs.blender.org/api/5.2/ (bpy.types.Object, bmesh.ops, bpy.ops.export_scene.gltf); quick reference in `01_RESEARCH/BLENDER_PIPELINE_RESEARCH.md` s.19. Roblox (StreamingEnabled, MeshPart, Model.LevelOfDetail) via `01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md`.

## 6. Expected output files
256 chunk .blends, blockout GLBs, an orthographic world render to compare with TITAN_WORLD_MASTER_CODE_001.

## 7. Dependencies
Previous milestone accepted; data validation all PASS.

## 8. Quality requirements
Style guide and district palettes; budgets in lod_config.json; naming per BLENDER_CONSTRUCTION_GUIDE s.1; no real-world landmark copies.

## 9. Validation tests
Overlay check: Blender ortho render vs code master map, max positional error 5 m.

## 10. Completion criteria
Whole world walkable in blockout in Studio (main session).

## 11. Troubleshooting
Memory: one chunk per process; purge orphans.

## 12. Reporting
BUILD_LOG.md entry with exact commands and outputs; submission per REVIEW_PROTOCOL.md; update PROJECT_STATE, TASK_QUEUE, COMPLETED_TASKS, KNOWN_ISSUES, NEXT_ACTIONS, CHANGELOG; run gen_docs.py.
