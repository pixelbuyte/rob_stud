# Milestone D - Complete prototype district

**Status:** After C passes S01-S10.

Prepend `18_GEMINI_HANDOFF/GEMINI_MASTER_PROMPT.md`. Phase dependencies: `05_WORLD_DATA/development_dependencies.json`.

## 1. Exact objective
Extend VD-01 to all of D03 Old Town plus the D01 Union Plaza slice (plaza, Titan Spire lobby, Concourse Below entrance, Union Plaza metro interchange) at shippable quality: 30 tier-A buildings.

## 2. Required research references and input files
- `Everything C used`
- `district_manifest D01/D03/D22`
- `underground_network UG_CONCOURSE_BELOW`
- `Studio test results from C (16_TESTING/results/)`

## 3. Technical specifications
Apply C's measured fixes (axis, scale, budgets). Lighting presets for day/night/rain renders. Destruction states for glass and doors.

## 4. Construction instructions / scripts
Generalise C's scripts to any chunk list; add 06 (bridges), 10 (street trees), 11 (props), 13 (materials), 15 (flags), 18 (render lighting).

## 5. Relevant API references
Blender 5.2 API https://docs.blender.org/api/5.2/ (bpy.types.Object, bmesh.ops, bpy.ops.export_scene.gltf); quick reference in `01_RESEARCH/BLENDER_PIPELINE_RESEARCH.md` s.19. Roblox (StreamingEnabled, MeshPart, Model.LevelOfDetail) via `01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md`.

## 6. Expected output files
Chunks covering D03 and the D01 slice, GLBs, placements, renders (day/night/rain from fixed cameras).

## 7. Dependencies
Previous milestone accepted; data validation all PASS.

## 8. Quality requirements
Style guide and district palettes; budgets in lod_config.json; naming per BLENDER_CONSTRUCTION_GUIDE s.1; no real-world landmark copies.

## 9. Validation tests
As C, plus visual review against the style guide and district palettes.

## 10. Completion criteria
Main session confirms the district plays: traversal, interactions, metro, mobile performance within budget.

## 11. Troubleshooting
Scope creep: stay inside the listed districts.

## 12. Reporting
BUILD_LOG.md entry with exact commands and outputs; submission per REVIEW_PROTOCOL.md; update PROJECT_STATE, TASK_QUEUE, COMPLETED_TASKS, KNOWN_ISSUES, NEXT_ACTIONS, CHANGELOG; run gen_docs.py.
