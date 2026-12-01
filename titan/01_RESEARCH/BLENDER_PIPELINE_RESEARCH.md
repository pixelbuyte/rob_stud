# PROJECT TITAN: Blender 5.x to Roblox pipeline research

- Date: 2026-12-01
- Scope: scripted Blender pipeline for an 8 x 8 km region exported as GLB and imported into Roblox Studio as MeshParts
- Sources: listed as `BLD-xxx` in `02_SOURCE_LIBRARY/sources_blender_assets.csv`. Every API name below was checked against the **Blender 5.2** API pages or the installed add-on source, not against older docs.
- Status: research complete. The proof of concept (PoC) ran successfully (section 20). No Studio import test has been run yet (section 21).

---

## 0. Environment and documentation version (read first)

| Item | Value | Source |
|---|---|---|
| Installed Blender | `Blender 5.2.0 LTS`, build hash `fbe6228777e7`, built 2026-07-14, branch `blender-v5.2-release` (from `blender.exe --version`) | BLD-044 |
| Bundled glTF add-on | `io_scene_gltf2` version `(5, 2, 39)`; the exported GLB reports `"generator": "Khronos glTF Blender I/O v5.2.39"` | BLD-044, BLD-045 |
| Bundled Python | 3.13 (Blender 5.1 moved to Python 3.13; the extension site-packages path in the run log is `python3.13`) | BLD-006, BLD-045 |
| `docs.blender.org/api/current/` | **Already documents Blender 5.3**, not 5.2. The page title is "Blender 5.3 Python API Documentation" | BLD-003 |

**The trap:** the "current" docs describe 5.3 and do not match the installed 5.2 build. Comparing the two `bpy.ops.export_scene.gltf` signatures, and probing the installed 5.2 operator (section 20), shows these differences:

| Exporter option | 5.2 (installed, verified) | 5.3 docs ("current") |
|---|---|---|
| WebP side-car images | `export_image_add_webp`, `export_image_webp_fallback` | `export_image_add_compressed_images`, `export_compressed_images_fallback`, `export_compressed_images_type`, `export_use_ktx_compression`, `export_ktx_zstd_level` |
| Collection centring | `at_collection_center` (bool) | `collection_center_mode` (enum), `collection_center_object` |
| Point clouds | `export_pointclouds` not present | `export_pointclouds=True` |

**Rule for TITAN scripts:** cite and read `https://docs.blender.org/api/5.2/...` and `https://docs.blender.org/manual/en/5.2/...`. Build exporter kwargs by filtering against `bpy.ops.export_scene.gltf.get_rna_type().properties.keys()`, as the PoC does, so a 5.3 upgrade degrades gracefully instead of raising `TypeError`.

---

## 1. Headline findings

1. **Run headless with exit codes.** Use `blender --background --factory-startup --python-exit-code 1 --python script.py -- <args>`. Arguments are processed in order. Everything after `--` reaches `sys.argv` untouched. Verified: the first PoC run raised an exception and returned exit code 1 (BLD-001, BLD-045).
2. **The Geometry Nodes modifier API changed in Blender 5.2.** The 4.x/5.0 idiom `mod["Socket_2"] = 5.0` is replaced by `mod.properties.inputs.<identifier>.value = 5.0`. Any GN-driving code copied from tutorials is likely broken in 5.2 (BLD-007).
3. **Other 5.0 breaking changes that affect pipeline scripts:**
   - `Material.use_nodes` is deprecated: it always returns True and setting it does nothing (BLD-040).
   - `scene.node_tree` was removed in favour of `scene.compositing_node_group`.
   - Dict-style access to add-on/RNA properties (`scene['cycles']`) was removed.
   - The engine identifier changed from `BLENDER_EEVEE_NEXT` to `BLENDER_EEVEE`.
   - The legacy Action API (`action.fcurves`) was removed.
   - The UV select properties changed.
   - The BGL module was removed.
   - Collada (.dae) import/export was removed (BLD-005, BLD-008).
4. **Roblox caps each mesh at 20,000 triangles.** Meshes must be watertight, have no n-gons, and have volume (BLD-047).
5. **glTF imports split by primitive.** Each glTF primitive (one per material on a mesh) becomes its own MeshPart inside a nested Model. Roblox also states "Mesh objects can only have one material assigned". Author **one material per kit module** (use an atlas), or every material slot becomes an extra MeshPart and an extra draw call (BLD-046, BLD-048).
6. **Roblox instancing rewards importing each kit module once and duplicating it in Studio.** Identical `MeshContent` plus identical SurfaceAppearance share one draw call. Roblox explicitly names "an entire scene is imported at once" as the common cause of missed instancing. Export **per module** and place by data, not by baking whole chunks (BLD-053).
7. **Use Roblox's automatic LOD rather than exporting LOD meshes.**
   - `MeshPart.RenderFidelity = Automatic` switches detail at 250 and 500 studs (BLD-050).
   - Streaming plus SLIM keeps cloud-generated stand-ins visible once models stream out (BLD-054, BLD-055).
   - Blender LODs are only needed to fit the 20k-triangle budget, or for far "silhouette" chunk meshes.
8. **There is no collision-proxy naming convention on import.** Only `_Att`, `_OuterCage` and `_InnerCage` are special (BLD-050). Collision has to come from `CollisionFidelity` (Box/Hull/Default/PreciseConvexDecomposition/Tunable) or from invisible primitive parts, which Roblox recommends for large complex meshes (BLD-053).
9. **Scale and axis.**
   - glTF is +Y up, and Blender's exporter converts Z-up to Y-up by default (`export_yup=True`).
   - Roblox's importer defaults to `Scale Unit = Studs`, so pre-scale mesh data by **3.57** (project constant in `titan_lib/titan_world.py`; 1 stud = 28 cm per BLD-056, so 3.5714 exactly).
   - Observed in this project's earlier imports: the importer lands Blender `(x,y,z)` at Roblox `(-x, z, y)`. That is a **180° yaw** relative to `titan_world.py`'s `to_roblox()` mapping `(x, z, -y)`. Correct it on every world-placed import (section 17.3).
10. **Prefer Roblox Terrain over mesh terrain for most of the 8 km.** Studio imports heightmaps at **1 px = 4 studs**, up to **4096 x 4096 px** (16,384 studs ≈ 4.59 km). The 8 km region is 28,560 studs, which needs **2 x 2 heightmap tiles** (BLD-058, BLD-059). A mesh terrain under the 20k-triangle cap needs at least 400 chunks at 4 m grid spacing (section 8).
11. **Large coordinates.** The world spans ±14,280 studs from a centred origin. Community DevForum reports describe precision jitter from about 8,000 studs, though thresholds vary widely and none of this is official (BLD-062). Prototype a traversal test early.

---

## 2. Background-mode execution (BLD-001, BLD-045)

Verified argument semantics from the 5.2 manual:

| Flag | Meaning (manual) | TITAN use |
|---|---|---|
| `-b`, `--background` | "Run in background (often used for UI-less rendering)." Audio is disabled. | Always |
| `--factory-startup` | Skip the user's startup.blend and preferences | Always, for reproducibility. Note: user extensions still log "Failed to remove ... charset_normalizer" noise on this PC (harmless, seen in the PoC run) |
| `-P`, `--python <file>` | Run the script file | Always |
| `--python-expr <expr>` | Run an expression | Quick probes |
| `--python-exit-code <code>` | "Set the exit-code in [0..255] to exit if a Python exception is raised (only for scripts executed from the command line)" | `1`, so build tools and CI see failures |
| `--addons a,b` | Enable extra add-ons, comma-separated, no spaces | Only if a non-core add-on is required |
| `-y` / `-Y` | Enable or disable auto-exec of scripts in .blend files (disabled is the default) | Keep the default when opening third-party .blend files |
| `--` | "End option processing, following arguments passed unchanged. Access via Python's sys.argv." | Script arguments |
| Order | "Arguments are executed in the order they are given" | Put the .blend before `--python`, so the script sees the loaded file |

Canonical command:

```
"C:/Program Files/Blender Foundation/Blender 5.2/blender.exe" --background --factory-startup ^
  [chunk_0412.blend] --python-exit-code 1 --python 08_BLENDER_SCRIPTS/x.py -- --chunk 0412 --out 19_EXPORTS/...
```

Inside the script: `argv = sys.argv[sys.argv.index("--")+1:]`, then `argparse`. To start from empty, call `bpy.ops.wm.read_factory_settings(use_empty=True)` (5.2 signature verified, BLD-065). Save with `bpy.ops.wm.save_as_mainfile(filepath=...)`.

Startup cost on this machine was about 45–60 s per process, mostly Blender start-up from a OneDrive path. **Batch many modules per process rather than one process per asset.**

---

## 3. bpy vs bmesh for procedural modular buildings (BLD-014, BLD-015, BLD-042)

| Approach | Use for | Notes |
|---|---|---|
| **bmesh** (`bmesh.new()`, `bm.verts.new`, `bm.faces.new`, `bmesh.ops.*`, `bm.to_mesh(me)`, `bm.free()`) | Kit modules: walls, door/window cut-outs, trims, stairs. Anything needing exact topology control (quads only, watertight) | No operator context needed, so it is safe in background mode. Deterministic. Remember `bm.free()`. Useful ops (5.2 signatures verified): `create_grid`, `create_cube`, `extrude_face_region`, `inset_region`, `solidify`, `bisect_plane`, `bridge_loops`, `triangulate(quad_method, ngon_method)`, `remove_doubles(dist)`, `dissolve_degenerate(dist)`, `recalc_face_normals`, `translate`/`scale(vec, verts)`, `delete(geom, context)`. 5.0 added UV-select APIs on BMLoop/BMFace (`uv_select_vert`, `uv_select_set()` and others) and removed `BMLoopUV.select` (BLD-005). |
| **`Mesh.from_pydata(vertices, edges, faces, shade_flat=True)`** | Bulk arrays (terrain grids, generated road ribbons) | Fastest for big regular grids. Call `me.validate()` and `me.update()` afterwards. In 5.1, `validate()` also fixes non-finite multires data (BLD-006). |
| **`bpy.ops.mesh.*` / `bpy.ops.object.*`** | Operations that only exist as operators: `uv.smart_project`, `object.bake`, `object.modifier_apply`, `object.origin_set` | Need correct mode, selection and active object. Use `with bpy.context.temp_override(...)` when context is missing. Slowest and most fragile in batch. |
| **Geometry Nodes** (section 4) | Parametric variation: facade scattering, Buildify-style assembly, road furniture along curves | Realize, then apply the modifier before export. |

**Recommendation:** write kit modules in **bmesh** (the PoC pattern: quads only, explicit rim faces, origin baked into the coordinates, scale applied to mesh data). Assemble buildings from modules as **collection instances / linked duplicates** (section 5), and keep GN for variation.

---

## 4. Geometry Nodes from Python (BLD-007, BLD-011, BLD-012, BLD-023, BLD-024, BLD-025)

- Create a tree with `ng = bpy.data.node_groups.new("TITAN_Facade", "GeometryNodeTree")`. Interface sockets use `ng.interface.new_socket(name, in_out='INPUT'|'OUTPUT', socket_type='NodeSocketGeometry', parent=None)` and `new_panel(...)`. The 3.x `ng.inputs.new()` API no longer exists, and 5.0 allows tree interface items to be looked up by identifier.
- Attach it with `mod = obj.modifiers.new("GN", 'NODES'); mod.node_group = ng`. The operator alternative is `bpy.ops.node.new_geometry_nodes_modifier()`.
- **5.2 change:** set inputs with `mod.properties.inputs.<identifier>.value = ...`, `.type = "ATTRIBUTE"` and `.attribute_name = ...`. Set outputs with `mod.properties.outputs.<identifier>.attribute_name`. The old `mod["Socket_2"]`, `mod["Socket_2_use_attribute"]` and similar keys are gone. `NodesModifier.properties` is a read-only `NodesModifierProperties` (BLD-023). The Compare and Random Value node socket identifiers also changed in 5.2.
- 5.0 introduced GN-based modifiers (Array, Scatter on Surface, Instance on Elements, Randomize Instances, Curve to Tube, Geometry Input). The legacy Array modifier remains "for now" (BLD-011).
- 5.2: GN modifiers now work on Empty objects and on collection instances (BLD-012).
- **Before export:** instances must become real mesh data, or they are lost or exported only experimentally.
  - Add a **Realize Instances** node at the end of the tree. The manual warns "performance can become much worse when the input contains many instances of complex geometry" (BLD-025).
  - Then call `bpy.ops.object.modifier_apply(modifier="GN")`, or `bpy.data.meshes.new_from_object(obj.evaluated_get(depsgraph))`.
  - Alternatively, `export_apply=True` evaluates modifiers at export. Note the exporter warning: it "prevents exporting shape keys" (BLD-002).
  - `export_gn_mesh` ("Geometry Nodes Instances (Experimental)") exists in 5.2 but is experimental. **Don't rely on it for Roblox.**
- **For Roblox:** do *not* realize thousands of repeated props into one mesh. That defeats Roblox instancing (BLD-053) and hits the 20k cap. Realize only per-module geometry (a facade panel). Export the repeated placements as data (a transform list: JSON/CSV, or glTF extras via `export_extras=True`) and rebuild them in Studio with clones of one imported MeshPart.

---

## 5. Collection instances and linked libraries for a chunked world (BLD-010, BLD-016, BLD-017, BLD-041)

- **Linking with `bpy.data.libraries.load()`.** 5.2 signature: `load(filepath, *, link=False, pack=False, relative=False, set_fake=False, recursive=False, reuse_local_id=False, assets_only=False, clear_asset_data=False, create_liboverrides=False, reuse_liboverrides=False, create_liboverrides_runtime=False)`.

  ```python
  with bpy.data.libraries.load(kit_path, link=True) as (src, dst):
      dst.collections = [n for n in src.collections if n.startswith("KIT_")]
  ```

  - `link=True` references the data: edits in the kit propagate, and data stays read-only.
  - `link=False` appends a local copy.
  - `pack=True` is new in 5.0: "packed linked data" stays linked/read-only but is stored inside the file, so it survives a missing library.
  - 5.2 exposes `src.libraries` (the libraries the loaded file itself links), for dependency audits.
- **Instancing a linked collection:**

  ```python
  o = bpy.data.objects.new(name, None)
  o.instance_type = 'COLLECTION'
  o.instance_collection = coll
  ```

  Then link `o` to a chunk collection. The operator form is `bpy.ops.object.collection_instance_add(collection=..., location=...)`. The manual: a linked collection with Instance Collections enabled "will be referenced through an object created inside the current blend-file, which can be transformed".
- **Making instances real for export:** `bpy.ops.object.duplicates_make_real(use_base_parent=False, use_hierarchy=False)`, then `make_single_user`. For Roblox you usually **don't**: export the module once (section 14) and the instance transforms as data.
- **Library maintenance:** `bpy.ops.wm.lib_relocate`, `wm.lib_reload`; `wm.link` / `wm.append` for UI-equivalent operations.
- **File-size note:** 5.0 changed the .blend format to support larger buffers (BLD-010).
- **Proposed TITAN layout:**
  - `09_BLENDER_PROJECTS/kits/*.blend`: one kit per style; modules as collections `KIT_<style>_<module>`; marked as assets.
  - `09_BLENDER_PROJECTS/chunks/chunk_<i>_<j>.blend`: links kit collections, holds terrain, roads and unique meshes for one cell.
  - Export scripts open one chunk at a time (`blender -b chunk.blend --python export_chunk.py`).
- **Collection Exporters (since 4.2, present in 5.2):**
  - `bpy.ops.collection.exporter_add(name='IO_FH_gltf2')` attaches a glTF exporter to the active collection. The handler id `IO_FH_gltf2` was verified in the installed add-on source.
  - Run with `exporter_export(index=0)` or `export_all()`.
  - Useful for artists. Scripts should still call `export_scene.gltf` directly for full control.

---

## 6. Asset Browser and asset libraries via Python (BLD-013, BLD-018, BLD-019, BLD-020, BLD-021, BLD-022)

- Mark an asset with `id.asset_mark()`, then fill `id.asset_data` (`AssetMetaData`): `.description`, `.author`, **`.license`**, **`.copyright`**, `.catalog_id` (a UUID string from `blender_assets.cats.txt`), and `.tags.new("wall")`. Generate previews with `id.asset_generate_preview()` (needs a GPU context; in background it may need `gpu.init()`, which is new in 5.2). Clear with `id.asset_clear()`.
- **Use `license`, `copyright` and `author` on every third-party asset.** They make the legal ledger (LEGAL_ASSET_RESOURCES.md) machine-checkable inside the .blend.
- Register a library with `bpy.ops.preferences.asset_library_add(directory=..., name=..., remote_url='', type='LOCAL')`; the 5.2 signature includes `remote_url` and `type`. Inspect `bpy.context.preferences.filepaths.asset_libraries` (`UserAssetLibrary.name/path/import_method/use_relative_path`).
- `import_method` defaults to `'PACK'` in 5.2, the new 5.0 packing method.
- 5.2 change: `PreferencesFilePaths.active_asset_library` no longer indexes `asset_libraries` directly, because "All Libraries" and "Essentials" are now listed.
- 5.2 added **online (remote) asset libraries**, which need "Allow Internet Access". Treat those assets like any web download (licence check first).
- 5.0 removed `bpy.types.AssetHandle` (use `AssetRepresentation`), `AssetCatalogPath`, and `UILayout.template_asset_view()` (BLD-005).
- `libraries.load(..., assets_only=True)` limits loading to marked assets, which helps when linking from a kit library.

---

## 7. Curve-based road generation (BLD-029, BLD-030, BLD-011)

- **Classic method:** a road cross-section module (lane, kerb, sidewalk), modelled along +X with its origin at the centre of the start edge, plus an **Array** modifier (`fit_type='FIT_CURVE'`, `curve=`, `use_merge_vertices=True`) and a **Curve** modifier (`object=`, `deform_axis='POS_X'`). The manual notes the Curve modifier "works in global space", so the mesh origin must coincide with the curve origin.
- **5.x GN method:** the new GN **Array** modifier can distribute "along a line, circle, curve", and **Curve to Tube** "generates a UV map". Alternatively, a custom tree: Curve, Resample Curve (spacing = module length), Instance on Points with Align Euler to Vector (tangent), then Realize Instances. Tree position and length give UVs that tile along the road.
- **Splines from data:** create `bpy.data.curves.new(name, 'CURVE')` with `spline = cu.splines.new('POLY'|'BEZIER')`, `spline.points.add(n)` and `points[i].co = (x, y, z, 1)`. Drape the road on terrain by sampling the elevation function (`titan_world.py`) at each point.
- **Roblox constraints:** apply the modifiers before export. Split long roads into segments of **≤ 20k triangles** and **≤ 2048 studs on any axis** (BasePart size limit, BLD-057), ideally one segment per world chunk, with seams on chunk borders. Use one material per segment, and use Box or invisible-part collision for flat road decks (section 12).

---

## 8. Terrain from heightmaps (BLD-026, BLD-027, BLD-058, BLD-059)

**Option A: Roblox Terrain (recommended for the bulk ground).**
- Studio's Terrain Editor Import tool takes a heightmap and an optional colormap (colours map to terrain materials). **1 px = 4 studs; maximum 4096 x 4096 px (.png/.jpg).**
- TITAN: 8,000 m x 3.57 = **28,560 studs ≈ 7,140 px**, so **2 x 2 tiles** (about 3,570 px each). Export them from the same elevation function the Blender scripts use (`titan_world.py`), with a shared height range so seams match.
- Advantages: voxel terrain gets LOD, collision and streaming from the engine, with no 20k-triangle cap.

**Option B: mesh terrain chunks (for hero areas, cliffs, or stylised ground).**
- Grid: `bmesh.ops.create_grid(x_segments, y_segments, size, calc_uvs=True)`, or `from_pydata` for speed. Displace with a **Displace** modifier. Image texture coordinates use UV; direction Z; `strength` and `mid_level` follow `offset = (texture_value - Midlevel) x Strength`. Or write Z directly from the elevation function in Python, which is faster and exact.
- **Budget math:** an N x N quad grid has 2N² triangles, and 2N² ≤ 20,000 gives **N ≤ 100**. With 100 x 100 quads:

  | Grid spacing | Chunk size | Chunks for 8 km | Studs per chunk |
  |---|---|---|---|
  | 2 m | 200 m | 1,600 | 714 |
  | 4 m | 400 m | 400 | 1,428 (< 2048 limit) |

- **Decimate:** `DecimateModifier` (`decimate_type` 'COLLAPSE'/'UNSUBDIV'/'DISSOLVE', `ratio`, `use_collapse_triangulate`, `use_symmetry`, `iterations`, `angle_limit`, and read-only `face_count`). The manual notes the ratio counts triangles, so quad meshes keep more faces than expected unless Triangulate is on. Use 'DISSOLVE' (planar) on flat urban pads and 'COLLAPSE' on hills. **Lock chunk borders** (a vertex group excluding the border, via `vertex_group` / `invert_vertex_group`) so neighbouring chunks stay crack-free.
- **Collision:** mesh terrain needs care. Earlier project imports found that the Default fidelity hull floats 0.4–2.6 studs above roads, and recomputing as PreciseConvexDecomposition via `AssetService:CreateMeshPartAsync` fixed it (internal note, BLD-063). Prefer Roblox Terrain for walkable ground.

---

## 9. UV automation and texel density (BLD-031, BLD-032, BLD-048)

- 5.2 operator signatures (verified):
  - `bpy.ops.uv.smart_project(angle_limit=1.15192, margin_method='SCALED', rotate_method='AXIS_ALIGNED_Y', island_margin=0.0, area_weight=0.0, correct_aspect=True, scale_to_bounds=False)`
  - `bpy.ops.uv.cube_project(cube_size=1.0, correct_aspect=True, clip_to_bounds=False, scale_to_bounds=False)`
  - `bpy.ops.uv.unwrap(method='CONFORMAL', ...)`
  - `bpy.ops.uv.pack_islands(..., margin=0.001, shape_method='CONCAVE')`
  - `bpy.ops.uv.average_islands_scale(scale_uv=False, shear=False)`
  - `bpy.ops.uv.lightmap_pack(...)`
  - All need Edit Mode with faces selected, so call them inside `temp_override`.
- **Modular kits:** use **world-space box projection written in bmesh** (PoC `box_uvs()`): u/v come from the dominant normal axis and world metres. Modules then tile seamlessly across neighbours, with no operator context needed. `cube_project` is the operator equivalent.
- **Roblox UV rules (BLD-048):** "Single UV Set" (only the first UV map is used); "All UVs must be created within a 0:1 space"; overlaps allowed. In practice, tiling beyond 0..1 is common on Roblox meshes. Because the spec says 0..1, the PoC keeps UVs inside 0..1, and the TITAN approach should be tested in Studio before relying on wrapping.
- **Texel density target (derived from Roblox's stated defaults):**

  | Reference | Density |
  |---|---|
  | Parts | 1024 px per 8 studs = 128 px/stud ≈ 457 px/m |
  | Terrain | 512 px per 8 studs = 64 px/stud ≈ 228 px/m |
  | Roblox guidance | 512 px for 10 x 10 studs, 1024 for 20 x 20 studs (about 51 px/stud) |

  Suggested TITAN targets: **≈256 px/m (≈72 px/stud) for world architecture** and 512 px/m for hero props. Compute density in a validator as `sqrt(uv_area * tex_px² / world_area)` per face. Blender has no built-in texel-density readout in the 5.2 API pages reviewed, so compute it in Python.

---

## 10. Texture baking for atlases (BLD-033, BLD-034, BLD-004)

- 5.2 signature: `bpy.ops.object.bake(type='COMBINED', pass_filter=set(), filepath='', width=512, height=512, margin=16, margin_type='EXTEND', use_selected_to_active=False, max_ray_distance=0.0, cage_extrusion=0.0, cage_object='', normal_space='TANGENT', normal_r='POS_X', normal_g='POS_Y', normal_b='POS_Z', target='IMAGE_TEXTURES', save_mode='INTERNAL', use_clear=False, use_cage=False, use_split_materials=False, use_automatic_name=False, uv_layer='')`. Baking is a **Cycles** feature (manual section render/cycles/baking), so set `scene.render.engine = 'CYCLES'`.
- **Atlas workflow per module family:**
  1. Duplicate the modules and give the copy a second UV map (`lightmap_pack` or `smart_project` plus `pack_islands`).
  2. Create the target image with `bpy.data.images.new(name, w, h, alpha=False)` and an Image Texture node selected in each material.
  3. Bake DIFFUSE (with `pass_filter={'COLOR'}`), ROUGHNESS, NORMAL (tangent space; glTF and Roblox both want tangent-space +Y "OpenGL" normals, which match Blender's default `normal_g='POS_Y'`) and EMIT.
  4. Make the baked UV map the only/first UV map.
  5. Assign one atlas material.
- **High to low:** use `use_selected_to_active=True` with `cage_extrusion` / `max_ray_distance` or a cage object.
- **Output for Roblox SurfaceAppearance (BLD-048, BLD-051):**
  - Albedo (RGB, 24-bit) to ColorMap
  - Normal (RGB, OpenGL tangent space) to NormalMap
  - Roughness (8-bit grey) to RoughnessMap
  - Metalness (8-bit grey) to MetalnessMap
  - Emissive mask (8-bit grey)
- **glTF packing:** the exporter writes metallic/roughness as glTF's packed metallicRoughness texture (B = metal, G = rough), plus normal, emissive, occlusion. Roblox's importer creates SurfaceAppearance from these when the Principled BSDF is wired as Roblox's "Blender texture settings" page shows: Image Texture Color to Base Color / Metallic / Roughness; Normal via a Normal Map node (BLD-052). Earlier project imports confirmed SurfaceAppearance creation from GLB (BLD-063).
- **Texture size:** 4096 x 4096 is the stated maximum, and the engine streams lower mips first. The same spec page also says "Roblox supports up to 1024 x 1024 pixel spaces for texture maps" in its UV section. **The page contradicts itself, so plan for 1024 px per module atlas** (2048 only for large hero sets) and test larger in Studio.

---

## 11. LOD generation (BLD-027, BLD-028, BLD-050, BLD-055)

- **Roblox import has no LOD-group convention** (only `_Att` / cage suffixes are special).
- The engine already does LOD: `RenderFidelity = Automatic` (highest < 250 studs, medium 250–500, lowest > 500), plus StreamingEnabled and SLIM, which needs a saved, Team-Create place.
- **Use Decimate in Blender to:**
  1. Bring any module under 20k triangles.
  2. Make *far-silhouette* chunk meshes (a whole district at 5–10 % ratio) that a TITAN streaming script shows beyond `StreamingTargetRadius`, if SLIM proves insufficient.
- **Naming (TITAN convention, not a Roblox one):** `<module>_LOD0` (source), `_LOD1` (ratio 0.5), `_LOD2` (0.2), `_LOD3` (0.05), with the same origin and the same material/atlas. Script: copy the object and data, add a `DECIMATE` modifier (`decimate_type='COLLAPSE'`, `ratio=r`, `use_collapse_triangulate=True`), then `modifier_apply`. Check `mod.face_count` and the triangle count after applying.

---

## 12. Collision proxy conventions (BLD-050, BLD-053, BLD-063)

- **Roblox options:**
  - `CanCollide` / `CanTouch` / `CanQuery`
  - `CollisionFidelity`: `Box` (lowest memory), `Hull`, `Default`, `PreciseConvexDecomposition` (most expensive), `Tunable` (with a CollisionPrecision slider)
  - Collision geometry cannot be recomputed at runtime.
- Roblox's own advice: "For large and very complex objects, build out custom collisions using invisible parts when possible", and "for objects that don't require collisions, disable collisions and use box or hull fidelity, since the collision geometry is still stored in memory".
- **TITAN convention (proposal):**
  - Visual module `KIT_x_Wall_A`: `CanCollide=false`, `CollisionFidelity=Box` (cheapest stored geometry).
  - Collision proxy `KIT_x_Wall_A_COL`: a low-poly convex mesh or a set of boxes, exported in the same GLB as a sibling with the same origin. Post-import script sets `Transparency=1`, `CanCollide=true`, `CastShadow=false`, `CollisionFidelity=Hull` (or `Box` for single boxes).
  - Even better for boxes: export proxy *dimensions* as glTF extras (`export_extras=True`) or JSON, and spawn native `Part`s in Studio. Native parts are cheaper than mesh collision.
- **Project lessons:** `_Collision` meshes that were single bounding boxes broke shop windows and stairs. Stairs need invisible WedgePart ramps. Precise collision fills window openings (BLD-063).

---

## 13. glTF exporter options that matter for Roblox (BLD-002, BLD-004, BLD-044, BLD-046, BLD-061)

| Option (5.2 name) | Default | TITAN value | Why |
|---|---|---|---|
| `export_format` | `''` (enum: `GLB`, `GLTF_SEPARATE`; `GLTF_EMBEDDED` only with an add-on preference) | `'GLB'` | Roblox handles .gltf and .glb the same; .glb is a single smaller file (BLD-061) |
| `use_selection` / `use_visible` / `use_active_collection` / `collection` | False / False / False / `''` | `use_selection=True` per module, or `collection=` per chunk | Per-object batch export |
| `export_apply` | False | **True** | Bakes modifiers (Array, Curve, Decimate, GN). Warning: no shape keys |
| `export_yup` | True | **True** | glTF convention. Roblox expects Y-up glTF; see the 180° note in 17.3 |
| `export_texcoords` / `export_normals` | True / True | True / True | Roblox uses one UV set |
| `export_tangents` | False | False | Roblox computes its own |
| `export_materials` | `'EXPORT'` | `'EXPORT'` (`'PLACEHOLDER'` for collision proxies) | Needed for SurfaceAppearance |
| `export_image_format` | `'AUTO'` | `'AUTO'` (PNG/JPEG) | **Avoid WebP/KTX2**: Roblox lists image import formats as png/jpg/gif/tga/bmp (BLD-046), so `export_image_add_webp` stays False |
| `export_draco_mesh_compression_enable` | False | **False** | No Roblox doc confirms Draco/meshopt decoding. Keep off (unverified, so treat as a risk) |
| `export_meshopt_compression_enable` | False | False | Same as Draco |
| `export_use_gltfpack` | False | False | Optional gltfpack step; quantization can shift positions |
| `export_extras` | False | **True** | Custom properties go to glTF extras (module id, collision hints). Whether Roblox keeps extras as Attributes is **unverified**; treat extras as data for TITAN's own tools |
| `export_cameras` / `export_lights` / `export_animations` | False / False / True | False / False / **False** | Static world meshes |
| `export_gpu_instances` | False | False | EXT_mesh_gpu_instancing; Roblox support undocumented |
| `export_gn_mesh` | False | False | Experimental; realize instead |
| `export_hierarchy_flatten_objs` | False | False (True only if non-uniform parent scales) | |
| `export_vertex_color` | `'MATERIAL'` | `'NONE'` unless vertex colour is used | Roblox imports vertex colours unless "Ignore Vertex Colors" is set |
| `will_save_settings` | False | False | Keep settings in code, not in the .blend |
| Scale | (no exporter scale option) | Pre-scale mesh data x3.57 **or** keep metres and set the importer Scale Unit | The Roblox importer's default Scale Unit is Studs (BLD-046) |

---

## 14. Per-object batch export (pattern)

```python
def export_module(obj, out_dir):
    for o in bpy.context.view_layer.objects: o.select_set(False)
    obj.select_set(True); bpy.context.view_layer.objects.active = obj
    kw = gltf_kwargs(filepath=os.path.join(out_dir, obj.name + ".glb"), export_format="GLB",
                     use_selection=True, export_apply=True, export_yup=True,
                     export_materials="EXPORT", export_extras=True,
                     export_animations=False, export_draco_mesh_compression_enable=False)
    return bpy.ops.export_scene.gltf(**kw)
```

- The module must sit at the world origin with its pivot where Roblox should pivot it. The importer's "Set Pivot to Scene Origin" is on by default, and "Use Imported Pivot" is on per object (BLD-046).
- Kit modules are authored at the origin. Placed instances are exported as transform data, not geometry.
- **Name mesh data differently from the object** (`Wall_A` vs `Wall_A_mesh`). If a glTF node and its mesh share a name, Studio appends `_Node` (BLD-046).
- Batch many modules in one Blender process. Write a JSON manifest (name, triangle count, bounds in studs, material, licence) next to the exports for the Studio-side import script.

---

## 15. Scene validation (BLD-035, BLD-036, BLD-037, BLD-047)

Validator checks, all done in bmesh so they run headless (the PoC `validate()` implements the first eight):

| Check | Implementation | Roblox reason |
|---|---|---|
| Non-manifold edges | `len(e.link_faces) != 2` (operator: `mesh.select_non_manifold(...)`) | "Watertight" |
| N-gons | `len(f.verts) > 4` (operator: `mesh.select_face_by_sides(number=4, type='GREATER')`) | "No N-gons" |
| Zero-area / degenerate faces | `f.calc_area() < 1e-8`; fix with `bmesh.ops.dissolve_degenerate` or `mesh.dissolve_degenerate(threshold=0.0001)` | Import errors, shading |
| Loose verts/edges | `not v.link_faces`; fix with `mesh.delete_loose()` | Clean data |
| Triangle budget | `sum(len(f.verts)-2)` ≤ 20,000 per mesh (and per material primitive) | Hard limit |
| Missing / extra materials | every slot filled; exactly 1 material per module | One MeshPart per primitive |
| Transforms applied | `matrix_world` has identity scale and rotation (translation is 0 for kit modules); fix with `object.transform_apply(location, rotation, scale)` | Predictable pivots and sizes |
| Origin check | min Z = 0, X/Y centred (kit rule: bottom-centre) | Snapping in Studio |
| UV maps | exactly one, inside 0..1 (unless the tiling exception is approved) | "Single UV Set" |
| Size | every axis ≤ 2048 studs | BasePart size limit (BLD-057) |
| Zero thickness | bounding box with no zero extent; volume > 0 | "Volume" |
| Normals | `bmesh.ops.recalc_face_normals`; optionally interior-face check `mesh.select_interior_faces()` | Back-face culling (Make Double Sided is off by default) |
| Names | ASCII, unique, no `_Att` / `_OuterCage` / `_InnerCage` suffix by accident | Importer auto-converts those (BLD-050) |
| Licence metadata | `asset_data.license` / `copyright` set on every third-party ID | Legal ledger |

---

## 16. Memory tips for huge scenes (BLD-010, BLD-038, BLD-039, BLD-007)

- **One chunk per .blend**, linking kits rather than appending. Open, process and export one chunk per Blender process, and let the process exit to free memory.
- Purge orphans: `bpy.data.orphans_purge(do_local_ids=True, do_linked_ids=True, do_recursive=True)` (the BlendData method; the doc default is `do_recursive=False`), or `bpy.ops.outliner.orphans_purge(do_local_ids=True, do_linked_ids=True, do_recursive=True)`. Delete in bulk with `bpy.data.batch_remove(ids)`.
- Free bmesh objects (`bm.free()`), and avoid realizing instances until export.
- 5.2 adds `bpy.data.all_ids` (iterate all data-blocks) and `bpy.data.file_path_foreach(...)` options to audit texture paths before export (BLD-007).
- Find unused data with `bpy.data.user_map(subset=..., key_types=..., value_types=...)`.
- Images: load at the final resolution; don't keep 8K sources packed in chunk files.

---

## 17. Roblox import constraints that shape the Blender export

### 17.1 Hard and soft limits

| Constraint | Value | Source |
|---|---|---|
| Triangles per mesh | ≤ 20,000 | BLD-047 |
| Geometry | watertight, no n-gons (quads where possible), not zero thickness | BLD-047 |
| Materials | "Mesh objects can only have one material assigned" | BLD-048 |
| glTF hierarchy | top Model, then a Model per glTF mesh, then **one MeshPart per primitive** | BLD-046 |
| UV | single UV set, 0..1, overlaps OK | BLD-048 |
| Texture size | up to 4096 x 4096 stated; 1024 recommended for large objects; the page also says 1024 in the UV section | BLD-048 |
| PBR maps | Color, Normal (OpenGL tangent), Roughness, Metalness, Emissive | BLD-048, BLD-051 |
| Part size | each axis 0.001–2048 studs (physics treats < 0.05 as 0.05) | BLD-057 |
| Units | 1 stud = 28 cm | BLD-056 |
| Rig/skin (not needed for world) | ≤ 4 influences, frozen bones | BLD-047 |
| Auto-converted names | `_Att` to Attachment, `_OuterCage` to WrapTarget, `_InnerCage` + `_OuterCage` to WrapLayer | BLD-050 |

### 17.2 Importer settings to standardise (BLD-046)

| Setting | Recommended | Default |
|---|---|---|
| Import Only As Model | on | on |
| Upload to Roblox | on for final, off for iteration | on |
| Add to Workspace | on (also grants the place permission to use the asset) | on |
| Insert Using Scene Position | on for world chunks | off |
| Set Pivot to Scene Origin | on | on |
| Anchored | **on** | off |
| Scale Unit | Studs (mesh already x3.57) | Studs |
| Merge Meshes | off (keeps instancing) | off |
| World Forward / World Up | Front / Top (defaults) | |

Save these as a preset; the project already uses a "GemMap" preset (BLD-063).

### 17.3 Axis and the 180° rotation

- glTF +Y up: Blender `(x, y, z)` becomes glTF `(x, z, -y)`. Verified in the PoC: the exported POSITION max is `[7.14, 11.424, 0.357]`, so wall height ended up on Y.
- Project observation from 106+ GLB imports (BLD-063): the importer lands Blender `(x, y, z)` at Roblox `(-x, z, y)`, a 180° turn about Y compared with the glTF frame. `titan_world.py` `to_roblox()` assumes `(x, z, -y)`.
- **Choose one fix and apply it everywhere:**
  - (a) In Studio after import: `model:PivotTo(CFrame.Angles(0, math.pi, 0) * model:GetPivot())`, per module about its own pivot (the gem-map practice).
  - (b) In Blender before export: rotate exported data 180° about Z.
- (a) keeps Blender files "true". **Verify with an asymmetric test module.** The PoC wall is mirror-symmetric, so add a +X marker notch for the axis test.

### 17.4 Performance-driven export rules (BLD-053, BLD-054, BLD-055)

- Import each unique module once and clone it in Studio. Identical MeshContent plus identical SurfaceAppearance means one draw call.
- Small anchored props: `CollisionFidelity=Box`, or CanCollide/CanTouch/CanQuery all false.
- Use `StreamingEnabled` (the default for new places) with `ModelStreamingMode` per chunk model (Atomic for buildings) and SLIM for distant stand-ins.

---

## 18. 4.x to 5.x changes to watch in TITAN code

| Area | 4.x | 5.x | Version | Source |
|---|---|---|---|---|
| GN modifier inputs | `mod["Socket_2"] = v` | `mod.properties.inputs.<id>.value = v` | 5.2 | BLD-007 |
| Material nodes | `mat.use_nodes = True` needed | Deprecated; always True, no effect; removal planned in 6.0 | 5.0 | BLD-005, BLD-040 |
| Compositor | `scene.use_nodes`, `scene.node_tree` | `scene.compositing_node_group` (use_nodes deprecated) | 5.0 | BLD-005 |
| RNA props via dict | `scene['cycles']` | Unsupported; use the RNA path or `bl_system_properties_get()` | 5.0 | BLD-005 |
| EEVEE id | `BLENDER_EEVEE_NEXT` | `BLENDER_EEVEE` | 5.0 | BLD-005 |
| Action API | `action.fcurves` | Channelbags (`anim_utils.action_ensure_channelbag_for_slot`) | 5.0 | BLD-005 |
| BGL | available (deprecated) | Removed; use the `gpu` module | 5.0 | BLD-005 |
| UV select | `MeshUVLoopLayer.vertex_selection`, `BMLoopUV.select` | `.uv_select_vert`/`_edge`/`_face` attributes; `BMLoop.uv_select_vert` | 5.0 | BLD-005 |
| Boolean solver | `'FAST'` | `'FLOAT'` | 5.0 | BLD-005 |
| Image format | `file_format` | set `media_type` first | 5.0 | BLD-005 |
| Grease Pencil / Annotations | `GreasePencil` = annotations | Renamed to `Annotation*` | 5.0 | BLD-005 |
| Collada | `wm.collada_export` | Removed | 5.0 | BLD-008 |
| Linking | `libraries.load(link=...)` | `+ pack=` (packed linked data) | 5.0 | BLD-010, BLD-016 |
| Asset library import | Append / Link | default `'PACK'` | 5.0/5.2 | BLD-013, BLD-021 |
| Python | 3.11 | 3.13 | 5.1 | BLD-006 |
| Background GPU | n/a | `gpu.init()` for GPU work with `--background` | 5.2 | BLD-007 |
| glTF exporter | n/a | meshopt export, point-cloud export, hooks can stop export | 5.2 | BLD-009 |
| glTF exporter (5.3 docs) | `export_image_add_webp`, `at_collection_center` | `export_image_add_compressed_images`, `collection_center_mode` | 5.3 | BLD-002, BLD-003 |
| Private modules | `rna_info`, `bl_ui_utils` and others importable | Now private; don't import them | 5.0 | BLD-005 |

---

## 19. API quick reference (Blender 5.2, verified)

| Task | API / operator | Blender 5.x status | Source id |
|---|---|---|---|
| Run headless with an error code | `blender -b --factory-startup --python-exit-code 1 -P x.py -- args` | Unchanged; verified on 5.2.0 | BLD-001, BLD-045 |
| Read script args | `sys.argv[sys.argv.index("--")+1:]` | Unchanged | BLD-001 |
| Empty scene | `bpy.ops.wm.read_factory_settings(use_empty=True)` | Present 5.2 | BLD-065 |
| Save .blend | `bpy.ops.wm.save_as_mainfile(filepath=...)` | Present 5.2 | BLD-065 |
| Build mesh | `bmesh.new()`, `bm.verts.new`, `bm.faces.new`, `bm.to_mesh(me)`, `bm.free()` | Present 5.2; verified in PoC | BLD-014, BLD-045 |
| Bulk mesh | `Mesh.from_pydata(vertices, edges, faces, shade_flat=True)`, `Mesh.validate(verbose=False, clean_customdata=True)` | Present 5.2 (5.1: validate fixes multires NaNs) | BLD-042, BLD-006 |
| Grid / cube | `bmesh.ops.create_grid(bm, x_segments, y_segments, size, matrix, calc_uvs)` / `create_cube` | Present 5.2 | BLD-015 |
| Scale geometry | `bmesh.ops.scale(bm, vec, space, verts)` | Present 5.2; used in PoC | BLD-015, BLD-045 |
| Triangulate | `bmesh.ops.triangulate(bm, faces, quad_method='BEAUTY', ngon_method='BEAUTY')` | Present 5.2 | BLD-015 |
| Fix normals | `bmesh.ops.recalc_face_normals(bm, faces)` | Present 5.2 | BLD-015 |
| Merge by distance | `bmesh.ops.remove_doubles(bm, verts, dist)` / `bpy.ops.mesh.remove_doubles(threshold=0.0001)` | Present 5.2 | BLD-015, BLD-035 |
| Evaluated mesh copy | `bpy.data.meshes.new_from_object(obj_eval, preserve_all_data_layers=False, depsgraph=None)` | Present 5.2 | BLD-042 |
| Apply modifier | `bpy.ops.object.modifier_apply(modifier='', single_user=False, ...)` | Present 5.2 | BLD-034 |
| Apply transforms | `bpy.ops.object.transform_apply(location=True, rotation=True, scale=True, properties=True, ...)` | Present 5.2 | BLD-034 |
| Set origin | `bpy.ops.object.origin_set(type='GEOMETRY_ORIGIN', center='MEDIAN')` | Present 5.2 | BLD-034 |
| GN node group | `bpy.data.node_groups.new(name, 'GeometryNodeTree')`; `tree.interface.new_socket(name, in_out=, socket_type=)` | Present 5.2 | BLD-024 |
| GN modifier inputs | `mod.properties.inputs.<identifier>.value` | **Changed in 5.2** (was `mod["id"]`) | BLD-007, BLD-023 |
| Realize instances | GN node "Realize Instances" (`GeometryNodeRealizeInstances`) | Present | BLD-025 |
| Instance a collection | `obj.instance_type='COLLECTION'`; `obj.instance_collection=coll` / `bpy.ops.object.collection_instance_add(collection=...)` | Present 5.2 | BLD-034, BLD-017 |
| Make instances real | `bpy.ops.object.duplicates_make_real(use_base_parent=False, use_hierarchy=False)` | Present 5.2 | BLD-034 |
| Link / append from a .blend | `bpy.data.libraries.load(path, link=, pack=, relative=, assets_only=, ...)` | `pack` new in 5.0; `input.libraries` in 5.2 | BLD-016, BLD-007 |
| Write a subset .blend | `bpy.data.libraries.write(filepath, datablocks, path_remap='NONE', fake_user=False, compress=False)` | Present 5.2 | BLD-016 |
| Mark asset | `id.asset_mark()`, `id.asset_data.license / copyright / author / catalog_id / tags.new()` | Present 5.2 | BLD-019, BLD-020 |
| Add asset library | `bpy.ops.preferences.asset_library_add(directory=, name=, remote_url='', type='LOCAL')` | 5.2 adds remote libraries | BLD-022, BLD-013 |
| Road along curve | Array (`fit_type='FIT_CURVE'`) + Curve modifier; or 5.0 GN Array / Curve to Tube | GN modifiers new in 5.0 | BLD-029, BLD-030, BLD-011 |
| Heightmap displace | `obj.modifiers.new("D", 'DISPLACE')`, `.texture`, `.texture_coords='UV'`, `.strength`, `.mid_level` | Present | BLD-026 |
| Decimate | `obj.modifiers.new("Dec", 'DECIMATE')`, `.decimate_type`, `.ratio`, `.use_collapse_triangulate`, `.face_count` | Present 5.2 | BLD-027, BLD-028 |
| Smart UV | `bpy.ops.uv.smart_project(angle_limit=1.15192, island_margin=0.0, ...)` | Present 5.2 | BLD-032 |
| Cube UV | `bpy.ops.uv.cube_project(cube_size=1.0, ...)` | Present 5.2 | BLD-032 |
| Pack UV | `bpy.ops.uv.pack_islands(margin=0.001, shape_method='CONCAVE', ...)` | Present 5.2 | BLD-032 |
| Bake | `bpy.ops.object.bake(type=, width=, height=, margin=16, use_selected_to_active=, cage_extrusion=, target='IMAGE_TEXTURES', ...)` | Present 5.2 (Cycles) | BLD-034, BLD-033 |
| Non-manifold select | `bpy.ops.mesh.select_non_manifold(extend=True, use_wire=True, use_boundary=True, use_multi_face=True, use_non_contiguous=True, use_verts=True)` | Present 5.2 | BLD-035, BLD-036 |
| N-gon select | `bpy.ops.mesh.select_face_by_sides(number=4, type='GREATER', extend=True)` | Present 5.2 | BLD-035 |
| Degenerate cleanup | `bpy.ops.mesh.dissolve_degenerate(threshold=0.0001)`, `delete_loose(...)` | Present 5.2 | BLD-035, BLD-037 |
| Purge orphans | `bpy.data.orphans_purge(do_local_ids, do_linked_ids, do_recursive)` / `bpy.ops.outliner.orphans_purge(...)` | Present 5.2 | BLD-039, BLD-038 |
| Bulk delete IDs | `bpy.data.batch_remove(ids)` | Present 5.2 | BLD-039 |
| Iterate all IDs | `bpy.data.all_ids` | **New 5.2** | BLD-007 |
| glTF export | `bpy.ops.export_scene.gltf(filepath, export_format='GLB', use_selection, export_apply, export_yup, ...)` | 5.2 options differ from 5.3 docs (section 0) | BLD-002, BLD-003, BLD-044 |
| List exporter options | `bpy.ops.export_scene.gltf.get_rna_type().properties.keys()` | Works on 5.2 (PoC) | BLD-045 |
| Collection exporter | `bpy.ops.collection.exporter_add(name='IO_FH_gltf2')`, `exporter_export(index=0)`, `export_all()` | Present 5.2 | BLD-041, BLD-044 |
| Material nodes | `mat.node_tree.nodes` (no `use_nodes` needed) | `use_nodes` deprecated in 5.0 | BLD-040 |


---

## 20. Proof of concept: modular wall to GLB (run 2026-12-01)

**Script:** `titan/08_BLENDER_SCRIPTS/poc/poc_modular_wall_export.py`

**What it does:**
- Builds a 4.0 x 3.2 x 0.2 m wall with a 1.0 x 2.2 m door using bmesh. The topology is an explicit quad grid with the door cell removed, front and back skins, and rim quads, so it has 0 n-gons and is watertight.
- Puts the origin at the bottom-centre and box-projects UVs inside 0..1 (one 0..1 tile = 4 m, so 256 px/m at 1024 px).
- Applies one Principled BSDF material, `M_TITAN_PlasterWarm`.
- Scales the mesh data x3.57, so object transforms stay identity.
- Validates, exports with filtered kwargs, and reads back the GLB JSON chunk.

**Command:**

```
"C:/Program Files/Blender Foundation/Blender 5.2/blender.exe" --background --factory-startup --python-exit-code 1 --python poc_modular_wall_export.py -- --out "C:/Users/darkr/OneDrive/Documents/drip-skintel-blith/rob_stud/titan/19_EXPORTS/poc"
```

**Run 1: failed (exit code 1).** `AttributeError: 'Euler' object has no attribute 'to_vector'` in my validator. `mathutils.Euler` has no `to_vector()`; the fix is `Vector(euler)`. This also confirmed that `--python-exit-code 1` propagates script exceptions.

**Run 2: success (exit 0), about 45 s wall time.** Output:

```
POC: Blender 5.2.0 LTS
POC: validation {"faces": 22, "triangles_after_triangulation": 44, "non_manifold_edges": 0, "ngons": 0,
  "zero_area_faces": 0, "loose_verts": 0, "material_slots": ["M_TITAN_PlasterWarm"], "transforms_applied": true,
  "bounds_studs": {"x": [-7.14, 7.14], "y": [-0.357, 0.357], "z": [0.0, 11.424]}, "origin_bottom_centre": true}
INFO Draco is available ... bf_intern_draco_bridge.dll   INFO MeshOptimizer is available ... bf_intern_meshopt_bridge.dll
INFO: Primitives created: 1   INFO: Finished glTF 2.0 export in 0.546 s
POC: export result {'FINISHED'}
POC: glb {"magic": "glTF", "gltf_container_version": 2, "bytes": 3620, "nodes": ["TITAN_Wall_4x3p2_Door"], "meshes": 1,
  "primitives": 1, "triangles": 44, "materials": ["M_TITAN_PlasterWarm"],
  "position_min_yup": [-7.14, 0, -0.357], "position_max_yup": [7.14, 11.424, 0.357], "extensionsUsed": [],
  "generator": "Khronos glTF Blender I/O v5.2.39", "file_size_bytes": 3620}
```

**Run 3: success (exit 0).** The UV layer was renamed to `UVMap` (run 2 had the bmesh default name "Float2"), and an exporter-option probe was added:

```
POC: exporter options present {"export_image_add_webp": true, "export_image_add_compressed_images": false,
  "at_collection_center": true, "collection_center_mode": false, "export_pointclouds": false,
  "export_meshopt_compression_enable": true, "export_gn_mesh": true, "export_gpu_instances": true, "export_use_gltfpack": true}
```

Validation and GLB results were identical to run 2.

**Measured result:**

| Metric | Value |
|---|---|
| Triangles | **44** (22 quads; 0 n-gons; 0 non-manifold edges) |
| GLB file | `titan/19_EXPORTS/poc/TITAN_Wall_4x3p2_Door.glb`, **3,620 bytes** |
| Primitives | 1, so 1 MeshPart expected |
| Bounds | 14.28 x 11.424 x 0.714 studs (= 4 x 3.2 x 0.2 m x 3.57) |
| Axis | glTF Y-up confirmed (height on +Y) |
| Extensions | No glTF extensions used |
| Version check | Option names match the 5.2 docs, not the 5.3 "current" docs |

**Not done:** Studio import and comparison against a reference block. See section 21.

---

## 21. Checks that must be run locally in Studio (not possible from this session)

1. Import `TITAN_Wall_4x3p2_Door.glb` (Scale Unit = Studs, Anchored on). Expect 1 Model containing 1 Model and 1 MeshPart, with size `14.28, 11.424, 0.714`. Compare it against a reference `Part` of that size at the same pivot.
2. **Axis test:** repeat with an asymmetric marker (+X notch, +Y "north" arrow) to confirm the 180° yaw from 17.3, and decide between fix (a) and fix (b).
3. Confirm the SurfaceAppearance/colour import from a textured version, a 1024 vs 2048 vs 4096 atlas, and UVs outside 0..1 (tiling).
4. Check whether glTF `extras` survive as Instance Attributes. Unknown; if not, carry the data in a JSON manifest.
5. Draco- and meshopt-compressed GLB: does the importer accept them? Expected no or unknown. Keep both off until tested.
6. Precision test at ±14,280 studs from the origin (walking, camera, physics).
7. Terrain heightmap import at 4096 px, plus seam checks between the 2 x 2 tiles.

---

## Source list

See `02_SOURCE_LIBRARY/sources_blender_assets.csv` (BLD-001 to BLD-065, LIC-001 to LIC-026).
