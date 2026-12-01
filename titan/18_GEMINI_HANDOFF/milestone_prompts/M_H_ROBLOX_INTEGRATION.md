# Milestone H - Roblox integration (main session leads)

**Status:** Runs alongside D-G.

Prepend `18_GEMINI_HANDOFF/GEMINI_MASTER_PROMPT.md`. Phase dependencies: `05_WORLD_DATA/development_dependencies.json`.

## 1. Exact objective
Runtime systems: streaming bootstrap, chunk placer, ElevatorService, Train/CableCar services, swim/dive/wade, traversal, world HUD, weather/time, audio zones, vehicles.

## 2. Required research references and input files
- `04_TECHNICAL_DOCUMENTATION/ROBLOX_INTEGRATION_GUIDE.md`
- `15_GAME_ENGINE/ENGINE_DECISION_AND_RUNTIME_SPLIT.md`
- `12_INTERACTIONS/INTERACTION_SPEC.md`

## 3. Technical specifications
The main session owns src/ and Studio; TITAN specifies the data converters and reviews behaviour against the specs.

## 4. Construction instructions / scripts
Luau in the BLACKLINE repo (not in titan/).

## 5. Relevant API references
Blender 5.2 API https://docs.blender.org/api/5.2/ (bpy.types.Object, bmesh.ops, bpy.ops.export_scene.gltf); quick reference in `01_RESEARCH/BLENDER_PIPELINE_RESEARCH.md` s.19. Roblox (StreamingEnabled, MeshPart, Model.LevelOfDetail) via `01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md`.

## 6. Expected output files
Systems and tests in the main repo.

## 7. Dependencies
Previous milestone accepted; data validation all PASS.

## 8. Quality requirements
Style guide and district palettes; budgets in lod_config.json; naming per BLENDER_CONSTRUCTION_GUIDE s.1; no real-world landmark copies.

## 9. Validation tests
Studio tests per system.

## 10. Completion criteria
Systems pass on VD-01 / Milestone D content.

## 11. Troubleshooting
Fix the small-arena couplings listed in the audit first.

## 12. Reporting
BUILD_LOG.md entry with exact commands and outputs; submission per REVIEW_PROTOCOL.md; update PROJECT_STATE, TASK_QUEUE, COMPLETED_TASKS, KNOWN_ISSUES, NEXT_ACTIONS, CHANGELOG; run gen_docs.py.
