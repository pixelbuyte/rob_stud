# Research coverage matrix (2026-12-01)

Status: **done** (sourced, in a research doc) / **partial** / **open** (question recorded) / **n/a**.
Source counts: Roblox 71 (RBX-), games 110 (GAME-), Blender + licences (BLD-/LIC-); merged in `02_SOURCE_LIBRARY/SOURCE_REGISTER.csv`.

| Topic (directive 2 s.5 / brief) | Status | Where | Open questions |
|---|---|---|---|
| Roblox streaming (StreamingEnabled, modes, radii, SLIM) | done | ROBLOX_LARGE_WORLD_CONSTRAINTS s.1, s.10.3-10.4 | S05, S11 measurements |
| Coordinate precision far from origin | partial | idem s.2 | only community evidence; S02 |
| Terrain (voxel limits, Expanded Terrain, water) | partial | idem s.3 | place size at 64 km2 (S03), client status of Expanded Terrain |
| MeshParts, collision fidelity, textures, import limits | done | idem s.4, s.9; BLENDER_PIPELINE_RESEARCH s.17 | extras survival, Draco |
| Performance / memory budgets / server limits | done (official example + inferred budgets) | idem s.5, s.10.6-10.7 | real numbers from VD-01 |
| Lighting, weather | done | idem s.6 | mobile A/B (S12) |
| Vehicles + streaming | done | idem s.7 | S06-style drive test |
| Large Roblox worlds (examples) | partial | idem s.8 | community-documented only |
| BLACKLINE reusable systems | done | BLACKLINE_REUSE_AUDIT | importer factor (KI-002) |
| Game world design (~40 games) | done/partial | GAME_WORLD_DESIGN_LESSONS | map sizes for Fortnite, GTA V, Tarkov, HLL, Wildlands (KI-009) |
| Destruction systems (BF, Siege, Finals, Teardown) | done | idem | — |
| Open-world craft (landmarks, lanes, density) | done | idem | — |
| Blender 5.2 automation (bpy, bmesh, GN, linking, export) | done (PoC executed) | BLENDER_PIPELINE_RESEARCH | asymmetric axis probe |
| Procedural roads/buildings/terrain in Blender | done (methods) | idem s.3, s.7, s.8 | implementation in Milestone C |
| LOD / collision / validation automation | done (methods) | idem s.11-15 | — |
| Legal asset sources | done | LEGAL_ASSET_RESOURCES | Roblox Terms read by the owner (KI-010) |
| Architecture proportions (doors, stairs, rooms) | done (BLACKLINE measured sizes + standard practice) | DECISIONS D-001, building_catalog rules | — |
| Engine comparison (UE5/Unity/Godot) | done (scope: alternatives only, platform fixed) | 15_GAME_ENGINE | — |
| AI-assisted 3D (image models, Gemini capabilities) | partial | IMAGE_PLAN (model comparison); GEMINI_MASTER_PROMPT assumes file-based workflow | Gemini's Blender access not established: scripts + headless commands are the path |
