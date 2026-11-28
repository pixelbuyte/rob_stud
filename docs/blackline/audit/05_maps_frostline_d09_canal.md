# Audit 05: Frostline, District 09 and Canal Ward generators vs the BLACKLINE brief

Scope: `gem_1.0/frostline`, `gem_1.0/district09`, `gem_1.0/canalward`, plus shared `gem_1.0/common`. This was a read-only audit: nothing was run or changed. Paths are relative to `rob_stud/gem_1.0/` unless they start with `src/`.

## Headline

The three generators make good *visual* kits. They are modular, bevelled and UV-mapped, with one material per MeshPart, and every mesh is under the 20k-triangle limit. They are not ready for destruction or interaction:

* Doors, glass and interior partitions are baked into larger meshes.
* District 09 and Canal Ward ship each building as one model merged by material, with a **single solid bounding-box hull** (`district09/scripts/d09_layout.py:360-363`). Real interiors are impossible without a Blender rebuild of the building pipeline.
* There are three separate mesh-builder libraries (`fl_lib`, `d09_lib`, `gemkit`), so shared destruction modules have no single home today.

## 6. Per-map totals (from the manifests and reports)

| | Frostline | District 09 | Canal Ward |
|---|---|---|---|
| Kit modules exported / placed | 94 / 81 | 90 / 89 | 82 / 82 (61 reused from D09 + 21 new) |
| Kit placements | 1,160 (`exports/roblox/FrostlinePlacements.luau`) | 1,983 (instances in `layout_manifest.json`) | 1,935 |
| Kit meshes (incl. `_Collision`) | 403 | 261 | 247 |
| Non-kit meshes | 77 unique meshes in 12 `unique/*.glb` | 371 per-material meshes in 17 merged groups | 402 meshes in 21 groups |
| Triangles | Kit 53,448 (one copy of each module); placed kit ~280,116 + unique 74,798, about **355k** | Groups **518,612**; kit 37,076 | Groups **565,942**; kit 36,725 |
| Largest mesh or group | `G_CentralOps_Roof_Snow`, 5,356 | `B_A_Tenement`, 83,076 (README says ~79k, which is out of date) | `B_N4_BarBlock`, 73,986 |
| Materials | 37 kit roles (+8 interior/road roles) | 55 in kit, 72 in groups (facade overrides) | 62 in kit, 91 in groups |
| Texture sets | 45 albedo-only 512 px `T_<Role>.png` | 37 colour + normal sets | 11 own sets + D09's |
| Meshes over the triangle limit | none (warns at 10k, `fl_export.py:24`) | `over_limit: []` | `over_limit: []` |

## 1. Kit inventories by category

| Category | Frostline `scripts/fl_kit.py` | District 09 `scripts/d09_kit.py` | Canal Ward adds `scripts/cw_kit.py` |
|---|---|---|---|
| Walls | 17 `Wall_*` modules (Solid, Light, Accent, Louvre, Garage, GarageFill) plus pilasters, corners, bands, parapet and plinth (`:73-320`) | 7 `WallBay*` modules with openings, plus GarageBay, Storefront and Storefront_Shutter (`:40-148`) | none (reuses D09) |
| Doors | baked into `Wall_Door_8`, `Wall_DoubleDoor_8` and the `Wall_Garage_16` roll-up (`:134-225`) | `Door_Res` and `Door_Metal` insert modules (`:245-278`); the storefront door is baked in (`:94-102`) | none |
| Windows | baked into `Wall_Window_8`, `WindowLit_8`, `WindowBig_16`, `Slit_4` and `GarageWindow_8` | 8 `Win*` insert modules (`:199-242`) | none |
| Glass | roles `Glass`, `GlassLit`, `GlassClear` (`:47`) | `glass`, `glass_clear`, `window_lit`, `glass_shop` (`:89`, `:165`) | shelter panes |
| Furniture | 9 interior modules: Console, Desk, Workbench, ShelfUnit, Locker, Chair, ServerRack, CeilingLight, WallMonitor (`:1085-1218`) | 23 apartment pieces: Bed, Sofa, kitchen set, Fridge, Stool, Rug and others | CafeTable, MarketStall, Umbrella_Patio |
| Street props | 18 props (crates, barrels, barriers, containers, cable reel) and 13 services (tanks, Generator, ducts) | 17 street, 6 services, 7 roof and 6 fire-escape modules | quay railing, bollard, ladder, drain, steam vent, puddles, Container_20, JibCrane, Barrel |
| Vehicles | SnowVehicle (`:975`) | Car_Sedan ×2, Car_Van, Car_Burned (`:958-976`) | Boat_Skiff (plus the D09 cars) |
| Lights | LampPost, WallLight, FloodLight, Beacon and signs (`:734-800`) | StreetLight, Pendant, TableLamp, `Win_Lit` | CanalLamp, MarketLantern, neon blade and box signs (`:381-411`) |

## 2. How buildings are constructed

* **Frostline.** Each building is a run of kit wall modules placed from per-side code strings (`fl_assemble.py:280-337`). Each module keeps its own `<Module>_Collision` boxes in Roblox (`fl_export.py:78-88`), so collision is per wall. Only building A has a modelled interior: a single unique mesh, `A_Interior_Shell` (`fl_assemble.py:575-616`, called once at `:878`). Its partition is lining baked into that same mesh (`:604-609`). `A_Interior` is also excluded from collision export (`fl_export.py:145`).
* **District 09.** Walls are 8-stud bays with real openings (`d09_lib.py:440-470`), with separate window and door inserts. On export, though, every building is merged by material into `groups/B_*.glb` (`d09_export.py:37-69`, `:198-213`) with one solid box hull (`d09_layout.py:362`). The apartment (`d09_layout.py:391-451`) is a diorama you can only look at, sealed inside that hull. The kit placer deliberately skips buildings (`district09/tools/roblox/D09Place.server.luau:14`).
* **Canal Ward.** It calls `d09_layout.build_building` directly (`cw_layout.py:22`, `:656`), so it has the same solid hulls. It has no interiors at all: the word `apartment` does not appear in `cw_layout.py`.

**What the requested features would take**

| Brief item | Frostline | District 09 / Canal Ward |
|---|---|---|
| Furnished apartment interiors (FULL 07, REACTIVE 1/8) | Studio fix for the existing room. New rooms need new generator code. | **Blender rebuild** of `d09_layout.build_building`: floor slabs, stairs, room lining as separate objects, and a hull per wall instead of one bounding box. Canal Ward inherits the fix. |
| Interactive apartment doors (ENV 10) | A Studio fix works today: hide `Wall_Door_8_PanelNavy`. The leaf is the only PanelNavy face (`fl_kit.py:142`), and the collider already leaves the opening clear (`:153`). The door can't swing, because its origin is at the wall's bottom-centre. | **Blender:** split `Door_Res` and `Door_Metal` into a frame and a leaf with a hinge-side origin, and stop merging them into the building groups. |
| Destructible interior partitions (ENV 03/10) | **Blender:** replace the baked lining with kit partition modules that have 4–6 damage states. | **Blender:** new partition modules plus real floors, since neither exists today. |

## 3. Glass

Panes are thin boxes. They are separate meshes only because they use a different material.

* **Frostline.** Each module exports one `<Module>_Glass`, `_GlassLit` or `_GlassClear` MeshPart, e.g. `Wall_WindowBig_16_GlassClear`. The manifest has 11 glass meshes. When the map is built from the kit, that means one glass part per window, so breaking glass by swapping parts is feasible. The catch is the wall collider: it is a full slab across the window (`fl_kit.py:102`, `:122`). It must be split into frame boxes plus a separate glass blocker.
* **District 09 / Canal Ward.** The kit has a glass mesh per module (`Win_Std_glass` etc.), but the live buildings come from the merged groups, where all of a building's glass is one MeshPart (e.g. `B_A_Tenement_glass`, 612 triangles; `B_A_Tenement_glass_shop`, 108). Breaking a single pane is impossible without re-exporting.
* **Feasibility.** Medium for Frostline (rework the colliders and add damage-variant meshes). For D09 and Canal Ward, the export must place the `Win*` and `Storefront` glass as separate instances, each with a stable `WindowId`.

## 4. Doors

No generator has separate door-leaf meshes with hinge-side origins.

* Frostline's design spec planned a separate `door_leaf` (4 × 0.3 × 7.5, `frostline/docs/design_breakdown.md:61`), but the kit baked it into the wall (`fl_kit.py:142`).
* D09's `Door_Res` combines leaf, frame, transom and stoop in one module, with its origin at the bottom-centre (`d09_kit.py:245-262`).
* Roll-up doors are stacks of slats baked into `Wall_Garage_16` (`fl_kit.py:207-211`; the curtain is part of the collider at `:225`) and into `GarageBay` (`d09_kit.py:142-144`). Each needs a separate curtain module before it can animate.

## 5. Shared code

* `common/gemkit` (`__init__.py:1-8`) is used only by Blacksite: searching for `gemkit` finds it only in `blacksite/scripts/*`. It has the best API for this work: a per-material `Kit` (`core.py:80-90`), multi-box `col_box` collision (`:385`), `anchor()` metadata (`:120`), and `build_modules` with triangle checks (`:477`).
* `fl_lib.MB` (Frostline) and `d09_lib.MB` (District 09, which Canal Ward imports via `cw_common.py:12-19`) are separate builders.
* **Recommendation:** put the destruction-ready and interaction-ready generators in new files `common/gemkit/destructible.py` and `common/gemkit/interactive.py`.
  * Each generator takes a material-role map (stone, brick, panel), so the D09 and Frostline palettes plug in.
  * Each one outputs the intact, damaged, fractured and destroyed variants, debris, collision and `anchor()` metadata (hinge, glass id, connection group).
  * The per-map scripts only place them.

## Brief requirements classified

| Requirement | Status | Evidence |
|---|---|---|
| FULL 07: modular assets, bevels, UVs, optimized materials | DONE | `fl_kit.py:1-6`; `d09_kit.py:1-4`; both reports show `over_limit: []` |
| FULL 07: D09 apartments, shops, alleys, vehicles, furnished interiors | PARTIAL | One apartment you can only look at, and shop interiors baked in as dioramas (`d09_kit.py:104-117`), all inside solid hulls |
| FULL 07: Frostline labs, garages, generators, comms, pines, warm interiors | PARTIAL | All present, but only one modelled interior (`fl_assemble.py:575`) |
| FULL 07: collision geometry | PARTIAL | Frostline collides per module; D09 and Canal Ward have one bounding box per building (`d09_layout.py:362`) |
| FULL 07: boundaries, spawns, objective markers, navigation metadata | MISSING (in generators) | Not found (searched spawn/boundary/nav/objective in all three `scripts/` folders). Spawns are set up by hand in Studio (`src/server/Systems/ArenaSystem.luau:8-14`) |
| ENV 03 / REACTIVE 2: progressive wall destruction | MISSING | No variant meshes; walls are single solid slabs (`fl_kit.py:29-43`, `d09_lib.py:440`) |
| ENV 04 / REACTIVE 6: export of intact/damaged/fractured/destroyed variants with metadata | MISSING | Exports are only `kit/`, `groups/` and `unique/` (`fl_export.py:3-8`, `d09_export.py:3-9`) |
| ENV 06: breakable glass | MISSING (assets PARTIAL) | Each kit module has its own glass mesh, but they are merged per building in D09 and Canal Ward |
| ENV 07: physical props | PARTIAL (assets only) | Chairs, cones, bins, crates and barrels exist as anchored kit modules; no physics metadata |
| ENV 08: reactive electrical equipment | MISSING | Only light anchors (e.g. `canalward/exports/roblox/CWLights.luau`); no switches or connection groups |
| ENV 10 / REACTIVE 8: map-specific interaction sets | MISSING | The generators make nothing interactive |
| REACTIVE 3: doors and garage doors | PARTIAL | Frostline's door leaf can be hidden; nothing can animate |
| The brief covers three maps, but Canal Ward also exists | CONFLICT | ENV 10 and REACTIVE 8 name only Blacksite, District 09 and Frostline. Canal Ward needs a keep-or-cut decision. |

## 7. A distinct interaction set per map

* **Frostline (cold, powered facility):**
  * automated roll-up garage doors (`Wall_Garage_16`)
  * a generator hall (`F_Generator`, three `Generator` modules) feeding an emergency-lighting connection group
  * breakable lab glass (`Wall_WindowBig_16_GlassClear`)
  * consoles and server racks that spark when shot
  * icicles that can be shot down (`IcicleRow_4`), and snow and ice impacts on drifts
  * comms-dish machinery
* **District 09 (dense street):**
  * storefront glass with stock that spills out
  * pull-down roll shutters (`Storefront_Shutter`, `GarageBay`)
  * fire-escape drop ladders (`FE_Ladder`, `d09_kit.py:425`)
  * apartment doors and movable furniture
  * a pole transformer (`d09_kit.py:678`) that blacks out the street lights
  * hydrant spray, dumpster lids and car alarms
* **Canal Ward (wet waterfront):**
  * breakable heritage lamps and neon signs that flicker and short out in the rain
  * a jib crane swinging a load as moving cover
  * container doors, rocking skiffs, market stalls and lantern strings
  * lightning-triggered blackouts, tied to the existing synced lightning strike (`canalward/tools/roblox/WeatherServer.server.luau:97-100`)

## Keep, refactor, build

**Keep:** the kit contract (1 unit = 1 stud, Z up, origin at bottom-centre, front toward −Y), the split into one mesh per material, triangle chunking (`d09_export.py:71-99`), the texture pipelines and the Canal Ward weather scripts.

**Refactor:**

1. **`d09_export.export_all` and the `D09Place` placer (M).** Export buildings as kit instances with material overrides, so glass, doors and walls become individual parts. `layout_manifest.json` already records the overrides (`d09_export.py:218-222`).
2. **`d09_layout.build_building` (L).** Add a hull per wall, floor slabs, a stair core, and interiors that each building can opt into.
3. **Frostline `_wall_frame` and `k_Wall_*` (M).** Make the door leaf, glass and roll-up curtain separate modules with their own colliders, and stop baking the interior lining into one mesh.
4. **`fl_lib` and `d09_lib` (L).** Port their primitives onto `gemkit.core.Kit`, behind adapters.

**Build new, in order:**

1. **`gemkit/destructible.py` (L).** Wall and partition kits with 4–6 damage states, debris and a metadata JSON. Prove one brick wall imports correctly first.
2. **`gemkit/interactive.py` (M).** Door leaf with a hinge-side origin, roll-up curtain, window frame with glass states, locker door.
3. **D09 interior pilot (L).** One tenement with two furnished apartments, apartment doors and a destructible partition.
4. **Frostline (M).** Lab glass, garage-door automation, and connection-group anchors for the generator and emergency lights.
5. **All three maps (S).** Spawn, boundary and navigation-hint anchors output by the generators.
6. **Canal Ward (M).** Inherits the D09 fixes, plus its lamp, neon and crane set.

## Top risks

* The merged D09 and Canal Ward groups were imported and then hand-patched in Studio (invisible shells, cover props). Re-exporting will overwrite that work unless the Studio edits are captured first.
* Splitting buildings into kit instances raises the MeshPart count from about 30 per building to hundreds. Performance on phones is unverified.
* The three builder libraries will drift further apart if destruction code is written separately for each map.
* Roblox has no direct per-instance equivalent of the facade material overrides without extra texture or material variants.
* Upload friction: the importer stalls at about 24 files (user memory note), and every damage variant adds more assets to upload.
* Canal Ward is outside the brief's three-map scope, so work on it may be wasted.
