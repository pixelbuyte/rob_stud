# Audit 04: Blacksite generator, shared Blender library, destruction-ready kit

Scope: `gem_1.0/blacksite` (README, docs, scripts), `gem_1.0/common/gemkit/*.py`, `gem_1.0/common/roblox/GemMapBuilder.luau`, a skim of `gem_1.0/car/scripts/build_car.py` and `tools/blender/*.py`, and a listing of `assets/`. Brief: FULL 07; ENV 02, 03, 04, 06, 07, 10; REACTIVE 1, 2, 6, 8. Paths are relative to `rob_stud/`, and `bs_kit` means `gem_1.0/blacksite/scripts/bs_kit.py`. Nothing in the project was modified.

**Headline.** Blacksite is a clean, deterministic, code-generated modular kit: 120 modules, about 41k triangles, a collision mesh for every module, and a verified GLB contract. It is a strong base for a destruction kit. However, it has **no state variants beyond a few baked open, broken or damaged look-alikes**, **no metadata other than lights**, and it **bakes doors and windows into wall bays behind full-bay collision boxes**. That last choice directly contradicts the brief's breakable glass, interactive doors and traversable openings. There is no Roblox-side destruction or interaction code (grep of `src` for destruct, durab, fracture, breakable, ProximityPrompt, CollectionService and Interact found nothing).

## 1. Requirement matrix

| Brief item | Status | Evidence |
|---|---|---|
| FULL 07 Blacksite content (warehouses, admin, machinery, docks, containers, maintenance, pipes) | DONE | README.md:5-8; KIT.md:5-137; workshop in bs_layout.py:304 |
| FULL 07 "dense, visually chaotic", no empty boxes | PARTIAL | the README itself lists denser junk and grime as open (README.md:196-202); a Fable review scored it 4-6/10 (README.md:188-189) |
| FULL 07 Blender Python, reusable collections, bevels, UVs, optimized materials | DONE | bevel `core.py:153-184`; box UVs `core.py:453-471`; collection instances `core.py:533-543`; one material per mesh `core.py:406-434` |
| FULL 07 collision geometry, map boundaries | DONE | `col_box` `core.py:385-403`; collision MeshPart setup `GemMapBuilder.luau:131-139`; perimeter fence (143 FencePanel uses, KIT.md:67) |
| FULL 07 spawn, objective and navigation metadata | PARTIAL | spawns live in Studio, not in the generator (`src/server/Systems/ArenaSystem.luau:9,198-202`); objective and navigation metadata not found (searched bs_layout.py and build_blacksite.py for spawn, objective, nav) |
| FULL 07 tested in Studio | DONE | `blacksite/roblox/Blacksite.rbxl`, `playtest_docks.jpg`, `docs/screens/tdm_blacksite.jpg` |
| ENV 02 DestructionService and per-object attributes | MISSING | nothing in `src`; the layout JSON per-module fields are only category, desc, origin, glb, bounds, tris and materials (`build_blacksite.py:163-167`) |
| ENV 03 / REACTIVE 2 four or six wall states with pre-fractured meshes | MISSING | no fracture code in gemkit or bs_kit; the only damage textures come from `texgen.cracks` (texgen.py:76), used for base concrete (bs_textures.py:48,72) |
| ENV 03 traversable openings with real collision | PARTIAL / CONFLICT | the pattern exists (an open dock gets four collision boxes around the hole, bs_kit:173-177), but the fence hole is "decorative; the collision is the full panel" (README.md:125-126) |
| ENV 04 intact, damaged, fractured and destroyed variants, debris, collision | PARTIAL | collision is per module (`core.py:424-431`); variants exist only as builder flags: `ad_bay_window(broken, boarded)` (bs_kit:421-441), `_wh_dock_bay(open_)` (bs_kit:163-186), `fence_panel(damaged)` (bs_kit:734-758); debris is set dressing only (bs_kit:1392-1404) |
| ENV 04 matching origins and transforms | DONE (convention) | bottom-centre origin with a check at `core.py:490-491`; bounds re-verified in verify_blacksite.py:9-15 |
| ENV 04 state metadata and organized variant folders | MISSING | output folders are only `export/modules/` and category GLBs (build_blacksite.py:109-131) |
| ENV 04 brick walls, wooden doors | MISSING | no Brick material (MATERIALS.md:5-46); every door leaf is OliveMetal (bs_kit:217,579) |
| ENV 06 breakable glass with collision update and traversal | CONFLICT | glass is baked into bay meshes, and the bay collision is one full-bay box (`WH_BayWindow` bs_kit:159; `AD_BayWindow` bs_kit:432), so windows block shots and movement |
| ENV 07 physical props | PARTIAL | assets exist (chair, cones, drums, crates); GemMapBuilder anchors every part (`GemMapBuilder.luau:130`); no physics code |
| ENV 10 / REACTIVE 8 Blacksite: partitions, loading doors, office windows, movable props, damaged electrical, maintenance machinery | PARTIAL / MISSING | no warehouse partitions exist (W1 is one open hall, bs_layout.py:109-162); loading doors are two static modules (closed and open); everything else exists only as static props |
| REACTIVE 1 furnished, beveled, cluttered | PARTIAL | W1 has 139 placements (layout JSON zone count); the admin interior holds 4 desks, 3 chairs and 4 cabinets and is unlit (bs_layout.py:253-271) |
| REACTIVE 6 taxonomy (Architecture, DestructibleWalls, Doors, ...); never one merged mesh | PARTIAL | categories are Warehouse, Admin, Site, Containers, Props, Signs (bs_kit:1568+); no merged meshes (README.md:84-85) |

## 2. Kit inventory (KIT.md; sizes are W x D x H in studs; triangles exclude collision)

| Category | Modules (tris) | Notes |
|---|---|---|
| Walls | WH_BaySolid 16.8x2.3x22.1 (312), WH_BayWindow (884), AD_BaySolid 12.7x1.5x11 (184), AD_BayWindow (524) / Broken (532) / Boarded (700), AD_InteriorWall 12x0.6x9.6 (168), WH_GableTop (136), AD_Parapet (88), FencePanel 10.3x1.8x12 (264), FencePanelDamaged (312) | 16-stud warehouse grid, 12-stud admin grid |
| Doors (baked into bays) | WH_BayDock (880), WH_BayDockOpen (888), WH_BayDrive (852), WH_BayDoor (1162), AD_BayEntrance (578), AD_BayShutter (516), AD_BayDoor (432), FenceGate 20.4 wide (372), BoomGate (132) | every leaf is fixed in place: open at 100 degrees (bs_kit:215-219) or 95 degrees (bs_kit:577-580) |
| Windows | no standalone module; the `window_glazed` helper (bs_kit:77-102) is embedded in bays | broken panes are slivers in the frame corners |
| Floors / ground | WH_Floor 16x46x4 (24), WH_Dock (184), AD_Ground/Floor/RoofSlab 12x12 (24-36), WS_Floor (12), GroundSlab 32x32 (12), Road* (48-696), Curb (28) | |
| Structure | WH_Column (236), WH_Corner (132), WH_Truss (144), WH_Roof / EndL / EndR / Ridge (84-140), AD_Corner (44), SteelStair (496), SteelLanding (104), WH_DockSteps (560), AD_EntryStairs (368), AD_Railing (208), WS_Roof / Edge | |
| Furniture | OfficeDesk 6x3x4.2 (324), OfficeChair 2x2.1x3.9 (328), FilingCabinet (152), Workbench (340), ShelfUnit (928), PalletRackFull / Sparse (1168 / 772) | |
| Props / machinery | 3 wooden crates (564 each), CrateMilitary (148), Pallet (464), PalletBoxes (816), drums (348), DrumPallet (1424, the largest), CinderBlocks (1168), cone (160), barriers (52 / 160), 7 containers (672-684), PortableCabin (1098), Forklift (784), Generator (440), Compressor (260), MachineTool (300), ElecCabinet (398), Transformer (518), HVAC (520), pipes and ducts (312-376), DebrisConcrete (300), DebrisPipes (176), ScrapHeap (176) | |
| Lights | HighBayLight (80), StripLight (80, 0 uses), WallLamp (100), RoofLamp (124), LightPole (304) | light anchors export to the layout (build_blacksite.py:148-152) |
| Signs / decals | 10 Sign_* (46 each), SignPost (74), Puddle / GroundPatch / DirtPatch (52-68) | |

## 3. How modules are authored

- **Helper API.** `Kit` (`core.py:80-434`) provides `box` / `boxc` with chamfer bevels, `cyl`, `cyl_between`, `beam_between`, `prism`, `lathe`, `elbow`, `quad` / `panel_y` (sign atlas), a transform stack `xf()` (core.py:96-111), `col_box` / `col_hexa`, and `anchor(tag, pos, **data)` (core.py:120-122).
- **Holes.** `wall_rects` subtracts rectangles (bs_kit:37-66), so openings are made of separate closed boxes, not a single manifold.
- **Determinism.** Vertices and faces are written in canonical order (core.py:125-145), and per-module RNGs are seeded (`random.Random(7)`, bs_kit:425).
- **UVs and materials.** UVs are world-scale box projections at each material's tile size, giving uniform texel density (core.py:453-471). There is no second UV set for baked grime or damage. Each module produces one mesh per material named `<Module>_<Material>`, plus `<Module>_Collision` (core.py:406-434).
- **Textures and materials.** Textures are numpy procedural, 1024 px or less (texgen.py; bs_textures.py:12). Materials are Principled BSDF wired for glTF (materials.py:26-81).
- **Origins and grid.** Origin is bottom-centre with front toward -Y. Exceptions are named: eave, top, mount, center, ground (README.md:63-85; bs_kit:1564-1566 `_m(fn, cat, desc, origin, export)`).
- **Export.** Per-module and per-category GLBs with `export_yup` and `export_apply` (core.py:514-531). The export is 825 MB across 119 module GLBs, and the category GLBs are 30-44 MB each because textures are embedded in every file.
- **Metadata.** `blacksite_layout.json` and `BlacksiteLayout.luau` (build_blacksite.py:157-189). Non-light anchors are dropped (`if tag != "light": continue`, build_blacksite.py:149-150).
- **QC.** `verify_blacksite.py` re-imports every GLB and checks names, one material per mesh, the 10k-triangle budget, UVs and bounds (verify_blacksite.py:1-16). An interpenetration check also runs on every build (build_blacksite.py:351+).
- **The "shared" library is shared by Blacksite only.** District 09 and Canal Ward use `d09_lib.py`, Frostline uses `fl_lib.py`, the car defines its own `Kit` (build_car.py:265), and the Floodline kit is standalone. `box_project_uvs` is duplicated at core.py:453, build_car.py:472 and build_station_kit.py:515.
- **Useful parts elsewhere.** `build_car.py` already has an exact-solver boolean helper (`boolean_difference`, build_car.py:563-609) and a GLB JSON inspector with sha256 (build_car.py:1040-1066). Both are worth moving into gemkit.

## 4. Destructible and interactive candidates

| Module | Role | What it needs |
|---|---|---|
| AD_InteriorWall (plaster, 12x0.6x9.6) | Destructible partition | Fracture the 12x9.6 slab with the door frame kept intact; 4-6 states; per-state collision boxes; plaster and brick debris set |
| WH_Bay* lower concrete panel | Mostly structural (keep facades) | Optionally break only one 8-wide tilt-up panel. The V-joint at x=0 (bs_kit:113-115) is a natural break line; the bay needs to split into frame and panel modules |
| New WH_Partition (8 wide, block or brick) | ENV 10 warehouse partitions | New module on the 16 grid, standing at floor z=4 (bs_kit:24) |
| AD_BayWindow, WH_BayWindow | Breakable office windows | Split out a `Window_*` module (frame, glass intact / cracked / shattered / empty); make the bay collision leave the opening open (today it is a full box, bs_kit:159,432) |
| WH_BayDoor, AD_BayDoor, AD_InteriorWall doorway | Interactive doors | Separate `Door_*` leaf module with origin at the hinge (bottom, at the hinge edge); bay becomes frame only; damaged and broken leaf variants |
| WH_BayDock / WH_BayDockOpen, AD_BayShutter | Loading doors | Separate the shutter curtain (bs_kit:143-148) from the coil and frame, and animate it in Roblox; the closed and open collision sets already exist (bs_kit:173-177) |
| OfficeChair, TrafficCone, drums, CrateMedium | Physics props | Already one collision box each; need a physics-ready root, mass hints, and a tipped-safe convex collision |
| Crates, OfficeDesk, FilingCabinet | Breakable furniture, drawers | Broken variant plus 4-8 debris chunks; drawer as a separate part with a slide axis; reduce crates from 564 to about 250 tris |
| ElecCabinet, Transformer, Generator, MachineTool, HighBayLight / StripLight | Electrical, machinery, reactive light | Damaged variant, spark anchor, interact anchor, broken-tube light variant, door or handle subpart |

## 5. Destruction-kit generator (proposed shape)

**New `gemkit/fracture.py`**
- Pure bmesh, deterministic.
- Fracture a **convex source slab**, not the decorated module. Generate seeded Voronoi sites (`random.Random(seed)`), biased toward an impact point for the "small opening" and "large opening" states.
- Build each cell by successively applying `bmesh.ops.bisect_plane` to the slab box with the bisector half-space of every other site, keeping one side and capping with `edgeloop_fill` / `contextual_create`.
- Convex input produces convex, watertight cells with exact shared faces. This avoids the boolean failures the overlapping `wall_rects` boxes would cause.
- Weld cells back into a static shell by state: removed cells form the hole; nearby cells become debris. Inner faces get a separate "Core" material (exposed block or rebar).
- Rebar comes from `cyl_between`. Cosmetic edge noise comes from vertex jitter on non-boundary vertices only, so module edges still tile.

**New `gemkit/destruct.py`**
- Takes a `DestructibleSpec` and emits `<Asset>/<State>/<Asset>_<State>_<Material>.glb` plus `<Asset>_<State>_Collision`.
- Debris goes in `<Asset>/Debris/Chunk_NN.glb`, each chunk with its origin at its own centroid. The chunk transform relative to the asset origin is recorded in metadata.
- Every state is forced to the **intact bounding box** by a shared frame or edge ring. GemMapBuilder derives the pivot from the imported AABB minus `boundsMin` (GemMapBuilder.luau:126), so per-state bounds must be recorded exactly.
- Registry: extend `_m(...)` (bs_kit:1564) with `states=`, `interact=` and `destruct=`, and stop dropping non-light anchors (build_blacksite.py:149).

**bmesh versus the Cell Fracture add-on**

| | bmesh seeded Voronoi / plane slicing | Cell Fracture add-on |
|---|---|---|
| Repeatability | Exact: canonical order (core.py:125-145) plus a seed | Seedable, but runs through operators and boolean fallbacks; output order and names vary |
| Headless build safety | No dependency | An extension in Blender 4.2+ and 5.x; requires installing into user preferences, which the build deliberately avoids touching (core.py:46-48) |
| Low poly and watertight | Guaranteed on a convex slab; cell count controls triangles | Good, but interior detail and margin options add triangles; occasional non-manifold cells |
| Matching origins | Explicit | Origins at each cell; a remap pass is needed |
| Verdict | **Use this** | Use only for manual look-dev |

**Per-asset metadata** (`<Asset>.destruct.json`, also mirrored into the layout Luau):
- `assetId`, `category`, `materialCategory` (Concrete, Brick, Plaster, Wood, Glass, Metal), `grid` and `origin`.
- `boundsMin` / `boundsMax`, which must match across states.
- `states`: an ordered list of `{id, glb, collision, tris, collisionTris, durabilityThreshold, traversable, openingRect, spawnDebris:[chunkIds], effects:{dust, sparks, sound}}`.
- `debris`: chunks with `{id, glb, offsetCFrame, mass, lifetime}`.
- `maxDurability` and `fullDestructionAllowed`.
- `structural: false`, plus `protectedVolumes` (spawns and objectives must never open).
- `anchors`: hinge, interact, sparks, light.
- `resetState: "Intact"`, `seed`, `sourceHash` (sha256, as in build_car.py:1040-1066).

## 6. Visual gap against the District Warehouse reference (honest)

Compared images: the reference (dbbe3af7) against `renders/04_interior.png`, `03_loading_docks.png`, `05_eye_level_admin.png` and the in-game `docs/screens/tdm_blacksite.jpg` / `roblox/playtest_docks.jpg`.

- **Lighting.** The reference has hard light shafts, red emergency lamps, sparking fixtures and wet, reflective floors. Blacksite is evenly and dimly lit with flat fluorescent strips, has no coloured accent lights, and the admin interiors are deliberately unlit (README.md:173). In game it plays under a blue dusk sky with flat ambient light (tdm_blacksite.jpg).
- **Clutter density.** The reference is covered in debris, papers, glass and small objects. Blacksite's smallest clutter is cones, drums and loose pipes, spread over a clean floor (04_interior.png). There are no papers, cables or small debris scatter on floors.
- **Interior detail.** The reference has closed rooms, a mezzanine, doors with frames, a furnished office strip and windows to the street. W1 is one open hall with racks along the walls, and the admin rooms hold 4 desks. There are no closed doors anywhere.
- **Texture quality.** Blacksite uses tileable 1024 px noise with box UVs; grime gradients and drip streaks are listed as not done (README.md:200-201). There are no bullet decals, no brick, and no exposed-core materials. The reference is photoreal (AI-generated), so expect a stylised-realistic "readable" target on Roblox, not parity.
- **Damage storytelling.** The reference shows breached brick, bullet-pocked concrete, a splintered door, shattered glass, a cracked monitor and a tipped chair. Blacksite has one broken-window bay variant, one torn fence panel and rubble piles. This is the largest gap, and it is exactly what the destruction kit supplies.

## 7. Interactive test room kit (first deliverable; triangle budget per piece, collision separate)

| Piece | States | Visual tris per state | Collision |
|---|---|---|---|
| Destructible wall section (8x10x0.8 concrete block or plaster on block, on an 8 grid) | intact / damaged / cracked / small opening / large opening / breached | 300 / 450 / 900 / 1,100 / 1,000 / 600, plus 12 debris chunks of 40-80 | 12 to 96 (boxes around the opening) |
| Glass window (6x4 in a frame-only wall) | intact / cracked / shattered / empty frame | frame 150; glass 12 / 12 (crack texture) / 150 slivers / 0; 10 cosmetic shards of 12-24 | 12 when intact, none when broken (opening rect is traversable if at least 3x3) |
| Door (4x7.5 wooden leaf, hinge origin) plus frame | closed and open (rotation) / damaged / broken | leaf 250 / 450 / 2 halves totalling 500; frame 120 | leaf box 12; frame 36 |
| Movable chair (reuse OfficeChair) | upright / tipped (physics) | 328, or a 250 LOD | 1 box, or 2 boxes for a stable tip |
| Light switch plus ceiling fixture | on / off; fixture intact / flicker / broken | plate 24 plus toggle 24; fixture 80 / 80 / 140 | switch: query only; fixture none |
| Breakable furniture (desk with drawer, or a 4-stud crate) | intact / damaged / broken plus debris | desk 324 / 420 / 500 plus 8 chunks of 40-60; drawer 60 | 12 / 24 / 0 plus chunk boxes |
| Electrical panel (from ElecCabinet) | closed / open / damaged with spark anchor | 400 / 450 / 500 | 12 |

The room fits in about 6,000 visual triangles across all intact states, and about 15,000 including every variant.

## 8. Keep, refactor, build (in order)

**Keep:** the gemkit `Kit` API, the unit, axis and origin contract, `verify_blacksite.py`, layout QC, GemMapBuilder's pivot-from-bounds approach, and the whole current Blacksite kit as static dressing.

1. Refactor (S): stop filtering anchors to lights only (build_blacksite.py:148-152, 174-185), and write module `states` and `interact` fields into the layout data.
2. Refactor (M): split door leaves and window glazing out of `WH_BayDoor`, `AD_BayDoor`, `WH_BayWindow` and `AD_BayWindow` into hinge-origin `Door_*` and `Window_*` modules, and cut the bay collision around the openings (bs_kit:159,207-250,432,570-588).
3. Build (M-L): `gemkit/fracture.py` (seeded convex-cell slicing) and `gemkit/destruct.py` (variant export, metadata, a verify step that re-checks bounds equality across states). Move `boolean_difference` and `inspect_glb` in from build_car.py.
4. Build (S-M): damage textures (crack, chip and core overlays via `texgen.cracks`, texgen.py:76), plus Brick and wood-door materials.
5. Build (M): the test-room generator (`gem_1.0/testroom/`), with the seven pieces in section 7, exported per state.
6. Refactor (S): stop embedding textures in every GLB (825 MB of modules); export the state GLBs texture-less and bind them with `applyTextures` (GemMapBuilder.luau:86).
7. Build (L): the Blacksite destruction pass: warehouse partitions, a W1 office block, breakable admin windows, an animated loading shutter, damaged electrical and light variants.
8. Build (L-XL, later): the visual gap pass (accent lighting, small clutter scatter, grime via vertex colour or a second UV set). Unify d09_lib and fl_lib onto gemkit only when those maps need destruction.

**Top risks**
- Doors and windows are baked into bays with full-bay collision; changing this ripples through all 795 placements and the Studio-imported kit.
- The Roblox 3D import and upload of many state GLBs is slow and stalls (owner memory: about 24 files), and today's GLBs embed all textures.
- State swaps need identical bounds and pivots, or GemMapBuilder's pivot-from-AABB will shift damaged states.
- Only Blacksite uses gemkit; District 09 and Frostline destruction would need a port or a second implementation.
- Visual expectations set by the AI-photoreal references cannot be met literally in Roblox.
- Six wall states times several materials multiplies asset count and memory; budget per map.
