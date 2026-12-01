# MASTER INDEX

| Folder | Contents | Key files |
|---|---|---|
| `00_MASTER_INDEX/` | Shared memory | README, MASTER_INDEX, PROJECT_BIBLE, PROJECT_STATE, RESEARCH_INDEX, DECISIONS, CHANGELOG, TASK_QUEUE.json, COMPLETED_TASKS.json, KNOWN_ISSUES, ASSET_MANIFEST.json, FILE_MANIFEST.json (generated), NEXT_ACTIONS, OWNER_DIRECTIVES (verbatim), TITAN_SESSION_BRIEF |
| `01_RESEARCH/` | Technical research | ROBLOX_LARGE_WORLD_CONSTRAINTS, BLACKLINE_REUSE_AUDIT, BLENDER_PIPELINE_RESEARCH, LEGAL_ASSET_RESOURCES, RESEARCH_COVERAGE_MATRIX |
| `02_SOURCE_LIBRARY/` | Sources | SOURCE_REGISTER.csv (merged), sources_roblox/games/blender_assets.csv |
| `03_GAME_ANALYSIS/` | Game research | GAME_WORLD_DESIGN_LESSONS.md |
| `04_TECHNICAL_DOCUMENTATION/` | Specs | WORLD_DESIGN_BIBLE, DISTRICT_BREAKDOWN (generated), ARCHITECTURE_AND_KIT_GUIDE, BLENDER_CONSTRUCTION_GUIDE, ROBLOX_INTEGRATION_GUIDE |
| `05_WORLD_DATA/` | Machine-readable world (truth) | 18 canonical JSON, world_chunks.json, derived/, districts/VD01_clock_hall_quarter.json, tools/ (bootstrap, derive, draw, label, gen_docs) |
| `06_VISUAL_REFERENCES/` | Maps and images | VISUAL_MASTER_INDEX, IMAGE_PLAN, IMAGE_MANIFEST.json, image_prompts.json, DISTRICT_DESIGN_REGISTRY.json, CONTACT_SHEET_001, owner_examples/, 00_MASTER_WORLD ... 21_ROBLOX_IMPLEMENTATION |
| `07_ASSET_DATABASE/` | Asset status, Roblox ids (future) | (asset rows live in 05_WORLD_DATA/asset_registry.json) |
| `08_BLENDER_SCRIPTS/` | Blender code | titan_lib/titan_world.py, poc/poc_modular_wall_export.py; scripts 00-21 to be written |
| `09_BLENDER_PROJECTS/` | .blend files | (none yet) |
| `10_MATERIALS/`, `11_TEXTURES/` | Material/texture sources | (none yet) |
| `12_INTERACTIONS/` | Interaction spec | INTERACTION_SPEC.md |
| `13_ANIMATIONS/` | Animation exports | (none yet; registry in 05) |
| `14_OPTIMIZATION/` | Budgets | OPTIMIZATION_AND_STREAMING_BUDGETS.md |
| `15_GAME_ENGINE/` | Engine decision | ENGINE_DECISION_AND_RUNTIME_SPLIT.md |
| `16_TESTING/` | Tests | VALIDATION_DISTRICT_SPEC.md (VD-01, S01-S13) |
| `17_DEVELOPMENT_LOGS/` | Logs | DEVLOG_2026-12-01.md, BUILD_LOG.md |
| `18_GEMINI_HANDOFF/` | Construction handoff | GEMINI_MASTER_PROMPT, DEVELOPMENT_HANDOFF, REVIEW_PROTOCOL, milestone_prompts/M_A..M_I |
| `19_EXPORTS/` | Exports | poc/TITAN_Wall_4x3p2_Door.glb |

Owner directive deliverable map (directive 1 s.19 / directive 2 s.25 / directive 3 s.21) -> files: game design document
= WORLD_DESIGN_BIBLE; master map = TITAN_WORLD_MASTER_CODE_001 + LABELLED_001; district breakdown = DISTRICT_BREAKDOWN;
coordinate/elevation system = DECISIONS + world_config + world_coordinates + terrain_config + ELEVATION_CODE_001;
architectural guide + building/interior specs = ARCHITECTURE_AND_KIT_GUIDE + building/interior catalogs; asset inventory
= asset_registry; interaction specs = INTERACTION_SPEC + interaction_registry; transport plan = transportation_network +
TRANSPORT_CODE_001; procedural strategy = BLENDER_CONSTRUCTION_GUIDE s.2-3 + ARCHITECTURE_AND_KIT_GUIDE s.3;
world data = 05_WORLD_DATA; Blender plan = BLENDER_CONSTRUCTION_GUIDE; optimization = 14_OPTIMIZATION; engine plan =
ROBLOX_INTEGRATION_GUIDE + 15_GAME_ENGINE; visual collection = VISUAL_MASTER_INDEX; roadmap = development_dependencies +
milestone prompts; master prompt = GEMINI_MASTER_PROMPT; validation framework = VALIDATION_DISTRICT_SPEC + construction
guide s.4; legal resources = LEGAL_ASSET_RESOURCES; review protocol = REVIEW_PROTOCOL.
