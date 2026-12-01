# TITAN — Decision log

Each decision: id, date, decision, reason, consequences, status. Never delete an entry; supersede it with a new id.

## D-001 (2026-12-01) Units: world data in metres, Roblox at 3.57 studs per metre
- **Decision.** Every coordinate, size and elevation in `05_WORLD_DATA/*.json` is in **metres**. Blender world/chunk
  files use **1 Blender unit = 1 metre** (as the owner asked). Roblox positions = metres x **3.57** studs/m, the value
  BLACKLINE already uses (`src/shared/Config.luau:209`, `Config.Scale.StudsPerMeter = 3.57`, "a stud is 0.28 m").
- **Reason.** One unambiguous unit for the data; the stud factor matches BLACKLINE's weapons, melee radii and kits,
  so TITAN and the arenas feel the same size. BLACKLINE's wooden door leaf is 7.46 x 3.995 studs = 2.09 x 1.12 m
  (`src/shared/Environment/Kit/door_wood.luau`), i.e. real-world door sizes, and the default R15 rig is about
  5.2 studs = 1.45 m tall (`blackline/assets/anim/r15_dims.json`). So TITAN uses real architectural dimensions in
  metres and the same avatar scale BLACKLINE ships today.
- **Conversion.** `studs = metres * 3.57`; `metres = studs / 3.57` (0.2801 m per stud). Helper:
  `08_BLENDER_SCRIPTS/titan_lib/titan_world.py` (`to_roblox()`, `from_roblox()`).
- **BLACKLINE kit assets** (1 BU = 1 stud) placed into a TITAN metre scene are instanced at scale 1/3.57 = 0.2801.
- **Export.** TITAN GLBs are written in **studs** (export script multiplies by 3.57 at export time) so Studio imports
  at scale 1, the same as every BLACKLINE asset. Blender sources stay in metres.

## D-002 (2026-12-01) Axes, origin, north
- World origin (0, 0, 0) = centre of the 8 x 8 km square, at sea level (elevation 0 m = mean sea level).
- Data/Blender axes: **+X = east, +Y = north, +Z = up** (right-handed, Blender default).
- Roblox axes: X_r = x * 3.57, Y_r = z * 3.57, **Z_r = -y * 3.57** (north is Roblox -Z, which matches BLACKLINE's
  "-Z forward" rig convention). Bearings in the data are compass degrees: 0 = north, 90 = east, clockwise.
- Extent: x, y in [-4000, +4000] m -> Roblox X/Z in [-14,280, +14,280] studs. Vertical: sea floor ~ -40 m (-143
  studs) to the highest peak 1,180 m (4,213 studs).
- Why the origin is the centre: the densest districts (downtown, financial, old town) sit within 1.5 km of the
  origin, where float32 positions are most precise; the far corners are 5.7 km (20.2k studs) out. See
  `01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md` for the precision research.

## D-003 (2026-12-01) Grids
- **Map grid (navigation, callouts):** 1 km cells, columns **A-H west->east**, rows **1-8 north->south**
  (A1 = north-west corner), matching the owner's reference sheets.
- **Build chunk grid:** 500 m cells, 16 x 16 = 256 chunks, id `CH_Ccc_Rrr` (cc = column 00-15 west->east,
  rr = row 00-15 north->south). Each chunk is one Blender file and one top-level Roblox Model in the runtime.
  Chunk origin = chunk centre at elevation 0. Meshes are exported chunk-local (small coordinates).
- **Building grid:** 0.5 m snap for footprints; modular kit grid 1 m / 2 m / 4 m widths; vertical snap 0.1 m.

## D-004 (2026-12-01) Seed and determinism
- Global seed **20261201**. Every procedural generator derives its sub-seed as
  `hash(global_seed, generator_name, chunk_id or entity_id)` (see `titan_world.sub_seed`). Same data -> same world.

## D-005 (2026-12-01) The world data is the source of truth
- Canonical (hand-edited): `world_config`, `world_coordinates`, `district_manifest`, `terrain_config`,
  `water_config`, `transportation_network`, `underground_network`, `building_catalog`, `interior_catalog`,
  `asset_registry`, `material_registry`, `interaction_registry`, `animation_registry`, `vegetation_config`,
  `lod_config`, `collision_config`, `export_config`, `development_dependencies`.
- Derived (regenerate, never hand-edit): `world_chunks.json`, `derived/heightmap_*`, `derived/validation_report.json`,
  every map in `06_VISUAL_REFERENCES/**/TITAN_*_CODE_*.svg/png`.
- The first version of the canonical files was written by `05_WORLD_DATA/tools/bootstrap_world_data.py` (kept for
  provenance). From now on edit the JSON directly, then run `tools/derive_world.py` and `tools/draw_maps.py`.
- AI images follow the data; if an image contradicts the data, the image is wrong (owner directive 3, s.22).

## D-006 (2026-12-01) District layout locked (v1.0)
- 35 districts with axis-aligned rectangular boundaries (some use two rectangles), 32 surface + 3 underground
  (21 Metro, 22 Underground Shopping, 31 Caverns). Unassigned land between districts is listed as **connector
  zones** (roads, viewpoints, gas stations, trails) by `derive_world.py`, never as empty filler.
- Geography logic: sea to the south and south-west; Aster Bay cuts north into the coast; the Corran River runs
  from the Halden reservoir (north) through the city to the bay; snow mountains in the north-west and along the
  north rim; a dry eastern plateau (desert) east of the farmland; the airport, harbor and container terminal sit
  on flat coastal land in the south-east.

## D-007 (2026-12-01) Images: Higgsfield, under 50 credits total
- Budget cap 50 credits for the whole image set; plan and per-image costs in `06_VISUAL_REFERENCES/IMAGE_PLAN.md`,
  every generation logged in `06_VISUAL_REFERENCES/IMAGE_MANIFEST.json`.
- Technical maps (grids, chunks, districts, transport, underground, elevation, accessibility) are drawn by code from
  the JSON (zero credits, exact). AI images are used for look-and-feel (satellite, aerial, district, street
  views) and are prompted from the data; where the model accepts reference images, the code-drawn map is passed in
  so geography stays consistent.

## D-008 (2026-12-01) Roblox is the runtime; Blender builds visuals only
- Gameplay systems (doors, elevators, vehicles, trains, weather, streaming) are Luau in the BLACKLINE codebase,
  owned by the main session. TITAN only specifies them (`12_INTERACTIONS`, `15_GAME_ENGINE`). Blender produces
  meshes, collision proxies, LODs, pivots and metadata. Unreal/Unity/Godot are documented as alternatives only.

## D-009 (2026-12-01) Precision core: long-range combat stays within 8,000 studs of the origin
- From `01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md` s.2/s.10.1: visible jitter is community-reported around
  10,000 studs and earlier when scoped; the map edge is +/-14,280 studs, corners ~20,200. The dense, sniper-heavy
  districts (D01-D04, D06, D11, D20, D22, D27, D30, D34) are all inside 1.6 km (5,700 studs). `derive_world.py`
  tags each chunk `precision_zone` core / outer / corner.
- **Fallback if the Studio scope test (research s.11 #1) fails:** shrink the world scale for TITAN only (3.0 or
  2.5 studs/m) rather than origin shifting. Data stays in metres, so only the conversion constant changes.

## D-010 (2026-12-01) Chunks are authoring units; buildings are the streaming units
- 500 m chunks = one `.blend` + one runtime **Folder** `Workspace.TitanWorld.Chunks.CH_Ccc_Rrr` (a Folder, not an
  Atomic Model, so the whole chunk never streams as one block; research s.10.2 #7). Inside: one **Atomic** Model per
  interactive building / vehicle / interactable set (< 300 parts), Nonatomic static dressing, `LevelOfDetail = SLIM`
  on static shells and landmarks. Persistent: nothing except tiny marker anchors.
- Budgets use 125 m **cells** (16 per chunk, 446 studs; close to the research's 512-stud cell) — see `lod_config.json`.
- The research proposed 512-stud cells / 2048-stud districts; we keep 500 m chunks because the world data, maps and
  owner references are metric and 1,785 studs is still under the 2,048-stud part cap. Equivalent budgets.

## D-011 (2026-12-01) Importer axis + export units
- The real Roblox importer mapping in BLACKLINE is Blender `(x, y, z)` -> Roblox `(-x, z, y)` (`docs/blackline/
  ASSET_CONTRACT.md:37`), i.e. a 180-degree turn about the vertical relative to the naive mapping. TITAN export
  scripts apply the same convention as the item lane (assets authored front -Y, bottom-centre origin) and the
  Luau placer applies the turn back in code, never by hand in Studio.
- Open issue (KNOWN_ISSUES KI-002): two gem docs disagree on the importer's metre factor (3.57x vs 3.28x). TITAN
  exports already-scaled studs (D-001), and the first Studio task is one test import that measures it.

## D-012 (2026-12-01) Streaming baseline
- StreamingEnabled on; ModelStreamingBehavior Improved; StreamOutBehavior Opportunistic; StreamingIntegrityMode
  PauseOutsideLoadedArea; StreamingMinRadius 128 (192 if vehicles exceed 120 studs/s); StreamingTargetRadius 1024.
  Device tiers are handled by content density, not radii (radii are world-wide). Max engagement design range
  800 studs (~225 m). Values are research recommendations to confirm in the validation district.

## D-013 (2026-12-01) TITAN is its own Roblox place
- Per the repo audit (`01_RESEARCH/BLACKLINE_REUSE_AUDIT.md` s.6): TITAN runs in a separate place of the BLACKLINE
  experience, entered by teleport from the HQ, with streaming on. The arena place keeps StreamingEnabled off and its
  map rotation untouched. Reused as-is: Environment kit system (EnvKit + services), WeaponSystem validation,
  DataService, touch controls, sync/MCP tools. Session-locked DataService saves are required before cross-place play.

## D-014 (2026-12-01) Player density drives mode areas, not the 64 km2 total
- From `03_GAME_ANALYSIS/GAME_WORLD_DESIGN_LESSONS.md`: 64 km2 at 16 players is 0.25 players/km2 (far too sparse;
  PUBG Erangel is ~1.6/km2 at 100 players). Small modes use 1-3 km2 play areas, large modes 6-16 km2 regions
  (`TITAN_GAMEPLAY_CODE_001` map); the whole map is for free roam / exploration. Play areas can be separate reserved
  servers loading only their chunks.

## D-016 (2026-12-01) Studio S01/S02 results applied (`16_TESTING/STUDIO_RESULTS_S01_S02.md`)
- **Scale confirmed:** GLBs written in studs import 1:1 (PoC wall measured 14.280 x 11.424 x 0.714). D-001 stands;
  KI-002 closed. Pivot (bottom-centre) preserved.
- **Metadata never travels in glTF extras** (they are dropped; only `RBX_ReimportId` survives). All entity/asset
  metadata comes from the placement JSON, applied by the Luau placer or a post-import tagging script.
  `export_extras` is now False in `export_config.json`.
- **Root naming:** the imported root Model takes the glTF scene name, so every export sets
  `bpy.context.scene.name = <ASSET_ID>`.
- **Precision:** standing and aiming showed zero drift out to 19,726 studs (map corner). D-009's scale fallback is not
  needed for on-foot combat; re-test with scoped fast turns and moving vehicles once vehicles exist.
- **Orientation:** still open (symmetric PoC). Asymmetric probe `19_EXPORTS/poc/TITAN_AxisProbe.glb` sent for S01b.

## D-017 (2026-12-01) Orientation: the placer owns the import turn; one yaw rule
- **Evidence (S01b, `16_TESTING/STUDIO_RESULTS_S01_S02.md`):** `TITAN_AxisProbe.glb` imported exactly per the
  BLACKLINE contract `(-x, z, y)` (red post X -6.43, arrow tip Z -5.00, green nub +4.28/+4.28); root Model named
  `TITAN_AxisProbe`, parts as named child Models. KI-001 closed.
- **Relationship:** world data maps `(x, y, z) -> (x, z, -y)`, meshes import as `(-x, z, y)`. They differ by negating
  X and Z = a **180-degree yaw** (a proper rotation, not a mirror: handedness and normals are unaffected).
- **Decision: fix it in the placement code, not the exporter.** Assets stay authored to the BLACKLINE contract (front
  -Y, bottom-centre, no pre-rotation), so TITAN exports and reused BLACKLINE kits (door_wood, crate_wood, ...)
  behave identically.
- **Rule:** every placement row carries `facing_deg` = compass bearing (0 north, 90 east, clockwise) the asset's
  authored front (-Y) should face. The Luau placer sets
  `pivot = CFrame.new(x*3.57, z*3.57, -y*3.57) * CFrame.Angles(0, -math.rad(facing_deg), 0)`.
  The 180-degree import turn is already inside this formula (verified numerically for every 15 degrees; error < 1e-15).
  Helper: `titan_world.roblox_yaw(facing_deg)` and `titan_world.roblox_pivot(x, y, z, facing_deg)`.
- Landmark `bearing_deg` in `district_manifest.json` means the same thing (facing of the main front).
- Supersedes the `IMPORT_TURN` constant suggested in D-011 / ROBLOX_INTEGRATION_GUIDE s.4.

## D-015 (2026-12-01) Terrain: decide by measurement, MeshPart ground is the default for cities
- Research s.3/s.10.7: voxel terrain over 64 km2 risks the 100 MB place cap (a ~7,000-stud island added ~20 MB in one
  report). Default plan until the VD-01 test: **urban ground = MeshPart road/pavement kit on a thin terrain base**;
  mountains/forests = Expanded Terrain if the size test passes, otherwise LOD'd MeshPart terrain tiles (one per
  125 m cell, <= 8k tris) with terrain water only for sea/lake/rivers.
