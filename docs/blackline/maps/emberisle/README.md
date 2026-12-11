# Ember Isle (map id `emberisle`)

A volcanic island archipelago for team deathmatch. RED holds the west compound, BLUE the east one. The middle is a
relay island reached by two long bridges. A south island links both sides with short bridges, and road tunnels
run through each side's ridge to the port (RED) and the town (BLUE). The volcano fills the north. It can be
climbed, so its lava hurts: the crater pool kills in under half a second and the two flows burn (about 2 s to
die). The kill feed says "Lava" and nobody scores.

Reference pictures: `ref/island_topdown.png` (layout), `ref/island_perspective.png` (look), `ref/asset_sheet.png`
(the props and buildings sent to Tripo).

## Footprint: 1200 x 800 studs (playable land about 1100 x 700)

* The brief asked for 1000 to 1400 studs. The top-down picture is about 1536 px wide, and at 0.78 studs/px the
  island group comes out at about 1200 x 800.
* Base to base is about 860 studs along the bridge route. Each base is about 450 studs from the relay island.
  That's about 28 s at the default walk speed, the same order as the gem 1.0 maps' longest lanes. A full-width
  map at 1400 would add about 7 s per lane with no new routes, so 1200 was kept.
* The arena sits at **X = +6000** (layout `origin`), so its terrain never overlaps the other arenas at the world
  origin. Terrain can't live inside an arena Model, so it stays in Workspace.Terrain for every map. It is 6000
  studs away and out of sight from the others.

## Layout (layout studs: +X east, +Z south, sea level Y = 0)

| Area | Where | Ground | Notes |
|---|---|---|---|
| RED base | (-430, 190) | 26 | 92 x 48 two-storey compound, spawn yard behind it, roof with helipad |
| BLUE base | (430, 190) | 26 | RED mirrored across x = 0 |
| Relay island | (0, 62) | 20 | Relay station (two floors + roof), sandbag cover |
| West / east bridges | (-262,116) to (-96,72) and mirror | 26 to 20 | 22 wide, 10-stud arch, parapets, barriers |
| South island | (0, 245) | 12 | Flank, short 16-wide bridges to both sides |
| Port + warehouse | (-395, -115) | 6 | RED's flank: warehouse with mezzanine, crane, berth |
| Town + resort | (330, -50), (365, -185) | 12 / 10 | BLUE's flank: four houses, resort (lobby + upper floor + roof terrace) |
| Ridge tunnels | x = +-515, z 112 to -8 | 29 to 16-18 | 20 wide, 16 high, lit |
| North-west tunnel | (-262,-212) to (-150,-280) | 10 to 16 | Under the NW ridge to the industrial yard |
| Volcano | (115, -283), r 205, h 180 | | Raised crater rim, lava pool, two lava flows (WSW and ESE), ash plume, embers, heat haze; lava damages (`LavaDamage`) |

Fairness: the bases, base pads, ridges, bridges and tunnels are mirrored. The reference connects the south island
to BLUE only, so a RED bridge was added. The flanks differ (port and warehouse for RED, town and resort for BLUE)
and their own flank building is a short walk from spawn: 24 s to the warehouse mezzanine for RED, 29 s to the resort for BLUE. The relay roof is 40 s from RED and 39 s from BLUE. These are pathfinding lengths at 16 studs/s; see PLAYTEST.md. The RED tunnel's south mouth is 2 studs higher than BLUE's
(17.9 vs 15.9), traced from the picture.

## Buildings: how they're made

Every building is three layers (the same rules as the Ashwater map):

1. **Gameplay shell:** anchored Studio parts from `tools/emberisle/EmberIsleBuilder.luau`. Walls are 1 stud
   thick, doorways at least 6 x 8 (main doors 10 x 10), windows are open holes. It has floors, solid stairs (a
   visible collidable wedge with step treads), roof slabs, parapets and stairwell rails. This is the only
   collision and raycast geometry, and it is styled (materials, team colours, lamps) so it reads as a finished
   building on its own.
2. **Visual skin:** the Tripo building meshes, fitted in Blender (`tools/blender/build_emberisle_kit.py`,
   `shape_skin`) to the shell spec in `tools/emberisle/shells.json`.
   * Everything inside the shell's volume is deleted, so no visible wall is ever inside a room.
   * Everything more than 4 studs outside the shell is deleted, so nothing you can walk through sticks out far.
   * Each shell opening is cleared through the skin, so a visible doorway is a real doorway.
   * Skins are CanCollide=false and CanQuery=false.
   * What's left is trim: window frames, balconies, awnings, cornices, banners, and the warehouse roof. Why:
     these Tripo facades are stepped. On the bases and the resort most walls sit 5 to 15 studs inside the
     bounding box, so wrapping them round a box shell put visible walls in the middle of rooms. Scaling them to
     fit was tried and was worse (`fit_scale` is off).
3. **Props:** Tripo props cloned from `ServerStorage.EmberIsleKit` and `ServerStorage.SharedKit`. Cover props
   (barriers, sandbags, containers, tanks, trucks) fall back to Studio boxes of the same size when the kit isn't
   imported, so cover exists either way.
   * Decor props (towers, lamps, palms, the crane, the boat, doors, the tunnel portals, the summit pylon and
     the rest) are placed non-solid. Their Tripo meshes stay CanCollide=false and CanQuery=false, because a
     fitted CollisionFidelity came out as a thin slab. Instead, the builder gives each one invisible box
     `Collider` parts from `tools/emberisle/colliders.json` (111 boxes for 18 props, in the kit GLB's own space;
     the templates are that space turned 180 degrees).
   * The boxes are fitted by script, not by hand: `node tools/emberisle/collider_fit.mjs <module> --auto --write`
     voxelises the GLB and grows boxes on it, and `node tools/emberisle/collider_fit.mjs --all` scores every
     prop (at least 95% of the mesh players can touch must be covered, and the tunnel mouth must stay empty).
     - A gap a player doesn't fit through (under 3 wide or 5.5 tall) is filled.
     - A top a player can stand on is set to the highest mesh point under it.
     - Mesh within 0.3 stud of a box counts as covered, so a deck's surface needs no box above it.
     - Boxes marked `"keep": true` are hand-made and stay through a refit.
   * The score has a `stand` column for hovering: the area of box tops a player can stand on, and how much of it
     is more than 0.5 stud above the visible surface (`float`), below it (`sink`) or over nothing (`shelf`).
     `node tools/emberisle/collider_fit.mjs <module> --stand` draws it from above. Two props are walked on, so
     their fits charge for hover (`"stand"` under `auto`):
     - **Patrol boat:** the deck collider is level with the deck. The first fit sat about 1 stud above it, level
       with the rails, over 440 of 638 square studs. The rails and the foredeck fitting are nine hand-made
       boxes; the rail boxes let shots through. What still counts as `float` (102 square studs) is mostly the
       tops of the rail boxes, which are wider than the rails.
     - **Summit pylon:** the sloped deck (7.96 degrees) is fitted from the mesh as 11 tilted boxes that follow
       its outline (`"deck"` in the pylon's entry; `--deckmap` draws the fit). Hover fell from 288 to 30 square
       studs. The pylon has 24 boxes, so its entry raises the 16-box limit.
   * Colliders block players and shots. Boxes marked `see` let shots through: the chain fence, and open frames
     such as the watchtower legs. Tunnel portals only get their rock, so tunnels stay open. Only the cable car
     (out of reach) has none.
   * **Swing bars:** two rusty A-frame gantries cross the cave tunnel exits (`SwingGantryBlast`,
     `SwingGantryMine` under `Volcano.SlopeProps`). The bar is 10 studs up and 14 long. The grab bar is an
     invisible collidable cylinder tagged `SwingBar` inside the visible pipe, which the src swing mechanic
     reads.
   * The summit pylon's own pipe is not a swing bar: it is only about 5 studs above the pylon deck, with the
     A-frame under it.
   * Check them with `node tools/emberisle/playtest_emberisle.mjs --props`, which writes
     `playtest/report_props.json` (25 checks: walk into 17 props, pass through a portal and under both swing
     bars, stand on 5 props).
   * The full playtest's shot check reports 2 `invisibleHits` at the Resort. Both rays stop on the base
     colliders of the two resort palms, which stand in for visible mesh, so they are expected.

Enterable: RED base, BLUE base, relay station, warehouse, resort, four town houses, and the three tunnels. Every
upper floor and roof is reached by a solid stair. There are no ladders: the houses first had roof ladders, and
neither bots nor a real character could get out at the top. House stairs are 6 to 10 wide and land 4.5 studs from
a wall, so the navmesh connects them however a house falls on its 4-stud grid. PLAYTEST.md has the details.

**Sea:** real Terrain water: colour 28,112,138, transparency 0.3, reflectance 0.55, wave size 0.12. A 1000-stud
ocean ring around the grid carries the sea to the hazy horizon. Terrain water settings are global, so they apply
on every map, and no other arena uses Terrain water.

## Rebuild from scratch

Run all of these from the repo root.

```
# 1. Tripo crops (inputs to the jobs in TRIPO_LEDGER.md)
py -3 tools/emberisle_crop_sheet.py --sheet

# 2. Terrain heights + materials (writes tools/emberisle/build/*.json, docs/.../terrain_preview.png)
py -3 tools/emberisle/terrain_gen.py

# 3. Kit: stud-scaled GLBs, skins cut to the shells, .blend, report, previews
"C:/Program Files/Blender Foundation/Blender 5.2/blender.exe" -b --factory-startup --python-exit-code 1 --python tools/blender/build_emberisle_kit.py -- --renders

# 4. Studio (edit mode, place open): terrain, then the arena
node tools/emberisle/write_terrain.mjs
node tools/emberisle/build_emberisle.mjs            # ServerStorage.CrosswireArenas.EmberIsle
node tools/emberisle/build_emberisle.mjs --graybox  # same without the imported kit

# 5. Playtest with bots (plays /cwmap emberisle + /cwsolo, writes playtest/report.json; never saves)
node tools/emberisle/playtest_emberisle.mjs
```

On this 7 GB machine set `OPENBLAS_NUM_THREADS=1` for the Python steps, and run one Blender or Studio job at a
time.

Arena registration: `src/shared/Config.luau` `Config.Arenas.Rotation` has `"EmberIsle"`, and `Config.Vote.Pool`
and `Config.Maps.EmberIsle` put it in the map vote. In a Studio playtest use `/cwmap emberisle`.

## Volcano

The terrain (`terrain_gen.py` step 5) makes the cone, a raised rim, a flat crater floor 32 studs below the rim,
the two lava channels (notched through the rim, carved 1.8 studs into the slope) and the material gradient:
Basalt at the top, then Rock, then bare Ground, blending into the green lower slopes. `layout.json`
`volcano.flows` sets each flow's direction, wiggle, width and length; the builder's `flowPath()` mirrors
`flow_path()` in the generator. The builder adds the Neon pool and flow strips (no collision, no query), two
PointLights, four ParticleEmitters on one attachment (ash plume, lit underside, embers, heat haze; about 15
particles a second in all) and the `LavaDamage` script (`tools/emberisle/LavaDamage.server.luau`). To redo only
the volcano after a change:

```
py -3 tools/emberisle/terrain_gen.py
node tools/emberisle/write_terrain.mjs --area -100,-400,300,-100
node tools/emberisle/build_emberisle.mjs
```

The last step is a full rebuild because those terrain chunks also hold HouseC's levelled ground.
`--only volcano` rebuilds just the dressing when the terrain did not change.

### Inside the volcano (owner request, 2026-12-09)

`buildVolcanoInterior()` in the builder carves a cave into the cone and fits it out with Studio parts. Cave-local
coordinates are u = x - 115, w = z + 283, in layout studs.

- **Cave:** an ellipse 144 x 104 studs, vaulted (full width up to about half its height, then narrowing). The
  crown is at Y 72 in the middle and drops to Y 60 at the ends. There are 40+ studs of rock above it everywhere,
  and 37 under the crater floor.
- **L1 (Y 12):**
  - Two rock floors either side of an 18-stud lava chasm. The chasm's lava has LavaDps 250, the same as the pool.
  - A plank bridge with rope rails crosses the chasm.
  - Two basalt pillars on the bridge line block the long view down the cave.
  - Crates and ore carts for cover.
  - Both entrance tunnels arrive here.
- **L2 (Y 30):** grated decks at each end, and two catwalks along the long sides over the chasm.
  - The west deck has the control room: doors east and north, windows over the chasm, consoles.
  - The east deck has crates.
- **L3 (Y 48):** the turbine hall, a deck in the middle of the dome with three turbines and pipes up into the rock.
- **Stairs:** one L1->L2 and one L2->L3 flight on each side, the same on both sides (each half turned 180°
  about the centre). Each catwalk ends at the foot of an L2->L3 flight.
- **Lift:** a caged lift on the south (town) side runs L1 -> L2 -> L3 -> the summit station at Y 122 and back.
  - It waits 4 s at each stop.
  - The car is unanchored and slides on a servo PrismaticConstraint, driven by `VolcanoLift`
    (`tools/emberisle/VolcanoLift.server.luau`).
  - Bots don't use it; the stairs are their route.
- **Entrances** (`layout.json` `volcano.cave_tunnels`):
  - The timbered mine tunnel runs from the west end toward the north road.
  - The concrete blast-door tunnel runs from the east end toward the resort.
  - Each tunnel keeps its roof while there are 3+ studs of rock over it. From there to where the slope meets the
    floor it is an open cutting, and the portal stands at the cutting face.
  - Their ground heights come from the heightmap (`derived.json` `cave_tunnels`), so a rebuild over terrain
    that has already been carved lays the same tunnel.
- **Lava:** everything that burns has a LavaDps attribute under `EmberIsle.Volcano`, so the one `LavaDamage`
  script covers the crater, the flows and the chasm.

Bot checks: `node tools/emberisle/playtest_emberisle.mjs --interior` runs the cave's paths and walks. It writes
`playtest/report_interior.json`.

## Importing the kit into Studio

Done on 2026-12-09 through Open Cloud: 44 modules (33 Ember Isle, 11 shared), asset ids in
`tools/emberisle/kit_assets.json`. To redo it or add modules:

1. Approve `rob_studssets` in Studio under Assistant Settings > MCP Permissions > Open Cloud upload directories.
2. Run `node tools/emberisle/upload_kit.mjs` (add `--only a,b` for some modules). It uploads every GLB not yet in
   `kit_assets.json` as a Model asset and records the id. Our Blender exports have no meshopt or quantization, so they
   load as they are. Raw Tripo GLBs would need decompressing first.
3. Insert each id with `InsertService:LoadAsset` and put its inner Model, renamed to the module, in
   `ServerStorage.EmberIsleKit` or `ServerStorage.SharedKit`. `jersey_barrier` must measure 9 x 4.6 x 2.5.
4. Run `node tools/emberisle/build_emberisle.mjs --normalize EmberIsleKit --no-turn`, then the same for `SharedKit`.
   Open Cloud uploads already face -Z. Only the GUI importer (File > Import 3D, GemMap preset) turns modules
   180 degrees; after a GUI import, leave out `--no-turn`.
5. Rebuild the arena with `node tools/emberisle/build_emberisle.mjs`.

## Files

| Path | What |
|---|---|
| `tools/emberisle_crop_sheet.py` | Cuts the 24 tiles out of the asset sheet for Tripo |
| `tools/emberisle/layout.json` | Pads, roads, bridges, tunnels, volcano (shared by terrain and builder) |
| `tools/emberisle/terrain_gen.py`, `write_terrain.mjs` | Terrain heightmap and the Studio writer |
| `tools/emberisle/shells.json` | Building shells and openings (shared by Blender and the builder) |
| `tools/emberisle/EmberIsleBuilder.luau`, `build_emberisle.mjs` | The Studio arena builder and its runner |
| `tools/emberisle/LavaDamage.server.luau` | Lava damage script the builder puts in `EmberIsle.Volcano` |
| `tools/emberisle/VolcanoLift.server.luau` | Lift script the builder puts in `EmberIsle.Volcano.Interior.LiftShaft` |
| `tools/emberisle/playtest_emberisle.mjs` | Bot playtest: invisible walls, shot blocking, routes, stair walks, bots |
| `docs/blackline/maps/emberisle/PLAYTEST.md`, `playtest/` | Playtest notes, report.json, screenshots |
| `tools/blender/build_emberisle_kit.py` | Blender kit build |
| `assets/blender/emberisle_kit.blend` | Editable kit (textures packed) |
| `assets/kit/emberisle/*.glb`, `assets/kit/shared/*.glb` | Modules (1 unit = 1 stud, Z up, origin bottom centre, front -Y) |
| `assets/kit/emberisle/kit_report.json` | Sizes, triangles, materials per module |
| `assets/kit/*/tripo_raw/*.glb` | Raw Tripo downloads |
| `docs/blackline/maps/emberisle/TRIPO_LEDGER.md` | Every Tripo job, key, task and model id, credits |

## Asset sources and licences

* Tripo meshes (18 jobs, see the ledger): generated on the owner's Tripo Studio account from crops of
  `ref/asset_sheet.png`, which the owner supplied. Output belongs to the account owner under Tripo's terms.
* BLUE base skin, bridge span, bridge pier, planter, hydrant, traffic cone, road barrier, lava strip: made in
  Blender by `build_emberisle_kit.py` (the BLUE skin is the RED Tripo skin mirrored and recoloured).
* Terrain, shells, bridges, tunnels, lighting: Studio parts and Terrain built by the scripts above.
* No third-party store assets.
