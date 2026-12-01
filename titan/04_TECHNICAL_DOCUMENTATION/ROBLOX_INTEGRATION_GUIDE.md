# TITAN — Roblox Integration Guide v1.0 (2026-12-01)

Audience: the main BLACKLINE session (owns `src/`, Studio, git) and any runtime engineer. TITAN never edits `src/`.
Evidence: `01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md` (71 sources, RBX-xxx) and `01_RESEARCH/BLACKLINE_REUSE_AUDIT.md`.
Every number marked [TI] is a research recommendation to confirm in the VD-01 tests.

## 1. Place and container layout

- **Separate place** in the BLACKLINE experience ("TITAN"), entered by teleport from the HQ (DECISIONS D-013). The arena
  place is untouched (its streaming stays off).
- Workspace:
  - `Workspace.TitanWorld` (Folder)
    - `Terrain` handled by Workspace.Terrain (water, shorelines; land per D-015)
    - `Chunks/CH_Ccc_Rrr` (**Folder**, not Model) -> per-entity Models
    - `Markers` (Persistent tiny model: spawn anchors only)
- ServerStorage: `TitanTemplates.<category>.<ASSET_ID>` (Packages, one per uploaded GLB).
- ReplicatedStorage: `TitanShared` (data modules generated from JSON: chunk index, landmark table, interaction table,
  minimap data). No geometry in ReplicatedStorage.
- Rojo: add a fourth owned container only when the main session decides; until then TITAN data reaches Luau through a
  generated module (see s.7).

## 2. Workspace settings (D-012)

| Property | Value |
|---|---|
| StreamingEnabled | true |
| ModelStreamingBehavior | Improved |
| StreamOutBehavior | Opportunistic |
| StreamingIntegrityMode | PauseOutsideLoadedArea (+ custom pause UI) |
| StreamingMinRadius | 128 (192 if vehicles exceed 120 studs/s) |
| StreamingTargetRadius | 1024 |
| FallenPartsDestroyHeight | -600 (sea floor is -143) |
| LightingStyle | Realistic (A/B PrioritizeLightingQuality on mobile) |

## 3. Model streaming modes

| Content | ModelStreamingMode | LevelOfDetail |
|---|---|---|
| Interactive building (doors, lights, loot) | Atomic (< 300 parts) | building shell child Model = SLIM; interactive parts in a separate non-SLIM child |
| Static building shell / landmark / bridge / rock set | Nonatomic (default) | SLIM |
| Vehicle | Atomic (<= 60 parts, <= 15 constraints) | Disabled |
| Interactable set (crane, lock gate, bascule) | Atomic | Disabled |
| Props / foliage clusters | Nonatomic | Automatic |
| Spawn markers | Persistent (tiny) | — |

## 4. Coordinates and import

- World metres -> studs: `X = x*3.57, Y = z*3.57, Z = -y*3.57` (`titan_world.to_roblox`).
- Meshes import per the BLACKLINE contract `(-x, z, y)` (verified S01b), i.e. a 180-degree yaw relative to the world
  mapping. **Placer rule (D-017):** each placement row has `facing_deg` (compass bearing the asset's authored -Y front
  faces); pivot = `CFrame.new(x*3.57, z*3.57, -y*3.57) * CFrame.Angles(0, -math.rad(facing_deg), 0)`. That formula
  already contains the import turn; do not add another. Same rule for reused BLACKLINE kits.
- Imported GLB root = the glTF scene name (= asset id); each mesh object arrives as a named child.
- Chunk-local meshes: templates are placed by CFrame; never bake world positions into vertices (precision).
- Upload: Open Cloud (preferred, needs the Studio MCP folder permission) or the 3D Importer in batches <= 21.
  Record every asset id in `titan/07_ASSET_DATABASE/roblox_asset_ids.json` (TITAN asks; main session writes or sends ids).

## 5. Collision and queries

Visual MeshParts: CanCollide false, CanTouch false, CollisionFidelity Box, CanQuery only if bullet-blocking.
Gameplay collision: anchored Parts from the `_COL` proxy dims in the placement data. Collision groups: World, Players,
Vehicles, PhysicsProps, Debris, Water, Triggers (`collision_config.json`). PreciseConvexDecomposition is banned except
one hero mesh per district with sign-off.

## 6. Systems: reuse vs adapt vs new (from the repo audit)

| System | TITAN use | Action |
|---|---|---|
| Environment kit system (EnvKit schema, rig.json -> Luau, DestructionService, InteractionService, RollingDoor, Electrical) | doors, windows, shutters, breakers, breakable glass, destruction states | **Reuse as-is**; make services chunk-aware: spatial lookups instead of `GetTagged` scans, distance-filtered FX instead of `FireAllClients`, per-district prop budgets |
| WeaponSystem server validation | all combat | **Reuse**; raise range cap per mode (current 420 studs) only after precision tests |
| DataService (versioned profile) | progression across places | **Reuse + add session locking** before cross-place saves |
| Touch controls (ControlsController) | mobile | **Reuse**; add vehicle/swim/ladder buttons |
| ArenaSystem / map rotation / global lighting swap | — | **Not used** in TITAN (assumes whole-map swaps) |
| MapSystem combatants / BotSystem | — | **Adapt later** (world-scale regions, pathfinding links) |
| Map placement format (MapPlacer, gem layout rows) | chunk placement files | **Adapt**: one file per chunk, header declares coordinate space, spatially hashed validator |
| gem_1.0 car (CarBuilder.luau) | first drivable vehicle | **Adapt** |
| `tools/studio/sync.mjs`, `mcp.mjs`, `kit-proxies.mjs`, `tools/lib/glb-bounds.mjs` | sync + proxies + bounds checks | **Reuse** |
| New | streaming bootstrap, chunk placer, ElevatorService, TrainService, CableCarService, swim/dive/wade, ladders/vault/mantle, world HUD (minimap, compass), weather/time, audio zones | **Build** in the main session |

Known small-arena couplings to fix before TITAN runs in the same codebase (audit s.5): MapSystem errors at boot without
Floodline (`MapSystem.luau:63-94`), 2 teams / 8 players hard-wired, one global prop budget of 20, whole-workspace client
scans, O(n^2) placement validation, global lighting changes on map swap.

## 7. Data path from TITAN to Luau

`05_WORLD_DATA/*.json` -> (Node tool in the main repo, modelled on `rig_to_luau.mjs`) -> `TitanShared/Data/*.luau`
(chunk index, landmarks, interactions, metro graph) + per-chunk placement modules. The converter applies the stud factor
and the coordinate mapping; Luau never reads metres.

## 8. Interactions runtime contract (from `interaction_registry.json`)

Server owns state as attributes on the Atomic model (`TitanInteract`, `TitanId`, `TitanState`, `TitanCircuit`,
`TitanFloorStops`); clients render from attributes so state survives stream-out/in; ProximityPrompts created by the
server (BLACKLINE pattern); per-player cooldown 0.25 s; no traps or self-damaging hazards.

Moving systems: elevators move by server CFrame steps (10 Hz) + client smoothing, riders carried by platform velocity;
trains and cable cars follow server splines; vehicles get `SetNetworkOwner(driver)` with server speed/position checks
and `RequestStreamAroundAsync` before spawns/teleports; air vehicles get one forward replication focus (max 8 per server).

## 9. Lighting, weather, audio

Day/night: server publishes a time value; clients tween `ClockTime`. Weather: client particles near the camera, regional
masks (snow D15/D14, dust D18/D28). Local lights: Range <= 120 studs, shadows on <= 4 lights per 256-stud area.
Atmosphere density/offset tuned to hide the 1024-stud streaming edge. Audio zones per district (`sound_zone`).

## 10. First Studio tasks for the main session (in order)

See `16_TESTING/VALIDATION_DISTRICT_SPEC.md` tests S01-S13. The very first two are cheap and unblock everything:
S01 axis/scale import test of `19_EXPORTS/poc/TITAN_Wall_4x3p2_Door.glb` (plus an asymmetric axis probe once built),
and S02 precision probes at 0 / 8,000 / 14,244 / 19,690 studs with the BLACKLINE rifle scope.
