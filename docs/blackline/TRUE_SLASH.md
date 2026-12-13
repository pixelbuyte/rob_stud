# True Slash: real cuts at any angle, terrain cuts, the volcano, and the swing

Creator mode's Building Slash (key K, the `Slash` action) and the Severance Field domain cut map geometry. The B-01
prototype used 24 wall panels that were split ahead of time. This upgrade cuts the real parts, at any angle, as many
times as the caps allow. The same blade carves terrain past the buildings and wakes the Ember Isle volcano.

It extends the existing system. There is no second cut system: `BuildingCut` is still the one handler for Slash,
Restore and the BuildingSlash toggle, and `Domain` still calls `BuildingCut.cutInSphere`.

| Piece | File | Runs on |
|---|---|---|
| Pure convex slicer (any plane, volumes, touching test, blade basis) | `src/shared/Util/ConvexSlice.luau` | both (pure) |
| Pure terrain cut planner (kerf, flood fill, rock chunks) | `src/shared/Util/TerrainSlice.luau` | both (pure) |
| Pure lava-bomb ballistics (seeded, the same arcs on every machine) | `src/shared/Util/LavaBallistics.luau` | both (pure) |
| Building cuts, support, restore | `src/server/Creator/BuildingCut.luau` | server |
| Terrain carving and rock chunks | `src/server/Creator/TerrainCut.luau` | server |
| Eruption, bombs, pools, lava streams | `src/server/Creator/Volcano.luau` | server |
| Aim preview, swing, blade-angle selector | `src/client/Controllers/CreatorController.luau` | client |
| Cut faces, cracks, sparks, dust, terrain gash, eruption, hit-stop | `src/client/Controllers/CreatorFx.luau` | client |
| Swing clip player (`playClip`, `clipImpact`) | `src/client/Controllers/PowerAnimPlayer.luau` | client |
| Swing clip data | `src/shared/Weapons/AnimData/creator_slash.luau` (generated) | both |
| Tuning | `src/shared/CreatorConfig.luau` (`Slash`, `Cut`, `Cut.Csg`, `TerrainCut`, `Volcano`) | both |
| Tests | `tools/blackline/slash-smoke.luau` (Lune) | laptop |

## 1. How a cut is made: one method per part type

| Part | Cut angle | Method | Why |
|---|---|---|---|
| Block `Part` | within `Cut.SnapDegrees` (4°) of one of its own axes | **PlaneSplit**: two new Block Parts, exact, synchronous | Cheapest and exact. Most building walls are axis-aligned, so level and vertical cuts on them stay on this path. |
| Block `Part` | any other angle | **GeometryService**: `IntersectAsync` (the +normal side) and `SubtractAsync` (the other side) against a half-space cube | Gives a real slanted face. Falls back to PlaneSplit if CSG fails or is turned off. |
| `WedgePart`, `CornerWedgePart`, cylinders, balls, `MeshPart`, `UnionOperation`, `IntersectOperation`, earlier CSG pieces | any | **GeometryService**, the same way | The engine has the true shape; Luau only has the bounding box. |
| Terrain | any | **ReadVoxels / WriteVoxels** with the TerrainSlice plan | See section 3. |

EditableMesh triangle slicing (the three-pinata approach) was considered and not used. It needs the mesh's
triangles, its memory budget is tight on phones, and an EditableMesh cannot be collidable without
`CreateMeshPartAsync` per piece. GeometryService already returns collidable PartOperations with the true face, and
it runs off the main thread.

**The half-space blade.** `ConvexSlice.halfSpace(centre, radius, point, normal)` returns the CFrame and size of a
cube whose bottom face lies on the cut plane and covers the whole part. `IntersectAsync(part, {blade})` keeps
what is above the plane and `SubtractAsync(part, {blade})` keeps what is below. Each result keeps the part's
colour, material, attributes and Textures, plus `CreatorCutGeneration`.

**Judged before any engine call.** `ConvexSlice.split` clips the exact convex shape (Block Parts, and every
piece cut from a Block Part, keep their exact shape server-side) or the bounding box (meshes and unions). A plane
that misses is refused. So is a piece thinner than `Cut.MinPieceThickness` (0.4) or smaller than
`Cut.MinPieceVolume` (0.5 cubic studs). No slivers, and no wasted CSG calls.

**The CSG queue.** Jobs queue up to `Cut.Csg.MaxQueue` (12) and run `Cut.Csg.MaxConcurrent` (2) at a time. A
world reset bumps a counter, so a job that finishes after a reset is thrown away and never re-adds a piece. Parts
over `Cut.Csg.MaxMeshAxis` (200), over `MaxMeshVolume` (400 000), or unions over `MaxTriangles` (20 000) are never
CSG-cut (phones).

## 2. Buildings: first, second and third cuts; falling; support

- **The blade.** The cut plane contains the look direction. Its roll, the optional third `Slash` argument in
  radians, turns it around the look direction. The angles are `Slash.Angles`: 0 is a LEVEL sweep, π/4 and 3π/4
  are the two DIAGONALs (a roll plus π cuts the same plane), and π/2 is a VERTICAL chop. Key I cycles them. The server clamps the roll to ±π and treats
  a missing or invalid one as 0, so old clients still work. The lane is `Slash.WidthStuds` (5) wide and
  `Slash.RangeStuds` (80) long. It cuts at most `Slash.MaxCuts` (3) parts per swing and stops at the first piece of
  structure that cannot be cut.
- **Repeated cuts.** A standing piece stays cuttable until generation `Cut.MaxGenerations` (4). The first cut
  makes generation-1 pieces; cutting one of those again makes generation 2, and so on. Falling pieces are never
  cut again.
- **What falls.**
  - A plane within `Cut.StandingCutDegrees` (12°) of vertical drops nothing by itself. The support check decides.
  - Any other plane unanchors the piece above it.
  - When the plane is tilted more than `Cut.SlideTiltDegrees` (10°) from level, the falling piece also gets
    `Cut.SlideImpulse` down the slope. A diagonal cut slides the top off; a level cut drops it straight down.
- **Support.**
  - A bounded search (`Cut.SupportSearchParts` × 3 queries) walks anchored cuttable parts and standing pieces
    that really touch. Exact shapes use `ConvexSlice.touching`; meshes use bounding boxes.
  - A set is held up when it reaches map structure that cannot be cut, Terrain, a part resting on the arena
    floor, or the search cap.
  - A set with no support falls as one.
- **Building skins.** A building's non-collidable visual shell (its MeshParts) fades out when its walls are first
  cut (`Cut.HideSkinsOnCut`), so the cut parts show through. Restore brings it back.
- **Restore.** Every original is cloned into `ServerStorage.CreatorCutSnapshots` before it changes. `restoreAll()`
  runs on the Restore action and on every `MatchSystem.WorldReset`. It:
  - clears the CSG queue;
  - puts the clones back in reverse order, moving any character that would be trapped;
  - shows the skins again;
  - undoes terrain cuts and ends any eruption.

  On Public servers the Restore action goes through `tryRestore`: while a human who is not in creator mode stands
  inside a cut part's original box, or where restored terrain would refill solid rock (`TerrainCut.wouldTrap`),
  nothing changes. It retries every 2 s, 15 times, and the next world reset restores anyway.

## 3. Mountains and terrain

`TerrainCut.slash` runs after the building lane, from the first Terrain hit along the aim. It reaches up to
`TerrainCut.ReachStuds` (220).

1. **Read.** Read a voxel box around the blade sheet: `HalfWidthStuds` (40) either side of the aim and `LiftStuds`
   (90) above it. If the box is over `MaxRegionVoxels` (160 000), shrink it along the aim until it fits.
2. **Plan.** `TerrainSlice.plan` does the following:
   - removes a slot `KerfStuds` (4) wide along the plane;
   - flood-fills solid voxels from the faces of the box. Whatever the fill does not reach has been cut free: a
     peak sliced off;
   - turns a detached piece of up to `MaxDetachVoxels` (6000) into at most `MaxChunks` (18) rock chunks. The chunk
     cell grows until the chunks fit. A bigger piece is only gashed.
3. **Write.** Voxels inside `EnvProtected` boxes are skipped. A sparse snapshot (cell, material, occupancy) is
   kept, then `WriteVoxels` writes the cut.
4. **Rocks.** The chunks become unanchored "CreatorRock" Parts in the voxel's own colour
   (`Terrain:GetMaterialColor`). They slide down the slope, at most `MaxRocks` (60) at a time, and each lasts
   `RockLifetimeSeconds` (30).
5. **Restore.** Snapshots are written back newest first, and any character inside restored rock is moved out. At
   most `MaxSnapshots` (40) cuts are remembered; further terrain cuts are refused until a reset. On Public servers
   the Restore action waits instead while that would move a human (section 2, Restore).
6. **Rate limit.** At most `MaxCutsPerMinute` (12) terrain cuts.

## 4. The volcano (Ember Isle)

- **Trigger.** A slash wakes the volcano when either:
  - its terrain hit lands on the upper cone: within `ConeRadiusStuds` (210) of the crater and no more than
    `ConeDepthStuds` (140) below the lava pool; or
  - its lane passes the vent itself.

  The volcano is the arena's `Volcano` folder from `EmberIsleBuilder`; the vent is the `Vent` attachment on
  `LavaPool`.
- **Eruption.** It runs for `DurationSeconds` (14), with a cooldown of `CooldownSeconds` (30) after it ends. It
  includes:
  - a lava fountain, ash plume, ember sparks, a glow light and a neon column at the vent;
  - ground shake within `ShakeRadius` (600), stronger nearer, plus camera shake. On Public servers only the
    slasher and their teammates feel it.
- **Bombs.**
  - Every `WaveSeconds` (1.1) the server sends one `LavaBombs` event: a seed, a count, the vent, a bias toward
    the slasher, and the flight times.
  - Clients rebuild the same arcs from the seed (`LavaBallistics`, a Park–Miller generator), so no positions are
    sent.
  - The server marches each arc with raycasts to find the landing. Each landing does `SplashDamage` (45) within
    `SplashRadius` (9) and leaves a lava pool (`PoolDps` 30, `PoolSeconds` 8, at most `MaxPools` 16).
  - Gravity is a stylised 110, so the arcs read and can be dodged.
  - At most `MaxBombs` (70) per eruption.
- **Lava streams.** `FlowCount` (3) streams run down the cone from the crater lip, growing at `FlowSpeed` (18
  studs/s) up to `FlowLengthStuds` (150). They hurt `FlowDps` (40) and cool to Basalt 4 s after the eruption.
- **Damage.** All damage goes through `ctx.damage` with source `creator_volcano`, checked by `canAffect`. On
  Public servers that only ever reaches bots and dummies, never a human (`canAffect`, and the Targeting rule P).
- **Ownership and reset.** The server owns all of it. `reset()` (from `restoreAll`) stops it and clears every
  pool, stream and bomb.
- **Art rule.** Stylized glowing lava and energy only. No realistic explosives.

## 5. The client: aim, swing, effects

- **Hold to aim, release to swing.**
  - After `Slash.PreviewAfterSeconds` (0.12 s) a crimson sheet and its two edges show where the cut will go.
  - A tap swings at once. A hold longer than `MaxHoldSeconds` (3) swings by itself.
  - Key I (`Keys.SlashAngle`, or the LEVEL / DIAGONAL / VERTICAL HUD button) cycles the blade angle and flashes
    the preview at the new angle.
- **The swing.**
  - `PowerAnimPlayer.playClip(character, "creator_slash", impactIn, true)` plays the R15 swing in third person.
    Its `fp.grip` track moves the viewmodel in first person.
  - The `Slash` action is sent on the clip's `Impact` cue (0.167 s), so the cut lands on the swing.
  - The blade is drawn locally on that beat, and the server's echo is skipped for `PREDICT_WINDOW` (0.6 s).
  - Other players see the swing when the server's `Slash` effect arrives.
- **Feel.**
  - Hit-stop of `Slash.HitStopSeconds` (0.06 s): `PowerAnimPlayer.hitStop` freezes the swing when the blade bites.
  - A camera kick of `Slash.CameraKick`.
- **Effects from the server.**
  - `CutFace`: the cut outline (at most `Cut.MaxCapPoints`, 12) is drawn as a glowing face that cools from
    white-hot through crimson to the part's own colour. Procedural neon cracks run out from it, with sparks,
    dust and stone chips.
  - `TerrainCut`: a glowing slot, dust where the blade met the ground, and grit.
  - `SkinFade`: a building's shell fades out.
  - `Erupt`, `LavaBombs`, `EruptEnd`: the eruption.

The swing clip comes from `blackline/blender/anim/creator_slash.py`. It uses the shared R15 rig library
(`anim_lib.py`) with a stand-in blade, because the creator swings whatever is in hand. The weapon GLBs are
generated files that are not in every clone. Rebuild it like this:

```
blender --background --factory-startup --python-exit-code 1 --python blackline/blender/anim/creator_slash.py -- --stills
lune run tools/blackline/anim2luau.luau creator_slash
```

`tools/blackline/anim2luau.luau` is a Lune port of `anim2luau.mjs` with byte-identical output, for machines
without Node.

## 6. Budgets and caps (phones in mind)

| Cap | Value | Where |
|---|---|---|
| Cuts per second, server-wide | 8 | `Cut.MaxCutsPerSecond` |
| Standing cut pieces | 300 | `Cut.MaxPieces` |
| Loose debris | 60, 25 s each | `Cut.MaxDebris`, `Cut.DebrisLifetimeSeconds` |
| Originals kept for restore | 400 | `Cut.MaxSnapshots` |
| CSG jobs at once / waiting | 2 / 12 | `Cut.Csg.MaxConcurrent`, `Cut.Csg.MaxQueue` |
| Cut generations per piece | 4 | `Cut.MaxGenerations` |
| Terrain cuts per minute / remembered | 12 / 40 | `TerrainCut.MaxCutsPerMinute`, `TerrainCut.MaxSnapshots` |
| Terrain read box | 160 000 voxels | `TerrainCut.MaxRegionVoxels` |
| Rock chunks per cut / in the world | 18 / 60 | `TerrainCut.MaxChunks`, `TerrainCut.MaxRocks` |
| Lava bombs per eruption / pools | 70 / 16 | `Volcano.MaxBombs`, `Volcano.MaxPools` |
| Client effect parts | `Fx.MaxParts` (400), `Fx.MaxActiveEffects` (24) | CreatorFx pools |

## 7. Assets

- **Debris chunks.** `blackline/blender/destruction/slash_debris.py` builds `blackline/assets/destruction/slash_debris/`:
  12 rock and concrete chunk meshes. They are not uploaded yet, so in-game rocks are Block Parts for now.
- **Effect textures.** `blackline/blender/vfx/slash_vfx.py` builds `blackline/assets/vfx/slash/`: crack and glow
  decals, a slash trail, dust, spark, ember, lava and ash sprites. The game draws these procedurally until they
  are uploaded.
- **The swing.** `blackline/assets/anim/creator_slash/` holds the blend, the anim.json and the key-pose render
  sheets.

## 8. Tests

- `lune run tools/blackline/slash-smoke.luau` runs the pure modules. It covers:
  - 400 random boxes cut by random planes, checking that the two volumes add up to the whole and that each
    piece stays convex and inside the original;
  - the four blade angles on a wall panel;
  - first, second and third cuts on one block;
  - refusal of misses and slivers;
  - touching tests (support);
  - the half-space block covering the +normal side;
  - blade basis, axis snapping, tilt and slide direction;
  - the four blade angles across the real B-01 facade (24 panels and the frame);
  - terrain plans: a level cut drops the peak as rocks, a part-way cut leaves only a gash, a diagonal cut drops
    the top, an oversized loose piece falls back to a gash, and the read box is voxel-aligned;
  - lava bombs: a deterministic generator, server and client building the same bombs, speed, elevation and
    side in range, the arc's velocity, time to height, and impact on flat ground and on a cone.
- The Studio checklist for the PC session is in `_laptop_out/blackline/TRUE_SLASH_REPORT.md`.
