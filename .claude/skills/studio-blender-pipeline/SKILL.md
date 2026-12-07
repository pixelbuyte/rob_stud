---
name: studio-blender-pipeline
description: Use when a Roblox game in this repo might need a custom mesh made in Blender (Blender MCP or Blender's Python API, local sessions only) - decides mesh vs parts, sets triangle, texture, scale, pivot and collision rules, and covers export, cleanup, owner-approved upload and provenance.
---

# Blender mesh pipeline (optional, local only)

Parts from the map data module are the default for every game. A mesh is an exception that needs
a reason, the owner's approval and a provenance record.

## Where this can run

- **Local session** on the owner's machine, with Blender installed (and the Blender MCP if used):
  can run bpy scripts and export files. Studio import and upload still happen in the owner's Studio.
- **Cloud session**: cannot run Blender, the Blender MCP or Studio, and cannot upload assets. It
  can write the bpy script, the budget check and the provenance rows for the owner to run.
- Never say a mesh was exported, imported or uploaded unless the owner confirmed it.
- The full cloud/local split and the tool licences are in `docs/TOOLING.md`.

## Ask first (CLAUDE.md rules 5 and 6)

1. The active game's `GAME.md` must allow custom assets. TIDELIFT Milestone 1 allows no asset IDs
   except built-in `rbxasset://sounds/...`: no meshes until GAME.md says otherwise.
2. Uploading uses the owner's Roblox account (Studio 3D Importer or Asset Manager). Open Cloud
   upload needs an API key: that is a credential, so ask, and never put keys in chat or the repo.
3. Installing glTF Transform or gltfpack is adding a dependency, even as a local tool.
4. Only original work or assets with a licence you can cite. No free models with unreviewed scripts.

## Mesh or parts

| Use parts (default) | Use a mesh |
|---|---|
| Floors, ramps, rails, pads, all gameplay collision | A hero silhouette parts cannot make (crane cab, ferry bow, curved pod shell) |
| Graybox and every milestone before visual polish | One detailed prop repeated many times |
| Anything the data module must rebuild exactly | It replaces 30+ parts or a union with the same look |
| Shapes under ~20 parts | Organic shapes the art direction asks for (rocks, rope coils) |

Gameplay collision stays as plain parts from the data module even when a mesh is the visual.

## Budgets (starting values, ours; phone first)

| Asset role | Triangles | Texture |
|---|---|---|
| Small prop, many copies (bollard, crate) | <= 300 | None (Theme colour) or 256 px |
| Medium prop (console, rail stand) | <= 1,500 | 512 px |
| Hero landmark (crane cab, ferry hull) | <= 6,000, split into pieces | 1024 px, shared atlas |

- Roblox caps triangles per mesh (20,000 at the time of writing) and downscales uploaded images
  above 1024 × 1024. Check the Creator Docs before relying on either.
- Measure the whole view with render stats on the owner's phone-emulator view; set a scene cap
  after the first real-phone test.

## Scale, pivot and orientation

- 1 stud ≈ 0.28 m. Model with 1 Blender unit = 1 stud; Unit Scale 0.28 shows metres in the UI
  while the geometry stays in studs. Keep a 5-unit-tall box in the file as the R15 reference.
- Calibrate once per machine: export a 1 × 1 × 1 cube with the exact settings below, import it,
  and confirm Size reads 1, 1, 1. If not, change the importer's unit setting (check the Creator
  Docs for current options), not the model. Write the working settings in the game's docs.
- Roblox is Y-up with the front at -Z; Blender is Z-up with the front at -Y. Export with
  forward -Z, up Y. Apply rotation and scale before export.
- Origin at bottom centre for anything that stands on a floor (TIDELIFT pivots: bottom centre).
  After import, check the MeshPart's pivot and set PivotOffset if it was centred.

## Collision and LOD

| `CollisionFidelity` | Use for |
|---|---|
| Box | Decoration (or `CanCollide` false) |
| Hull | Convex things players bump into |
| Default | Concave shapes, only when a separate collision part is harder |
| PreciseConvexDecomposition | Only when Default visibly fails; the most expensive |

`RenderFidelity`: Automatic (distance-based LOD, the normal choice), Performance (distant set
dressing), Precise (hero pieces near the camera only). Roblox generates the LODs. Set both in
Studio at import; check the Creator Docs on whether scripts can change them.

## Textures and PBR

- Untextured MeshParts take `Color` from Theme in the builder, like parts. Texture only when the
  look needs it and the owner approved the upload.
- `SurfaceAppearance`: ColorMap, NormalMap, RoughnessMap, MetalnessMap. Matte look: high
  roughness, metalness only on bare metal. Bake no lighting or gradients into ColorMap.
- A running script cannot set `MeshPart.MeshId` (and likely not SurfaceAppearance maps; check the
  Creator Docs). In a Rojo game, propose a GAME.md decision first: keep the configured MeshPart
  as an `.rbxm` file in source, or use `AssetService:CreateMeshPartAsync`.

## Export and clean up

Export FBX (keeps hierarchy and pivots) or OBJ (one static mesh). Then, if the owner approved the
tools, inspect and clean a glTF copy before re-exporting:

```sh
gltf-transform inspect model.glb                                   # triangles, textures
gltf-transform weld model.glb welded.glb
gltf-transform simplify welded.glb lean.glb --ratio 0.5 --error 0.001
gltf-transform resize lean.glb small.glb --width 1024 --height 1024
gltfpack -i model.glb -o lean.glb -si 0.5                          # meshoptimizer alternative
```

```python
# RUN LOCALLY in Blender (Scripting tab or the Blender MCP). Cloud sessions cannot run this.
import os, bpy
TRI_BUDGET = 1500                               # from the budget table for this asset's role
scene = bpy.context.scene
scene.unit_settings.system = "METRIC"
scene.unit_settings.scale_length = 0.28         # 1 Blender unit = 1 stud, displayed as 0.28 m
obj = bpy.context.active_object
bpy.ops.object.mode_set(mode="OBJECT")
obj.select_set(True)
bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
evaluated = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
tris = sum(len(p.vertices) - 2 for p in evaluated.to_mesh().polygons)
evaluated.to_mesh_clear()
print(obj.name, tris, "triangles", [round(d, 2) for d in obj.dimensions], "studs")
assert tris <= TRI_BUDGET, "over budget: simplify before export"
out_dir = bpy.path.abspath("//export")          # save the .blend first
os.makedirs(out_dir, exist_ok=True)
bpy.ops.export_scene.fbx(filepath=os.path.join(out_dir, obj.name + ".fbx"), use_selection=True,
    object_types={"MESH"}, apply_unit_scale=True, axis_forward="-Z", axis_up="Y",
    use_mesh_modifiers=True, add_leaf_bones=False, bake_anim=False)
```

## Record it (rule 6)

Add one row per asset to the game's asset log (e.g. `games/<name>/docs/assets.md`, created with the
first approved asset):

| Asset | Source file | Asset ID | Author | Licence / origin | Tris | Textures | Uploaded by | Date | Approved |
|---|---|---|---|---|---|---|---|---|---|

Report with the done report from `CLAUDE.md`. "Still needs Studio / device" lists import,
calibration, upload and the visual check (`studio-visual-review`) for the owner.
