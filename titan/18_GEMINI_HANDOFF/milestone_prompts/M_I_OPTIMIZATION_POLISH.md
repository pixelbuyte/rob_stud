# Milestone I - Optimization and polish

**Status:** Continuous; final pass before release.

Prepend `18_GEMINI_HANDOFF/GEMINI_MASTER_PROMPT.md`. Phase dependencies: `05_WORLD_DATA/development_dependencies.json`.

## 1. Exact objective
Hit budgets on all device tiers; visual consistency; usability.

## 2. Required research references and input files
- `14_OPTIMIZATION/OPTIMIZATION_AND_STREAMING_BUDGETS.md`
- `05_WORLD_DATA/lod_config.json`
- `05_WORLD_DATA/collision_config.json`

## 3. Technical specifications
Profile per cell; reduce draw items, tris and lights; SLIM coverage; texture sizes.

## 4. Construction instructions / scripts
Budget audit scripts in Blender + Studio profiling (main session).

## 5. Relevant API references
Blender 5.2 API https://docs.blender.org/api/5.2/ (bpy.types.Object, bmesh.ops, bpy.ops.export_scene.gltf); quick reference in `01_RESEARCH/BLENDER_PIPELINE_RESEARCH.md` s.19. Roblox (StreamingEnabled, MeshPart, Model.LevelOfDetail) via `01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md`.

## 6. Expected output files
Budget reports per chunk.

## 7. Dependencies
Previous milestone accepted; data validation all PASS.

## 8. Quality requirements
Style guide and district palettes; budgets in lod_config.json; naming per BLENDER_CONSTRUCTION_GUIDE s.1; no real-world landmark copies.

## 9. Validation tests
All cells within tier budgets; P50 frame targets met on test devices.

## 10. Completion criteria
Release checklist signed off.

## 11. Troubleshooting
Do not optimise before content is final: only after the G waves.

## 12. Reporting
BUILD_LOG.md entry with exact commands and outputs; submission per REVIEW_PROTOCOL.md; update PROJECT_STATE, TASK_QUEUE, COMPLETED_TASKS, KNOWN_ISSUES, NEXT_ACTIONS, CHANGELOG; run gen_docs.py.
