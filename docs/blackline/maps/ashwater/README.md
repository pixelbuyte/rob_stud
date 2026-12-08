# Ashwater Caldera (`ashwater`)

A wide coastal TDM map for BLACKLINE: a shipyard, an island relay bunker reached by causeways, a resort on a
terrace, a fishery market and a cliff road with tunnels, inside a volcanic caldera. Arena id `ashwater`, model
`ServerStorage.CrosswireArenas.Ashwater` (DisplayName "ASHWATER CALDERA", Mode `TDM`).

Reference images: `ref/` (layout plan, user reference, coast sheet, shipyard cutaway).

## Layout and size

| Zone | Where (X, Z studs) | Ground Y | What's there |
|---|---|---|---|
| SHIPYARD | x -440..-160, z -170..56 | 6 | Enterable shed (64 x 88, dry dock, mezzanine, office, roof hatch), containers, slipways |
| RELAY ISLAND | x -56..56, z -48..48 | 6 | Enterable bunker (48 x 32, hall + 4 rooms, roof with relay tower), tetrapods |
| BLUE PIER (Teal spawn) | spawn building at (-180, 132), pier deck x -190..-120, z 150..206 | 6 | Spawn building, 6 SpawnLocations |
| RED PIER (Amber spawn) | point reflection of blue: (180, -132), deck x 120..190, z -206..-150 | 6 | Same |
| RESORT | x 244..440, z -150..190 | 14 (terrace) | Enterable 2-floor hotel (48 x 96, lobby, gallery, 3 rooms, roof terrace), boardwalk, boathouse |
| FISHERY | x 40..300, z 160..262 | 6 | Two enterable warehouses (one with roof access), stall square |
| NORTH ROAD | x -440..440, z -262..-206 | 30 (shelf) | Cliff road with two tunnels (x -120 and 150), ramps down at both ends |

Coordinates are layout studs, +Z is south, centred on the relay island. **The built arena is offset by
(-6000, 0, 0)**: world X = layout X - 6000, so the relay island is at world (-6000, 6, 0) and the bay spans world
X -6470..-5530. That keeps Ashwater and its Terrain water clear of the arenas at the world origin (Floodline,
the gem 1.0 maps, and stray Workspace models) and of EmberIsle at +6000. All route lengths in `PLAYTEST.md`
are distances, so the offset doesn't change them.

**Size: about 960 x 600 overall, about 880 x 520 playable** (cliff ring at x +-440..480, z +-300). The layout
plan's scale implies up to about 1500 x 850. I picked the smaller size because:

* BLACKLINE TDM is 8 players. At 16 studs/s walking and 21 sprinting, spawn to island is about 270 studs, about
  13 s sprinting, and spawn to spawn about 20 s sprinting. Any wider and players spend most of the match running.
* At this size all five zones from the plan still fit, with real flank routes: the North Road shelf and
  tunnels, the Shipyard and Resort sides, and the Fishery's south loop.
* It keeps the shell at about 1,100 parts, which matters on phones.

## Water, materials and lighting

* **Water is Roblox Terrain**, not a part. `Builder.water()` writes Terrain over the bay at the offset:
  * a sand floor at Y -20..-16 (`FLOOR` = -16);
  * water from Y -16 to the surface at Y 0.

  It's written in 64-stud tiles, and the region is cleared first, so re-running is safe. `build()` calls it
  unless `--no-water` is given.
* **Why the water is 16 deep with a Terrain floor.** Both are needed for the water to show:
  * Studio doesn't render Terrain water over a big part floor. With the old sand parts under it, the voxels
    read as Water but the bay just showed the floor.
  * Shallow water looks nearly clear, because Roblox tints water by depth.

  Quay walls, islets, causeway piers, piles and cliffs all go down to `FLOOR`. `Bounds` keeps one
  invisible marker part 64 studs below the floor, only so PropSystem can read the map's X/Z extent.
* The Terrain water is permanent in the place. It isn't per-arena: because Ashwater has its own slot at
  X -6000, the water never shows on another map, and ArenaSystem needs no unload hook. Remove it with
  `--clear-water`.
* Players crossing the bay now swim instead of wading. The slipways still come up out of the water to the quays.
* **Water look.** These are the global `workspace.Terrain` properties:

  | Property | Value |
  |---|---|
  | WaterColor | (28, 112, 138) |
  | WaterTransparency | 0.3 |
  | WaterReflectance | 0.55 |
  | WaterWaveSize | 0.12 |
  | WaterWaveSpeed | 8 |

  They're identical to `tools/emberisle/write_terrain.mjs` (EmberIsle is the only other arena with
  Terrain water), so whichever map is written last leaves the place looking the same.
* **Materials.**
  * Quays are cobblestone walls with a paved 0.4-stud top cap.
  * The headlands are rock with grass tops.
  * The North Road shelf and the shipyard spit have scrub ground tops.
  * The resort terrace has a sandstone seawall and a limestone tile top.
  * Most styles carry a small, seeded per-part brightness and warmth jitter, so long quay walls, cliffs,
    cladding and paving read as weathered patches instead of one flat tone.
* **Lighting.** `ArenaLighting` sets a late-afternoon sun (ClockTime 17.3) and a light Atmosphere (Density 0.3,
  Offset 0.3, Haze 1.8). The Offset lifts the haze band off the horizon, so the cliff ring and the volcano
  fade into the sky instead of ending at a hard edge.

## Deviations from the plan

* **SW causeway added.** The plan shows causeways west, north-east and south. With red spawn the point reflection
  of blue, only red had a direct diagonal to the island. The SW causeway is the reflection of the NE one, so both
  teams reach the island in the same time.
* **Red pier is the point reflection of blue** through the island centre, rather than the plan's exact NE
  position, for spawn balance.
* **Graybox cover until the shared props land.** Containers, barriers and crates are Studio parts. When
  `emberisle-map` publishes the shared props (`assets/kit/shared/`), they replace these at the same footprints.

## Building method (enterable buildings)

Each building has three layers:

1. **Gameplay shell.** Anchored Studio parts are the only collision and raycast geometry: walls 1 stud
   thick on 8-stud panels and 12-stud storeys, doorways 6 x 8, windows 4 x 3 from 4 studs up, floors, stairs
   (WedgeParts, 12 rise over 16 run), mezzanines, rails, ladders (TrussParts) and roof hatches (4 x 4 openings).
2. **Visual skin.** Blender modules (`assets/kit/ashwater/AW_*.glb`) are placed over the shell with
   `CanCollide=false` and `CanQuery=false`. A shell panel turns transparent only where a module covers it
   exactly. Anything else stays visible, so the map is fully playable as a graybox and has no invisible walls.
3. **Props.** Ten low-poly Tripo models (`assets/kit/ashwater/props/`), solid where they are cover.

No building is a single Tripo mesh.

## Files

| Path | What |
|---|---|
| `tools/blender/build_ashwater_kit.py` | Repeatable kit generator: 23 modules plus checks (bounds, clear openings, hatch). Reuses `build_station_kit.py`'s ModuleKit |
| `assets/blender/ashwater_kit.blend` | Editable kit |
| `assets/kit/ashwater/AW_*.glb`, `AW_Kit_All.glb`, `kit_manifest.json` | One GLB per module, plus all modules in one file for a single Studio import |
| `tools/blender/process_ashwater_props.py` | Normalises the raw Tripo GLBs: scale to stud size, bottom-centre origin, decimate, 1K textures |
| `assets/blender/ashwater_props.blend` | Editable props |
| `assets/kit/ashwater/props/*.glb`, `AW_Props_All.glb`, `props_manifest.json` | Studio-ready props |
| `assets/kit/ashwater/tripo_raw/*.glb` | Raw Tripo downloads (sources) |
| `tools/studio/ashwater/AshwaterBuilder.luau` | Builds the arena model (terrain blocks, buildings, causeways, spawns, lighting) |
| `tools/studio/build-ashwater.mjs` | Runs the builder in the open Studio through the Studio MCP server |
| `TRIPO_LEDGER.md` | Tripo jobs, idempotency keys, task and model ids, credits |
| `PLAYTEST.md` | Studio test results |

Contract: 1 Blender unit = 1 stud, Z up, origin bottom-centre, front toward -Y. The Roblox importer lands Blender
(x, y, z) at Roblox (-x, z, y), so a module's front faces the model's LookVector (-Z). The builder places
skins with `CFrame.lookAt(base, base + outwardNormal)`.

## Run

```powershell
# 1. Kit and props (Blender 5.2, headless; Workbench preview is optional)
& "C:\Program Files\Blender Foundation\Blender 5.2\blender.exe" --background --python-exit-code 1 --python tools/blender/build_ashwater_kit.py -- --preview
& "C:\Program Files\Blender Foundation\Blender 5.2\blender.exe" --background --python-exit-code 1 --python tools/blender/process_ashwater_props.py

# 2. Sync scripts (Config.Arenas.Rotation includes "Ashwater") and build the arena in the open place
node tools/studio/sync.mjs
node tools/studio/build-ashwater.mjs            # uses ServerStorage.AshwaterKit / AshwaterProps when present
node tools/studio/build-ashwater.mjs --graybox  # shell only
node tools/studio/build-ashwater.mjs --water    # only (re)write the bay's Terrain water
```

Save the place in Studio afterwards (Ctrl+S). Don't publish.

## Import the kit and props into Studio

The builder works without them (graybox). To skin the map:

1. File > Import 3D, **GemMap** preset (Anchored, Insert Using Scene Position, Stud units, Merge Meshes off).
   Import `assets/kit/ashwater/AW_Kit_All.glb` and `assets/kit/ashwater/props/AW_Props_All.glb`. That's two files,
   well under the 24-file stall.
2. Check scale against a reference block: `AW_WallCorr_*` must measure 8 x 12 x 1 studs, with the opening of
   `AW_WallCorrDoor` 6 x 8 at the bottom centre.
3. `node tools/studio/build-ashwater.mjs --templates` splits the two imported models into
   `ServerStorage.AshwaterKit.<Module>` and `ServerStorage.AshwaterProps.<prop>`.
   * Kit objects are named `<Module>_<Role>`, so they are grouped by module.
   * All kit objects share the scene origin, which the script finds from `AW_Column`, a symmetric 1 x 12 x 1
     module. That origin is every module's bottom-centre pivot.
   * Each prop's bounding-box bottom centre is its origin.
   * The script prints each template's size, so you can check them against `kit_manifest.json` and
     `props_manifest.json`.
4. Rebuild: `node tools/studio/build-ashwater.mjs`. The summary line counts skins and props and lists any
   missing templates.

## Mobile budget

| Item | Count |
|---|---|
| Shell parts (graybox) | 1,105 |
| PointLights (ceiling lamps, no shadows) | 54 |
| Kit, one of each module | 5,264 tris |
| Props, one of each | 23,911 tris |
| Props as placed (36 instances) | about 65,400 tris |
| Prop textures | 1024 px JPEG, one per prop |

The skinned total (kit instances) goes in `PLAYTEST.md` after the import.

## Assets and licences

| Asset | Source | Licence |
|---|---|---|
| Kit modules (AW_*) | Generated by `tools/blender/build_ashwater_kit.py` (this repo) | Project-owned |
| 10 props (aw_*) | Tripo Studio text-to-model (Smart Mesh P1, 2K texture) on the owner's account. See `TRIPO_LEDGER.md` | Owned by the account holder under Tripo's terms for paid-plan generations |
| Shared props (containers, crane, barriers...) | `emberisle-map`, `assets/kit/shared/` | See that folder |
| Studio materials | Roblox built-in | Roblox |
