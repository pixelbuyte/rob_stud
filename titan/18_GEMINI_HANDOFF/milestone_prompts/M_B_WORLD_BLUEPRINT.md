# Milestone B - World blueprint

**Status:** DONE 2026-12-01 (data v1.0, code maps, 35 images).

Prepend `18_GEMINI_HANDOFF/GEMINI_MASTER_PROMPT.md`. Phase dependencies: `05_WORLD_DATA/development_dependencies.json`.

## 1. Exact objective
Maintain the locked geography; extend datasets (generated building placements per chunk) without moving anything.

## 2. Required research references and input files
- `05_WORLD_DATA/*.json`
- `05_WORLD_DATA/tools/*.py`
- `06_VISUAL_REFERENCES/**`

## 3. Technical specifications
Edit JSON only with a DECISIONS entry; run derive_world.py, draw_maps.py, gen_docs.py; validation_report must be all PASS.

## 4. Construction instructions / scripts
Host Python 3.14 (py launcher) or Blender's Python; titan_lib is stdlib only.

## 5. Relevant API references
Blender 5.2 API https://docs.blender.org/api/5.2/ (bpy.types.Object, bmesh.ops, bpy.ops.export_scene.gltf); quick reference in `01_RESEARCH/BLENDER_PIPELINE_RESEARCH.md` s.19. Roblox (StreamingEnabled, MeshPart, Model.LevelOfDetail) via `01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md`.

## 6. Expected output files
Regenerated derived files and maps.

## 7. Dependencies
Previous milestone accepted; data validation all PASS.

## 8. Quality requirements
Style guide and district palettes; budgets in lod_config.json; naming per BLENDER_CONSTRUCTION_GUIDE s.1; no real-world landmark copies.

## 9. Validation tests
derived/validation_report.json all PASS; maps regenerated.

## 10. Completion criteria
Data and maps consistent; no unresolved references.

## 11. Troubleshooting
derive_world.py takes about 2 minutes (pure Python): run it in the background.

## 12. Reporting
BUILD_LOG.md entry with exact commands and outputs; submission per REVIEW_PROTOCOL.md; update PROJECT_STATE, TASK_QUEUE, COMPLETED_TASKS, KNOWN_ISSUES, NEXT_ACTIONS, CHANGELOG; run gen_docs.py.
