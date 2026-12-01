# Milestone G - Progressive district completion

**Status:** Waves by build_priority.

Prepend `18_GEMINI_HANDOFF/GEMINI_MASTER_PROMPT.md`. Phase dependencies: `05_WORLD_DATA/development_dependencies.json`.

## 1. Exact objective
Replace blockout with finished districts in priority order, reaching 120 then 220 tier-A buildings.

## 2. Required research references and input files
- `district_manifest.json (priorities, quotas)`
- `04_TECHNICAL_DOCUMENTATION/DISTRICT_BREAKDOWN.md`

## 3. Technical specifications
Same as D, per district.

## 4. Construction instructions / scripts
Same pipeline.

## 5. Relevant API references
Blender 5.2 API https://docs.blender.org/api/5.2/ (bpy.types.Object, bmesh.ops, bpy.ops.export_scene.gltf); quick reference in `01_RESEARCH/BLENDER_PIPELINE_RESEARCH.md` s.19. Roblox (StreamingEnabled, MeshPart, Model.LevelOfDetail) via `01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md`.

## 6. Expected output files
Per-district outputs, renders and submissions.

## 7. Dependencies
Previous milestone accepted; data validation all PASS.

## 8. Quality requirements
Style guide and district palettes; budgets in lod_config.json; naming per BLENDER_CONSTRUCTION_GUIDE s.1; no real-world landmark copies.

## 9. Validation tests
Per district: validation PASS and review ACCEPTED.

## 10. Completion criteria
Wave targets met.

## 11. Troubleshooting
Variety: enforce the five-axis no-identical-neighbour rule.

## 12. Reporting
BUILD_LOG.md entry with exact commands and outputs; submission per REVIEW_PROTOCOL.md; update PROJECT_STATE, TASK_QUEUE, COMPLETED_TASKS, KNOWN_ISSUES, NEXT_ACTIONS, CHANGELOG; run gen_docs.py.
