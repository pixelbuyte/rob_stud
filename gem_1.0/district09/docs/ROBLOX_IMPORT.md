# District 09: Roblox import guide

These exports were not imported into Studio from this session. Your open CROSSWIRE place (`Place1`) was left untouched. Do the import in a **separate, new place**.

## What to import

| File(s) | What it is | Where it goes in Explorer |
|---|---|---|
| `exports/groups/B_*.glb` (12 files) | One merged model per building. Facade, trim, windows, fire escapes, signs and roof clutter are split into one MeshPart per material, plus `<Building>_Collision`. The origin is the footprint centre at sidewalk level. | `Workspace.District09.Buildings` |
| `exports/groups/Street_Ground.glb` | Roads, sidewalks, curbs, alley and parking asphalt, plus markings and decals | `Workspace.District09.Street` |
| `exports/groups/Street_Utilities.glb` | Wooden poles, transformers, street lights and every sagging wire | `Workspace.District09.Street` |
| `exports/groups/Street_Props.glb`, `Vehicles.glb` | Dumpsters, bins, benches, clutter, cars, the burned car | `Workspace.District09.Street` |
| `exports/groups/Apartment_Interior.glb` | The furnished studio behind building A's clear second-floor windows | `Workspace.District09.Interiors` |
| `exports/groups/Background.glb` | Low-detail skyline ring outside the play space (optional) | `Workspace.District09.Backdrop` |
| `exports/kit/<Module>.glb` (90 files) | The reusable kit, one module per file at the origin | `ServerStorage.D09Kit` (one Model per file, named like the file) |
| `exports/roblox/D09Layout.luau` + `tools/roblox/D09Place.server.luau` | Every kit instance's position and rotation, plus a placer script | See "Kit route" below |

**Choose one route for the street dressing:**

* **Merged route (simplest):** import the group GLBs above.
* **Kit route (best for memory):** import the kit once and let `D09Place` clone it. Each module mesh is then uploaded once and reused about 1,950 times.

Buildings always use the merged GLBs, because each building swaps the facade material (brick, stucco and so on) on shared wall modules.

## Steps (Studio, a new Baseplate place)

1. **Scale check first (one file).** File → Import 3D → `exports/kit/Door_Res.glb`.
   * In the importer, keep the file's units at **studs**. The door opening must measure **4 × 7.5 studs**.
   * Drop a default R15 character next to it. A storey (11 studs) should read as about 2 character heights.
   * If anything is 3.28× too big or small, change the importer's unit setting and re-import before going on.
2. **Buildings and street.** File → Import 3D, multi-select the `exports/groups/*.glb` files.
   * Importer settings: Anchored **on**, "Merge meshes" **off** (keep one MeshPart per material), "Import only as model" **on**, "Upload to Roblox" **on** (this creates the mesh and texture assets).
   * Every group was exported in world coordinates around the same origin. If the importer re-centres a model, set its position so `Ground_Base` sits at Y = 0. Buildings are footprint-centred at Y = 0.5; their exact world positions are in `exports/export_report.json` (`origin`, Blender X/Y/Z, so Roblox = `(x, z, -y)`).
3. **Collision.** Run this once in the command bar. The visual MeshParts become non-colliding and the simple `_Collision` hulls become invisible blockers:

   ```lua
   for _, d in workspace.District09:GetDescendants() do
       if d:IsA("MeshPart") then
           local hull = d.Name:match("_Collision$") ~= nil
           d.CanCollide = hull
           d.CanQuery = hull
           d.CanTouch = hull
           d.Transparency = hull and 1 or d.Transparency
           if not hull then d.CollisionFidelity = Enum.CollisionFidelity.Box end
       end
   end
   ```

   Ground, curbs and props have no hull. For those, leave `CanCollide` on with `CollisionFidelity = Box` (props) or `Default` (ground).
4. **Glass and lights.**
   * MeshParts named `*_glass_clear`: Transparency **0.8** (the apartment windows).
   * `*_lamp_warm`, `*_lamp_cool`, `*_window_lit`: Material **Neon**. Optionally add a PointLight (Range 12, warm `#FFC98A`) to the apartment pendants and lamp.
5. **Kit route (optional).**
   * Import every `exports/kit/*.glb` into a Folder `ServerStorage.D09Kit`, keeping each Model's name = file name.
   * Create a ModuleScript `ServerStorage.D09Layout` and paste in `exports/roblox/D09Layout.luau`.
   * Run `tools/roblox/D09Place.server.luau` once. It prints `[D09] placed N kit instances` and warns about any missing module.
6. **Lighting to match the renders.**
   * Lighting.ClockTime ≈ 16.3 (low warm sun from the south-west), Technology = Future.
   * Atmosphere: Density 0.32, Haze 1.6, Color `#C9D2D6`, Decay `#9AA8B0`.
   * ColorCorrection: Saturation −0.1, TintColor `#FFF1E0`.

## How to check it in Play mode

* Spawn on the main street at the intersection (Blender (0, 0) → Roblox (0, 0.5, 0)).
* Walk the north sidewalk past RAMEN-YA, GENERAL STORE and LIQUOR.
* Turn into the alley at X ≈ 66 between buildings F and G, and walk to its end at building H.
* Expected:
  * No falling through the ground.
  * The building hulls block you; poles, benches and dumpsters collide as boxes.
  * Doors are character-sized (4 × 7.5 studs).
  * Fire-escape landings sit at each upper floor line (13.5, 24.5, 35.5, … studs).
  * Through building A's second-floor windows (S and E faces) you can see the furnished apartment.
* Use Device emulator → a mid-range phone and watch the frame rate in the hero alley (the densest spot).

## Budgets and checks already done by the exporter

* Triangle cap per mesh: **20,000** (`TRI_LIMIT` in `scripts/d09_export.py`). Any per-material mesh over it is split into `_c0`, `_c1`, … chunks. `exports/export_report.json` lists every mesh's triangle count, with `over_limit: []`.
* Largest kit module: about 2.4k triangles. Largest building: about 79k triangles, spread over about 30 MeshParts.
* One material per MeshPart, transforms applied, normals recalculated, box-projected UVs at a shared texel density (see `docs/MATERIALS.md`).
* Textures are embedded as JPEG (q85, 1024²). Roblox scales them to its own limits on upload.
