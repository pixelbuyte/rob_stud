# TITAN — Blender Construction Guide v1.0 (2026-12-01)

For the AI or person building TITAN in Blender (Claude via `blender --background` / Blender MCP, or Gemini via the
same scripts). Read `00_MASTER_INDEX/PROJECT_STATE.md` and `DECISIONS.md` first. Evidence for every API claim:
`01_RESEARCH/BLENDER_PIPELINE_RESEARCH.md` (Blender **5.2.0 LTS**, glTF exporter 5.2.39, verified on this machine).

## 0. Ground rules

1. **Data first.** Every script reads `05_WORLD_DATA/*.json` through `08_BLENDER_SCRIPTS/titan_lib/titan_world.py`
   (stdlib only; works in Blender's Python). Never hard-code a coordinate that exists in the data.
2. **Units:** 1 BU = 1 m, Z up, X east, Y north. Assets: origin bottom-centre, front faces -Y. Export multiplies by
   3.57 (studs) — `export_config.json`.
3. **One chunk per .blend** (`09_BLENDER_PROJECTS/chunks/CH_Ccc_Rrr.blend`), chunk origin = chunk centre at z 0;
   kits live in `09_BLENDER_PROJECTS/kits/KIT_<FAMILY>.blend` and are **linked** (not appended) into chunks.
4. **Deterministic:** `random.Random(titan_world.sub_seed(<generator>, <chunk or entity id>))`. No unseeded random.
5. **Restartable, non-destructive:** a script only deletes/rebuilds collections it owns (`COL_<CHUNK>_<GROUP>` with
   custom property `titan_owner=<script>`); hand-made content in other collections survives.
6. **Headless and fail-loud:** `blender --background --factory-startup --python-exit-code 1 --python <script> -- <args>`.
   Scripts raise on validation failure so the exit code is non-zero.
7. **Incremental saves + log:** after each successful step save `<file>.blend` and `<file>_<YYYYMMDD_HHMM>.blend1`
   copy, append a line to `17_DEVELOPMENT_LOGS/BUILD_LOG.md` (date, script, args, result, counts, tris), and update
   `00_MASTER_INDEX/PROJECT_STATE.md`.
8. **Never claim** a render, export or test that did not run. Record failures honestly in `KNOWN_ISSUES.md`.
9. **Studio-verified export rules (D-016, 2026-12-01):** studs-in-GLB import 1:1; `bpy.context.scene.name = <ASSET_ID>`
   before export (becomes the Roblox root name); no glTF extras (dropped on import) - metadata lives in placement
   JSON; after creating objects through `bpy.data`, call `view_layer.update()` and assert the selection count before a
   `use_selection=True` export, or the GLB is silently empty (KI-011).
10. **API version:** cite `https://docs.blender.org/api/5.2/`. Build glTF kwargs by filtering against
   `bpy.ops.export_scene.gltf.get_rna_type().properties.keys()` (5.3 renamed options). GN modifier inputs in 5.2:
   `mod.properties.inputs.<id>.value`.

## 1. Naming (all files)

| Thing | Pattern | Example |
|---|---|---|
| Script | `NN_verb_noun.py` | `07_generate_buildings.py` |
| Chunk file | `CH_Ccc_Rrr.blend` | `CH_C06_R09.blend` |
| Kit file | `KIT_<FAMILY>.blend` | `KIT_MASONRY_OLD.blend` |
| Collection | `COL_<CHUNK|KIT>_<GROUP>` | `COL_CH_C06_R09_BUILDINGS` |
| Object | `<ASSET or ENTITY>[_LOD1|_LOD2|_COL]` | `MASONRY_OLD_WALL_WINDOW_2M_LOD1` |
| Building entity | `<CHUNK>_B<nnn>` or VD id | `VD_B01` |
| Mesh data | `ME_<object>` | `ME_VD_B01_SHELL` |
| Material | `M_<NAME>` (registry `MAT_<NAME>`) | `M_BRICK_OCHRE` |
| Empty / socket | `S_<Name>` | `S_Hinge`, `S_Prompt`, `S_Left` |
| Export | `<ASSET_ID>.glb` | `AS_MASONRY_OLD_WALL_DOOR_2M.glb` |
| Render | `TITAN_<scope>_<view>_<nnn>.png` | `TITAN_D03_VD01_AERIAL_RENDER_001.png` |

Custom properties on objects: `titan_id`, `titan_asset`, `titan_chunk`, `titan_tier`, `titan_interact`,
`titan_pivot`, `titan_collision` (Box/Hull/none), `titan_lod` (0/1/2). Exported with `export_extras=True`.

## 2. Script pipeline (`08_BLENDER_SCRIPTS/`) — status: specified, **not yet written** (except the PoC)

| Script | Phase | Input | Output | Status |
|---|---|---|---|---|
| `titan_lib/titan_world.py` | all | JSON | API | **written, tested on host Python** (drives derive/draw tools) |
| `poc/poc_modular_wall_export.py` | 7/16 | — | `19_EXPORTS/poc/TITAN_Wall_4x3p2_Door.glb` | **ran OK** 2026-12-01 (44 tris, 3,620 B, 0 non-manifold) |
| `00_initialize_project.py` | 1 | world_config | folder tree, empty chunk .blends, scene units | todo |
| `01_validate_environment.py` | 1 | — | report: Blender version, exporter options, titan_lib import | todo |
| `02_generate_terrain.py` | 2 | heightmap_513.r16 or TerrainField | per-chunk terrain tiles (16 per chunk, 125 m, <= 8k tris) | todo |
| `03_generate_water.py` | 2 | water_config | sea/lake planes, river ribbons, flood planes, falls | todo |
| `04_generate_districts.py` | 3 | district_manifest | boundary curves, debug ground tint, landmark empties | todo |
| `05_generate_roads.py` | 4 | transportation_network | road ribbons from polylines + street grids, intersections | todo |
| `06_generate_bridges.py` | 4 | bridges/tunnels | bridge decks/piers/towers, portals | todo |
| `07_generate_buildings.py` | 5/7 | building_catalog, asset_registry, districts/*.json | blockout masses, then kit-assembled shells | todo |
| `08_generate_interiors.py` | 8 | interior_catalog | floor plates, walls, doors, stairs, furniture sets | todo |
| `09_generate_underground.py` | 9 | underground_network | stations, tunnels, mall, drains, caverns | todo |
| `10_generate_vegetation.py` | 12 | vegetation_config | instance point sets (data) + preview instances | todo |
| `11_generate_props.py` | 10 | asset_registry | prop kit meshes | todo |
| `12_generate_vehicles.py` | 10 | asset_registry (vehicle) | vehicle shells with separated wheels/doors | todo |
| `13_generate_materials.py` | 11 | material_registry | M_* node materials, trim sheets | todo |
| `14_prepare_interactions.py` | 13 | interaction_registry | pivots, S_ sockets, titan_interact props | todo |
| `15_prepare_animations.py` | 13 | animation_registry | bone rigs for cloth/flags only | todo |
| `16_generate_collision.py` | 15 | collision_config | `_COL` proxies + JSON box dims | todo |
| `17_generate_lods.py` | 15 | lod_config | `_LOD1/_LOD2` via Decimate (ratio 0.45 / 0.12) | todo |
| `18_setup_lighting.py` | 14 | district atmosphere | preview lighting rigs (not exported) | todo |
| `19_validate_world.py` | 17 | everything | validation report (see s.4) | todo |
| `20_render_previews.py` | 17 | chunk | consistent camera renders for the visual library | todo |
| `21_export_world.py` | 16 | export_config | per-asset GLBs + placements_<chunk>.json | todo |

## 3. Phases (owner directive 1 s.15). Each: objective / files / specs / Python / deps / outputs / validation / done / common errors

**Phase 1 — Project initialization.** Objective: folder tree, empty chunk files, kits, scene settings (metric, scale 1,
Z up). Files: `00_initialize_project.py`, `01_validate_environment.py`. Python: `bpy.ops.wm.read_factory_settings(use_empty=True)`,
`scene.unit_settings.system='METRIC'`, `scale_length=1`. Deps: none. Outputs: 256 empty `CH_*.blend` (create lazily: only
chunks with build_priority <= current milestone), `BUILD_LOG.md`. Validation: env report lists Blender 5.2.x and the glTF
options. Done: env report saved, PROJECT_STATE updated. Errors: Windows path spaces (quote paths); `--factory-startup` missing
lets user add-ons change behaviour.

**Phase 2 — Terrain, rivers, coast, water.** Objective: terrain tiles per chunk from the heightmap; water surfaces.
Specs: 125 m tiles, vertex spacing 4 m in urban/flat tiles (or flat plane where the district flattens), 8 m in wild;
<= 8k tris per tile; edges stitched (shared border vertices sampled from the same field). Water: sea plane z=0 to the
world edge, lake z=285, river ribbons following `path` with surface z, flood plane z=1.6 in its polygon. Python: bmesh grid
+ `titan_world.terrain().elevation(x,y)` or bilinear from `read_heightmap_r16`. Deps: P1. Outputs: `COL_<CHUNK>_TERRAIN`,
`COL_<CHUNK>_WATER`. Validation: max seam gap 0.01 m; no tile > 20k tris; water never below terrain inside lakes. Done:
VD-01 chunks first. Errors: float drift at chunk borders (sample on exact world coords, not chunk-local).

**Phase 3 — Districts and layout.** Objective: district boundary curves, landmark empties (with dims as empty size),
debug tints. Deps: P1. Validation: every landmark empty within its district (same check as `derive_world.py`).

**Phase 4 — Roads, highways, bridges.** Objective: road ribbons from polylines (class width from `road_classes`),
street grids per `street_grids` (seeded), intersections as kit pieces, bridge decks at given deck heights, tunnel
portals. Python: curve + array, or bmesh ribbon sweeping with terrain conform; GN allowed but realize per tile before
export. Validation: grade <= 8 % on HWY/ART, <= 12 % on LOC/LANE (except switchback roads), bridge clearance over water
>= values in `bridges`. Errors: self-intersecting ribbons at tight curves (fillet radius >= 2x width).

**Phase 5 — Large-scale blockout.** Objective: every building footprint as a block with correct height and tier colour
(A green / B yellow / C orange / D grey). Generic footprints come from the block generator writing
`05_WORLD_DATA/generated/buildings_<chunk>.json` (stable, reviewable). Validation: no footprint in road ROW, min 3 m
between non-party-wall buildings, per-cell triangle budget (`lod_config.budget_tiers`). Done: Milestone F for all chunks.

**Phase 6 — Playable prototype district.** VD-01 first (`16_TESTING/VALIDATION_DISTRICT_SPEC.md`), then Milestone D
(full D03 + D01 slice). Objective: complete exteriors, interiors for tier-A, underground station, interactions prepared,
exported, placed in Studio by the main session, tested. Deps: P2, P4, P7, P8.

**Phase 7 — Modular building generation.** Objective: kit families (`asset_registry` building_module rows: 17 families x 9
modules + floors/roofs), then the building assembler: footprint -> facade rhythm (bays of 2/4 m) -> floors -> roof type ->
openings from archetype rules. Python: bmesh module factories (beveled edges 0.02 m, one material per module via trim
sheet). Validation: modules tile without gaps on the 1 m grid; door opening clear width >= 1.0 m; one material slot.
Errors: n-gons from boolean openings (build openings by construction, not booleans).

**Phase 8 — Interiors.** Objective: floor plates from `interior_catalog` templates; stair/elevator cores; furniture sets;
lights. Rules: min room 2.4 x 2.4 m, ceiling >= 2.7 m, 0.9 m clear path between doors, every door leads somewhere.
Validation: capsule test (0.6 m radius, 1.5 m tall) path-finds from the entrance to every room and to the roof hatch
(navmesh-free check: 0.25 m voxel flood fill on the floor plate). Errors: stairs too steep (rise 0.175, run 0.28).

**Phase 9 — Underground.** Objective: metro tunnels (twin box 9.6 x 6.2 m), stations (island platform 120 m), concourse
mall, culvert, sewer, garages, caverns. Levels from `world_config.underground_levels`, relative to local street level.
Validation: portals meet the surface exactly; clearance 2.6 m in passages.

**Phase 10 — Vehicles, transport assets, props.** Objective: vehicle shells with separated wheels/doors/steering
(pivots on axles/hinges), metro and mainline cars, cable cabin, boats; prop library. Validation: <= 20k tris per mesh,
vehicle parts <= 60 when assembled in Roblox.

**Phase 11 — Materials and detail.** Objective: `M_*` materials from `material_registry` (base colour, roughness,
metalness; 512 px textures default), trim sheets per kit family, decals (road markings, stains). Validation: no missing
materials, image sizes <= 1024, PNG/JPG only.

**Phase 12 — Vegetation.** Objective: species meshes (3 LODs + far card) and per-chunk instance point sets as data
(not realized meshes). Validation: exclusion rules (roads, footprints, rail, prompts), per-cell instance budgets.

**Phase 13 — Interactions + animation prep.** Objective: moving parts as separate objects with pivots at documented
locations, `S_` sockets for prompts, `titan_interact` ids from `interaction_registry`. Bone rigs only for cloth/flags.
Validation: open/closed poses don't intersect; pivot within 0.01 m of spec.

**Phase 14 — Lighting / presentation.** Blender preview rigs per district atmosphere for renders only (Roblox lighting is
runtime). Consistent camera list per district for before/after comparisons (`20_render_previews.py`).

**Phase 15 — Optimization, collision, LOD.** Objective: `_COL` proxies (boxes preferred, exported as dims), LOD1/LOD2,
budget report per cell. Validation: budgets in `lod_config.json`; no visual mesh flagged as collider.

**Phase 16 — Export.** Objective: one GLB per unique asset (studs, Y-up, single material), placements as JSON per chunk.
Validation: re-import each GLB into an empty scene and compare bounds (x3.57) and tri count; GLB < 20 MB.
Errors: whole-chunk GLBs (forbidden: break instancing).

**Phase 17 — Validation and assembly.** `19_validate_world.py` (s.4) on every chunk; consistent preview renders;
Studio test results from the main session recorded in `16_TESTING/`.

## 4. Automated checks (`19_validate_world.py`)

Missing textures / broken image paths; missing materials; > 1 material per exported mesh; tris > 20k per mesh; transforms
not applied on exported objects; origin not bottom-centre (assets); scale != 1 after apply; non-manifold edges; n-gons;
zero-area faces; loose verts; objects outside their chunk bounds (+5 m tolerance); overlapping duplicate meshes (same
bounds & mesh); doorway blocked (ray from door centre 1 m both sides hits geometry); floating objects (> 0.05 m above
support); missing floors under rooms; coordinate mismatch vs data (landmark empties vs JSON > 0.5 m); per-cell budgets;
GLB re-import bounds. Output: `16_TESTING/reports/validate_<chunk>_<date>.json`, non-zero exit on any FAIL.

## 5. Memory and performance in Blender

Purge orphans after each generator (`bpy.data.orphans_purge(do_recursive=True)`), link kits instead of appending,
keep vegetation as point data, one chunk per process for exports, save compressed `.blend` for chunk files.
