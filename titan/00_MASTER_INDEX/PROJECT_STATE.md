# PROJECT STATE — TITAN: ZERO FRONTIER

_Last updated: 2026-12-01 by the Project Titan session (Claude). Update this file at the end of every session._

## One-line status
Milestone A (research) and B (world blueprint) **done**; Milestone C (VD-01 validation district) **next**. Nothing built
in Blender beyond one proof-of-concept wall; nothing imported into Roblox.

## Done (with evidence)
| Item | Evidence |
|---|---|
| Folder layout 00-19 + shared memory files | this folder; `FILE_MANIFEST.json` |
| Research: Roblox large-world constraints (71 sources) | `01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md` |
| Research: BLACKLINE reuse audit | `01_RESEARCH/BLACKLINE_REUSE_AUDIT.md` |
| Research: ~40 games, world-design lessons (110 sources) | `03_GAME_ANALYSIS/GAME_WORLD_DESIGN_LESSONS.md` |
| Research: Blender 5.2 pipeline + legal assets (PoC ran) | `01_RESEARCH/BLENDER_PIPELINE_RESEARCH.md`, `LEGAL_ASSET_RESOURCES.md` |
| Source register (272 rows) | `02_SOURCE_LIBRARY/SOURCE_REGISTER.csv` |
| Decisions D-001..D-015 (units, axes, grids, seed, truth, layout, images, runtime split, precision, chunks, importer, streaming, place, density, terrain) | `DECISIONS.md` |
| World data v1.0: 18 canonical JSON + derived world_chunks.json, chunks/heightmap/connector zones | `05_WORLD_DATA/`; validation `derived/validation_report.json` 15/15 PASS |
| 35 districts, 79 landmarks, 25 roads, 10 bridges, 3 rail lines, 3 metro lines / 15 stations, 356 assets, 77 interactions, 82 materials, 34 archetypes, 49 interiors | JSON files |
| Code-drawn maps (9) + labelled satellite map | `06_VISUAL_REFERENCES/**/TITAN_*_CODE_001.*`, `TITAN_WORLD_MASTER_LABELLED_001.*` |
| Higgsfield images: 35 generated, 34 accepted, 1 rejected for labels; **32.50 credits** (225.22 -> 192.72) | `06_VISUAL_REFERENCES/IMAGE_MANIFEST.json`, `IMAGE_PLAN.md` |
| Specs: world bible, district breakdown, architecture/kit, Blender guide, Roblox guide, budgets, interactions, engine split | `04_`, `12_`, `14_`, `15_` |
| Validation district spec + data (VD-01) | `16_TESTING/VALIDATION_DISTRICT_SPEC.md`, `05_WORLD_DATA/districts/VD01_clock_hall_quarter.json` |
| Handoff: master prompt, development handoff, review protocol, milestone prompts A-I | `18_GEMINI_HANDOFF/` |

## Tested
- `titan_lib/titan_world.py` + `derive_world.py` + `draw_maps.py` + `gen_docs.py` + `label_satellite.py`: ran on host
  Python 3.14 on 2026-12-01.
- `08_BLENDER_SCRIPTS/poc/poc_modular_wall_export.py`: ran in Blender 5.2.0 LTS headless; output
  `19_EXPORTS/poc/TITAN_Wall_4x3p2_Door.glb` (44 tris, 3,620 B, 0 non-manifold, 0 n-gons). Not yet imported to Studio.

## Not done / unverified
See `KNOWN_ISSUES.md` (KI-001..KI-008) and `TASK_QUEUE.json`.

## Next
`NEXT_ACTIONS.md`.
