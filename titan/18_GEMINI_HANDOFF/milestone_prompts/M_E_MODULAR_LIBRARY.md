# Milestone E - Modular production library

**Status:** Parallel with D, after C.

Prepend `18_GEMINI_HANDOFF/GEMINI_MASTER_PROMPT.md`. Phase dependencies: `05_WORLD_DATA/development_dependencies.json`.

## 1. Exact objective
Build the remaining kit families, furniture, street furniture, road/rail/tunnel kits, vegetation species, static vehicles, materials and trim sheets from asset_registry priority 1-2.

## 2. Required research references and input files
- `05_WORLD_DATA/asset_registry.json`
- `material_registry.json`
- `interaction_registry.json`
- `01_RESEARCH/LEGAL_ASSET_RESOURCES.md (CC0 sources only unless approved)`

## 3. Technical specifications
Per asset row: dims, origin, materials, LOD, collision, interactive parts. CC0 textures (Poly Haven via its API, ambientCG) allowed; record each in 10_MATERIALS/TEXTURE_SOURCES.csv with its licence.

## 4. Construction instructions / scripts
Asset factories per category, batch export, asset validation.

## 5. Relevant API references
Blender 5.2 API https://docs.blender.org/api/5.2/ (bpy.types.Object, bmesh.ops, bpy.ops.export_scene.gltf); quick reference in `01_RESEARCH/BLENDER_PIPELINE_RESEARCH.md` s.19. Roblox (StreamingEnabled, MeshPart, Model.LevelOfDetail) via `01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md`.

## 6. Expected output files
19_EXPORTS/kits/<family>/*.glb, kit .blends, 07_ASSET_DATABASE/asset_status.json (built / validated / exported / uploaded).

## 7. Dependencies
Previous milestone accepted; data validation all PASS.

## 8. Quality requirements
Style guide and district palettes; budgets in lod_config.json; naming per BLENDER_CONSTRUCTION_GUIDE s.1; no real-world landmark copies.

## 9. Validation tests
Every asset passes validation; registry status updated.

## 10. Completion criteria
Library covers priority 1-2 rows.

## 11. Troubleshooting
Licences: never NC, ND, SA or Editorial.

## 12. Reporting
BUILD_LOG.md entry with exact commands and outputs; submission per REVIEW_PROTOCOL.md; update PROJECT_STATE, TASK_QUEUE, COMPLETED_TASKS, KNOWN_ISSUES, NEXT_ACTIONS, CHANGELOG; run gen_docs.py.
