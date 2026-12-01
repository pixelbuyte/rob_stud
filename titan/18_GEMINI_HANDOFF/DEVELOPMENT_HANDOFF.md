# DEVELOPMENT HANDOFF — TITAN: ZERO FRONTIER (2026-12-01)

**State:** Milestones A (research) and B (world blueprint) complete. **Next: Milestone C, VD-01** (prompt:
`milestone_prompts/M_C_VALIDATION_DISTRICT.md`). No full-scale construction has started (owner rule).

## What a builder gets

| Need | File |
|---|---|
| How to start | `GEMINI_MASTER_PROMPT.md` + one milestone prompt |
| Rules, naming, pipeline, phases, checks | `04_TECHNICAL_DOCUMENTATION/BLENDER_CONSTRUCTION_GUIDE.md` |
| What the world is | `04_TECHNICAL_DOCUMENTATION/WORLD_DESIGN_BIBLE.md`, `DISTRICT_BREAKDOWN.md` (generated) |
| Buildings, kits, interiors | `ARCHITECTURE_AND_KIT_GUIDE.md`, `05_WORLD_DATA/building_catalog.json`, `interior_catalog.json`, `asset_registry.json` |
| Coordinates and geography | `05_WORLD_DATA/world_config.json`, `world_coordinates.json`, `district_manifest.json` (35 districts, 79 landmarks), `terrain_config.json`, `water_config.json`, `derived/heightmap_513.r16` |
| Transport and underground | `transportation_network.json` (25 roads, 10 bridges, 3 tunnels, 3 rail lines, cableways, runways, helipads, ports, parking), `underground_network.json` (3 metro lines, 15 stations, facilities, caverns) |
| Chunks and budgets | `world_chunks.json` (256, derived), `lod_config.json`, `collision_config.json`, `14_OPTIMIZATION/OPTIMIZATION_AND_STREAMING_BUDGETS.md` |
| Materials, interactions, animation, vegetation | `material_registry.json`, `interaction_registry.json` + `12_INTERACTIONS/INTERACTION_SPEC.md`, `animation_registry.json`, `vegetation_config.json` |
| Export | `export_config.json` |
| Validation district | `16_TESTING/VALIDATION_DISTRICT_SPEC.md`, `05_WORLD_DATA/districts/VD01_clock_hall_quarter.json` |
| Roblox side | `04_TECHNICAL_DOCUMENTATION/ROBLOX_INTEGRATION_GUIDE.md`, `15_GAME_ENGINE/ENGINE_DECISION_AND_RUNTIME_SPLIT.md` |
| Images | `06_VISUAL_REFERENCES/VISUAL_MASTER_INDEX.md`, `IMAGE_MANIFEST.json` |
| Shared code | `08_BLENDER_SCRIPTS/titan_lib/titan_world.py`; data tools in `05_WORLD_DATA/tools/` |
| Review loop | `REVIEW_PROTOCOL.md` |

## Per-region handoff (owner directive 3 s.21)
For each district the generated `DISTRICT_BREAKDOWN.md` section is the handoff sheet: bounds, area, elevation, grid refs,
adjacency, chunks, architecture, materials, palette, atmosphere, gameplay roles, quotas, landmarks with metre + stud
coordinates, metro, roads, images. `06_VISUAL_REFERENCES/DISTRICT_DESIGN_REGISTRY.json` tracks each district's visual
package status (most per-district sheets are still todo: see TASK_QUEUE T-IMG-*).

## What exists vs what does not (honest status)
- Exists and tested: world data v1.0 (15/15 validation checks PASS), derived heightmap/chunks/connector zones, 9 code
  maps + labelled satellite map, 35 AI images (32.5 credits), `titan_world.py` (run by the data tools), PoC wall GLB
  (headless Blender run OK: 44 tris, 3,620 B).
- Specified, not written: Blender scripts 00-21. Nothing has been imported into Roblox Studio. Import axis and metre
  factor are unverified (KI-001/KI-002). Precision at the map edge is unverified (KI-003). Terrain place size is
  unverified (KI-004).

## Requests to the main BLACKLINE session
1. Run Studio test **S01** (import `titan/19_EXPORTS/poc/TITAN_Wall_4x3p2_Door.glb`, measure size/orientation) and
   **S02** (precision probes) — both small, both unblock Milestone C decisions.
2. Decide when to add a TITAN place to the experience (D-013) and the Rojo container for TITAN data modules.
3. Commit `rob_stud/titan/` when convenient (this lane does not use git).
