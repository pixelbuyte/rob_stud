# Milestone A - Research foundation

**Status:** DONE 2026-12-01. Re-open only to extend research.

Prepend `18_GEMINI_HANDOFF/GEMINI_MASTER_PROMPT.md`. Phase dependencies: `05_WORLD_DATA/development_dependencies.json`.

## 1. Exact objective
Keep the research library current: Roblox large-world constraints, BLACKLINE reuse audit, game lessons, Blender pipeline, legal assets.

## 2. Required research references and input files
- `01_RESEARCH/*.md`
- `03_GAME_ANALYSIS/GAME_WORLD_DESIGN_LESSONS.md`
- `02_SOURCE_LIBRARY/SOURCE_REGISTER.csv`
- `01_RESEARCH/RESEARCH_COVERAGE_MATRIX.md`

## 3. Technical specifications
Each new finding: claim, source id, reliability class, date, software version, relevance. Add rows to sources_*.csv, then run gen_docs.py.

## 4. Construction instructions / scripts
Web research; no Blender.

## 5. Relevant API references
Blender 5.2 API https://docs.blender.org/api/5.2/ (bpy.types.Object, bmesh.ops, bpy.ops.export_scene.gltf); quick reference in `01_RESEARCH/BLENDER_PIPELINE_RESEARCH.md` s.19. Roblox (StreamingEnabled, MeshPart, Model.LevelOfDetail) via `01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md`.

## 6. Expected output files
Updated research docs and register rows.

## 7. Dependencies
Previous milestone accepted; data validation all PASS.

## 8. Quality requirements
Style guide and district palettes; budgets in lod_config.json; naming per BLENDER_CONSTRUCTION_GUIDE s.1; no real-world landmark copies.

## 9. Validation tests
Every claim has a source id; contradictions listed; coverage matrix updated.

## 10. Completion criteria
Open questions in the matrix answered or moved to KNOWN_ISSUES / Studio tests.

## 11. Troubleshooting
Sites that block automated fetches: record as Unverified, never guess.

## 12. Reporting
BUILD_LOG.md entry with exact commands and outputs; submission per REVIEW_PROTOCOL.md; update PROJECT_STATE, TASK_QUEUE, COMPLETED_TASKS, KNOWN_ISSUES, NEXT_ACTIONS, CHANGELOG; run gen_docs.py.
